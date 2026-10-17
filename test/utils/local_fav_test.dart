import 'dart:io';

import 'package:PiliPlus/models/common/fav_order_type.dart';
import 'package:PiliPlus/utils/local_fav.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-fav-test-');
    Hive.init(tempDir.path);
    GStorage.localFav = await Hive.openBox<String>('localFav');
    // LocalFav.enabled 会构造 AnonymousAccount（生成 buvid），需要 localCache
    GStorage.localCache = await Hive.openBox('localCache');
    // buvid 现在存在 setting 箱（上游把 buvid 移到 SettingBoxKey）
    GStorage.setting = await Hive.openBox('setting');
  });

  setUp(() => GStorage.localFav.clear());

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  void addVideo({
    required int folderId,
    required int rid,
    String title = '视频',
    String upper = 'UP',
    int? cid,
    int play = 0,
    int? favTime,
  }) {
    LocalFav.addItem(
      rid: rid,
      type: LocalFav.videoType,
      folderIds: [folderId],
      title: title,
      cover: 'cover$rid',
      duration: 100,
      pubdate: rid,
      upperMid: rid,
      upperName: upper,
      bvid: 'BV$rid',
      cid: cid ?? rid * 10,
      play: play,
      danmaku: rid,
    );
  }

  test('默认收藏夹懒创建，且本地模式启用', () {
    expect(LocalFav.enabled, isTrue);
    final folders = LocalFav.folders();
    expect(folders, hasLength(1));
    expect(folders.single.id, LocalFav.defaultFolderId);
    expect(folders.single.title, '默认收藏夹');
    // 再次读取不会重复创建
    expect(LocalFav.folders(), hasLength(1));
  });

  test('新建/编辑收藏夹，列表分页与数量', () {
    LocalFav.folders();
    final a = LocalFav.addFolder(title: '夹A', privacy: 0);
    final b = LocalFav.addFolder(title: '夹B', privacy: 1);
    expect(a.id, isNot(b.id));
    expect(a.title, '夹A');
    expect(a.attr, 0);

    final list = LocalFav.folderList(pn: 1, ps: 2);
    expect(list.count, 3);
    expect(list.list, hasLength(2));
    expect(list.hasMore, isTrue);
    expect(LocalFav.folderList(pn: 2, ps: 2).list, hasLength(1));

    final edited = LocalFav.editFolder(
      mediaId: b.id,
      title: '夹B改',
      privacy: 0,
      intro: '说明',
    );
    expect(edited!.title, '夹B改');
    expect(edited.attr, 0);
    expect(LocalFav.folder(b.id)!.intro, '说明');
  });

  test('删除收藏夹会连带删除其中条目，且至少保留一个', () {
    const keep = LocalFav.defaultFolderId;
    final extra = LocalFav.addFolder(title: '临时', privacy: 0);
    addVideo(folderId: extra.id, rid: 1);
    expect(LocalFav.folder(extra.id)!.mediaCount, 1);

    LocalFav.deleteFolders('${extra.id}');
    expect(LocalFav.folder(extra.id), isNull);
    expect(LocalFav.folders().map((e) => e.id), contains(keep));

    // 删掉最后一个也会补回默认夹
    LocalFav.deleteFolders('$keep');
    expect(LocalFav.folders(), isNotEmpty);
  });

  test('收藏夹排序', () {
    LocalFav.folders(); // 先确保默认收藏夹存在
    final a = LocalFav.addFolder(title: 'A', privacy: 0);
    final b = LocalFav.addFolder(title: 'B', privacy: 0);
    LocalFav.sortFolders('${b.id},${a.id},${LocalFav.defaultFolderId}');
    final titles = LocalFav.folders().map((e) => e.title).toList();
    expect(titles, ['B', 'A', '默认收藏夹']);
  });

  test('收藏项：写入、读取、字段完整', () {
    const folder = LocalFav.defaultFolderId;
    addVideo(folderId: folder, rid: 111, title: '测试视频', upper: '某UP', play: 999);
    final detail = LocalFav.folderDetail(
      mediaId: folder,
      pn: 1,
      ps: 20,
    );
    expect(detail.info!.mediaCount, 1);
    expect(detail.hasMore, isFalse);
    final item = detail.medias!.single;
    expect(item.id, 111);
    expect(item.type, LocalFav.videoType);
    expect(item.title, '测试视频');
    expect(item.cover, 'cover111');
    expect(item.duration, 100);
    expect(item.upper!.name, '某UP');
    expect(item.bvid, 'BV111');
    expect(item.ugc!.firstCid, 1110);
    expect(item.cntInfo!.play, 999);
    expect(item.cntInfo!.danmaku, 111);
  });

  test('收藏项分页', () {
    const folder = LocalFav.defaultFolderId;
    for (var i = 1; i <= 25; i++) {
      addVideo(folderId: folder, rid: i);
    }
    final p1 = LocalFav.folderDetail(mediaId: folder, pn: 1, ps: 20);
    expect(p1.medias, hasLength(20));
    expect(p1.info!.mediaCount, 25);
    expect(p1.hasMore, isTrue);
    final p2 = LocalFav.folderDetail(mediaId: folder, pn: 2, ps: 20);
    expect(p2.medias, hasLength(5));
    expect(p2.hasMore, isFalse);
  });

  test('收藏状态：containsVideo / folderIdsOf / favState', () {
    const folder = LocalFav.defaultFolderId;
    final other = LocalFav.addFolder(title: '另一个', privacy: 0);
    addVideo(folderId: folder, rid: 111);
    addVideo(folderId: other.id, rid: 111);

    expect(LocalFav.containsVideo(111, LocalFav.videoType), isTrue);
    expect(LocalFav.containsVideo(222, LocalFav.videoType), isFalse);
    expect(
      LocalFav.folderIdsOf(111, LocalFav.videoType),
      {folder, other.id},
    );

    final state = LocalFav.foldersWithFavState(
      rid: 111,
      type: LocalFav.videoType,
    );
    expect(state.count, 2);
    expect(state.list!.every((e) => e.favState == 1), isTrue);
    expect(
      LocalFav.foldersWithFavState(rid: 222, type: LocalFav.videoType)
          .list!
          .every((e) => e.favState == 0),
      isTrue,
    );
  });

  test('移除收藏项与从全部夹子移除', () {
    const folder = LocalFav.defaultFolderId;
    final other = LocalFav.addFolder(title: '另一个', privacy: 0);
    addVideo(folderId: folder, rid: 111);
    addVideo(folderId: other.id, rid: 111);
    addVideo(folderId: folder, rid: 222);

    LocalFav.removeItems(
      items: [(111, LocalFav.videoType)],
      folderIds: [folder],
    );
    expect(LocalFav.folderIdsOf(111, LocalFav.videoType), {other.id});

    LocalFav.removeFromAll(rid: 111, type: LocalFav.videoType);
    expect(LocalFav.containsVideo(111, LocalFav.videoType), isFalse);
    expect(LocalFav.folder(folder)!.mediaCount, 1);
  });

  test('收藏项排序与按播放量排序', () {
    const folder = LocalFav.defaultFolderId;
    addVideo(folderId: folder, rid: 1, play: 10);
    addVideo(folderId: folder, rid: 2, play: 300);
    addVideo(folderId: folder, rid: 3, play: 20);

    LocalFav.sortItems(
      mediaId: folder,
      order: ['3:2', '1:2', '2:2'],
    );
    final byMtime = LocalFav.folderDetail(
      mediaId: folder,
      pn: 1,
      ps: 20,
      order: FavOrderType.mtime,
    );
    expect(byMtime.medias!.map((e) => e.id).toList(), [3, 1, 2]);

    final byView = LocalFav.folderDetail(
      mediaId: folder,
      pn: 1,
      ps: 20,
      order: FavOrderType.view,
    );
    expect(byView.medias!.map((e) => e.id).toList(), [2, 3, 1]);
  });

  test('重复收藏只更新元数据并保留收藏时间', () {
    const folder = LocalFav.defaultFolderId;
    LocalFav.addItem(
      rid: 111,
      type: LocalFav.videoType,
      folderIds: [folder],
      title: '旧标题',
      favTime: 100,
    );
    LocalFav.addItem(
      rid: 111,
      type: LocalFav.videoType,
      folderIds: [folder],
      title: '新标题',
    );
    final items = LocalFav.folderDetail(mediaId: folder, pn: 1, ps: 20).medias!;
    expect(items, hasLength(1));
    expect(items.single.title, '新标题');
    expect(items.single.favTime, 100);
  });

  test('不存在的收藏夹返回空详情', () {
    final detail = LocalFav.folderDetail(mediaId: 9999, pn: 1, ps: 20);
    expect(detail.info, isNull);
    expect(detail.medias, isEmpty);
  });
}
