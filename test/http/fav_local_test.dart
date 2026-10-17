import 'dart:io';

import 'package:PiliPlus/http/fav.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/fav_order_type.dart';
import 'package:PiliPlus/utils/local_fav.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// 未登录状态下 [FavHttp] / [VideoHttp.videoRelation] 会走本地分支，不产生网络请求。
/// 注意：`favVideo(addIds:)` 需要联网补齐视频信息，这里只覆盖 `delIds` 与 `unfavAll`。
void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-fav-http-test-');
    Hive.init(tempDir.path);
    GStorage.localFav = await Hive.openBox<String>('localFav');
    GStorage.localCache = await Hive.openBox('localCache');
    // 上游把 buvid 移到 SettingBoxKey 后，GrpcHeaders/LoginUtils 会读 Pref._setting，
    // 不打开这个箱子会在调用链路里抛 LateInitializationError。
    GStorage.setting = await Hive.openBox('setting');
  });

  setUp(() => GStorage.localFav.clear());

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test('userfavFolder 走本地，默认夹会被创建', () async {
    final res = await FavHttp.userfavFolder(pn: 1, ps: 20, mid: 0);
    final data = res.dataOrNull!;
    expect(data.count, 1);
    expect(data.list!.single.title, '默认收藏夹');
    expect(data.hasMore, isFalse);
  });

  test('addOrEditFolder / deleteFolder / favFolderInfo 走本地', () async {
    LocalFav.folders();
    final added = await FavHttp.addOrEditFolder(
      isAdd: true,
      title: '新夹子',
      privacy: 0,
      cover: '',
      intro: '',
    );
    final folder = added.dataOrNull!;
    expect(folder.title, '新夹子');

    final info = await FavHttp.favFolderInfo(mediaId: folder.id);
    expect(info.dataOrNull!.id, folder.id);

    final edited = await FavHttp.addOrEditFolder(
      isAdd: false,
      mediaId: folder.id,
      title: '改名',
      privacy: 1,
      cover: '',
      intro: 'x',
    );
    expect(edited.dataOrNull!.title, '改名');
    expect(edited.dataOrNull!.attr, 1);

    await FavHttp.deleteFolder(mediaIds: '${folder.id}');
    expect(LocalFav.folder(folder.id), isNull);
  });

  test('userFavFolderDetail 走本地，且信息与数量正确', () async {
    LocalFav.addItem(
      rid: 111,
      type: LocalFav.videoType,
      folderIds: [LocalFav.defaultFolderId],
      title: '本地收藏视频',
      upperName: 'UP',
      bvid: 'BV111',
      cid: 1110,
      duration: 100,
      play: 500,
    );
    final res = await FavHttp.userFavFolderDetail(
      mediaId: LocalFav.defaultFolderId,
      pn: 1,
      ps: 20,
    );
    final data = res.dataOrNull!;
    expect(data.info!.mediaCount, 1);
    expect(data.info!.mid, 0, reason: 'mid=0 使详情页认为自己是夹主');
    expect(data.medias!.single.title, '本地收藏视频');
    expect(data.medias!.single.ugc!.firstCid, 1110);

    final missing = await FavHttp.userFavFolderDetail(
      mediaId: 9999,
      pn: 1,
      ps: 20,
    );
    expect(missing, isA<Error>());
  });

  test('videoInFolder 反映本地收藏状态', () async {
    LocalFav.addItem(
      rid: 111,
      type: LocalFav.videoType,
      folderIds: [LocalFav.defaultFolderId],
      title: 'x',
    );
    final inFolder = await FavHttp.videoInFolder(
      mid: 0,
      rid: 111,
      type: LocalFav.videoType,
    );
    expect(inFolder.dataOrNull!.list!.single.favState, 1);

    final notIn = await FavHttp.videoInFolder(
      mid: 0,
      rid: 222,
      type: LocalFav.videoType,
    );
    expect(notIn.dataOrNull!.list!.single.favState, 0);
  });

  test('videoRelation 的收藏状态来自本地', () async {
    // 用合法 BV：本地分支与服务端分支一样会调用 IdUtils.bv2av
    const bvid = 'BV1GJ411x7h7';
    const rid = 80433022;
    final before = await VideoHttp.videoRelation(bvid: bvid);
    // like/dislike/coin 在未登录时必须非空（调用方用了 !）
    expect(before.dataOrNull!.favorite, isFalse);
    expect(before.dataOrNull!.like, isFalse);
    expect(before.dataOrNull!.coin, 0);

    LocalFav.addItem(
      rid: rid,
      type: LocalFav.videoType,
      folderIds: [LocalFav.defaultFolderId],
      title: 'x',
    );
    final after = await VideoHttp.videoRelation(bvid: bvid);
    expect(after.dataOrNull!.favorite, isTrue);
  });

  test('favVideo(delIds) / unfavAll / cleanFav 走本地', () async {
    LocalFav.addItem(
      rid: 111,
      type: LocalFav.videoType,
      folderIds: [LocalFav.defaultFolderId],
      title: 'x',
    );
    LocalFav.addItem(
      rid: 222,
      type: LocalFav.videoType,
      folderIds: [LocalFav.defaultFolderId],
      title: 'y',
    );

    final del = await FavHttp.favVideo(
      resources: '111:2',
      delIds: '${LocalFav.defaultFolderId}',
    );
    expect(del.isSuccess, isTrue);
    expect(LocalFav.containsVideo(111, LocalFav.videoType), isFalse);

    final all = await FavHttp.unfavAll(rid: 222, type: LocalFav.videoType);
    expect(all.isSuccess, isTrue);
    expect(LocalFav.containsVideo(222, LocalFav.videoType), isFalse);

    expect((await FavHttp.cleanFav(mediaId: 1)).isSuccess, isTrue);
  });

  test('sortFavFolder 与 sortFav(order:) 走本地', () async {
    LocalFav.folders();
    final a = LocalFav.addFolder(title: 'A', privacy: 0);
    final b = LocalFav.addFolder(title: 'B', privacy: 0);
    await FavHttp.sortFavFolder(
      sort: '${b.id},${a.id},${LocalFav.defaultFolderId}',
    );
    expect(
      LocalFav.folders().map((e) => e.title).toList(),
      ['B', 'A', '默认收藏夹'],
    );

    for (var i = 1; i <= 3; i++) {
      LocalFav.addItem(
        rid: i,
        type: LocalFav.videoType,
        folderIds: [LocalFav.defaultFolderId],
        title: 'v$i',
      );
    }
    await FavHttp.sortFav(
      mediaId: LocalFav.defaultFolderId,
      sort: '',
      order: ['3:2', '2:2', '1:2'],
    );
    final items = LocalFav.folderDetail(
      mediaId: LocalFav.defaultFolderId,
      pn: 1,
      ps: 20,
      order: FavOrderType.mtime,
    ).medias!;
    expect(items.map((e) => e.id).toList(), [3, 2, 1]);
  });
}
