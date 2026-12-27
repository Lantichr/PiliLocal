import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/local_black.dart';
import 'package:PiliPlus/utils/local_data_archive.dart';
import 'package:PiliPlus/utils/local_dislike.dart';
import 'package:PiliPlus/utils/local_fav.dart';
import 'package:PiliPlus/utils/local_follow.dart';
import 'package:PiliPlus/utils/local_watch_list.dart';
import 'package:PiliPlus/utils/local_watch_progress.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  // GlobalData() 会读屏幕尺寸（DeviceUtils -> WidgetsBinding）
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-local-archive-');
    Hive.init(tempDir.path);
    GStorage.localFav = await Hive.openBox<String>('localFav');
    GStorage.localFollow = await Hive.openBox<String>('localFollow');
    GStorage.localWatchList = await Hive.openBox<String>('localWatchList');
    GStorage.watchProgress = await Hive.openBox<int>('watchProgress');
    GStorage.localCache = await Hive.openBox('localCache');
    GStorage.setting = await Hive.openBox('setting');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  /// 清空所有本地数据（模拟"另一台设备"）
  Future<void> reset() async {
    // 让 LocalDislike 的内存缓存失效
    LocalDislike.add(aid: 1);
    LocalDislike.remove(1);
    await GStorage.localFav.clear();
    await GStorage.localFollow.clear();
    await GStorage.localWatchList.clear();
    await GStorage.watchProgress.clear();
    await GStorage.localCache.clear();
    GlobalData().blackMids = <int>{};
    LocalFollow.revision.value = 0;
  }

  setUp(reset);

  Uint8List exportBytes() {
    final out = OutputMemoryStream();
    LocalDataArchive.export(out);
    return out.getBytes();
  }

  /// 一个覆盖所有数据域的本机状态
  void seedAll() {
    LocalFav.folders(); // 默认收藏夹
    LocalFav.addItem(
      rid: 111,
      type: LocalFav.videoType,
      folderIds: [LocalFav.defaultFolderId],
      title: '视频A',
      upperName: 'UP甲',
      bvid: 'BV111',
      cid: 1110,
      duration: 100,
      play: 5,
      danmaku: 1,
    );
    final folder = LocalFav.addFolder(title: '学习', privacy: 1);
    LocalFav.addItem(
      rid: 222,
      type: LocalFav.videoType,
      folderIds: [folder.id],
      title: '视频B',
      upperName: 'UP乙',
      bvid: 'BV222',
      cid: 2220,
      duration: 200,
      play: 9,
      danmaku: 2,
    );

    LocalFollow.follow(555, name: 'UP5', face: 'face5');

    LocalWatchList.putHistory(
      business: 'archive',
      kid: 111,
      oid: 111,
      bvid: 'BV111',
      cid: 1110,
      title: '视频A',
      duration: 100,
      progress: 30,
      viewAt: 1000,
    );
    LocalWatchList.putLater(
      aid: 111,
      title: '视频A',
      bvid: 'BV111',
      cid: 1110,
      duration: 100,
      progress: 30,
      addedAt: 500,
      view: 123,
      danmaku: 45,
    );

    LocalWatchProgress.put(1110, 30000);
    LocalWatchProgress.putLastCid('BV111', 1110);

    LocalBlack.block(555, uname: 'UP5', face: 'face5');
    LocalDislike.add(aid: 111, title: '视频A');
  }

  test('导出的归档：含 6 个文件、meta 标记为 local_data、不含账号信息', () {
    seedAll();
    final bytes = exportBytes();
    final archive = ZipDecoder().decodeBytes(bytes);
    final names = archive.files.map((e) => e.name).toSet();
    expect(names, {
      LocalDataArchive.metaFileName,
      LocalDataArchive.favFileName,
      LocalDataArchive.followFileName,
      LocalDataArchive.watchFileName,
      LocalDataArchive.progressFileName,
      LocalDataArchive.miscFileName,
    });
    // 账号信息不在这个包里
    expect(names, isNot(contains('account.json')));

    final meta =
        jsonDecode(utf8.decode(archive.find(LocalDataArchive.metaFileName)!.content))
            as Map;
    expect(meta['type'], 'local_data');
    expect(meta['formatVersion'], isA<int>());

    final all = archive.files
        .map((e) => utf8.decode(e.content))
        .join('\n');
    expect(all.contains('SESSDATA'), isFalse);
    expect(all.contains('access_key'), isFalse);

    final fav =
        jsonDecode(utf8.decode(archive.find(LocalDataArchive.favFileName)!.content))
            as Map;
    expect((fav['folders'] as List), hasLength(2));
    expect((fav['items'] as List), hasLength(2));
    final item = (fav['items'] as List).firstWhere((e) => e['rid'] == 111) as Map;
    expect(item['folderId'], LocalFav.defaultFolderId);
  });

  test('roundtrip：导出 → 清空 → 覆盖导入，全部恢复', () async {
    seedAll();
    final bytes = exportBytes();

    await reset();
    expect(LocalFollow.isFollowed(555), isFalse);
    expect(LocalFav.folders().single.title, '默认收藏夹');

    final summary = await LocalDataArchive.import(bytes, replace: true);
    expect(summary, contains('收藏'));

    // 收藏夹与条目
    final folders = LocalFav.folders();
    expect(folders.map((e) => e.title), containsAll(['默认收藏夹', '学习']));
    final detail = LocalFav.folderDetail(
      mediaId: LocalFav.defaultFolderId,
      pn: 1,
      ps: 20,
    );
    expect(detail.medias!.single.title, '视频A');
    expect(detail.medias!.single.upper!.name, 'UP甲');
    expect(detail.medias!.single.ugc!.firstCid, 1110);
    expect(detail.medias!.single.cntInfo!.play, 5);

    // 关注
    expect(LocalFollow.isFollowed(555), isTrue);
    expect(LocalFollow.infoOf(555)?.name, 'UP5');

    // 观看记录 / 稍后再看
    final history = LocalWatchList.listHistory(type: 'all').list!;
    expect(history.single.title, '视频A');
    expect(history.single.progress, 30);
    final later = LocalWatchList.listLater(page: 1).list!;
    expect(later.single.title, '视频A');
    expect(later.single.progress, 30);
    expect(later.single.stat?.view, 123);

    // 进度
    expect(LocalWatchProgress.get(1110), 30000);
    expect(LocalWatchProgress.getLastCid('BV111'), 1110);

    // 黑名单 / 不感兴趣
    expect(LocalBlack.mids, contains(555));
    expect(LocalBlack.list(pn: 1).list!.single.uname, 'UP5');
    expect(LocalDislike.containsAid(111), isTrue);
  });

  test('覆盖导入会清掉本机独有的数据', () async {
    seedAll();
    final bytes = exportBytes();

    await reset();
    LocalFollow.follow(999, name: '本机独有');
    LocalFav.addItem(
      rid: 999,
      type: LocalFav.videoType,
      folderIds: [LocalFav.defaultFolderId],
      title: '本机独有视频',
    );
    LocalDislike.add(aid: 999, title: '本机独有');

    await LocalDataArchive.import(bytes, replace: true);

    expect(LocalFollow.isFollowed(999), isFalse);
    expect(LocalFav.containsVideo(999, LocalFav.videoType), isFalse);
    expect(LocalDislike.containsAid(999), isFalse);
    expect(LocalFollow.isFollowed(555), isTrue);
  });

  test('合并导入：并集 + 较新的记录生效', () async {
    // ---- 另一台设备的快照 ----
    await reset();
    LocalFav.folders();
    LocalFav.addItem(
      rid: 111,
      type: LocalFav.videoType,
      folderIds: [LocalFav.defaultFolderId],
      title: '视频A',
      upperName: 'UP甲',
      bvid: 'BV111',
      cid: 1110,
      duration: 100,
      play: 5,
    );
    LocalFav.addItem(
      rid: 333,
      type: LocalFav.videoType,
      folderIds: [LocalFav.defaultFolderId],
      title: '远程新增',
      bvid: 'BV333',
      cid: 3330,
    );
    final remoteFolder = LocalFav.addFolder(title: '远程夹', privacy: 0);
    LocalFav.addItem(
      rid: 444,
      type: LocalFav.videoType,
      folderIds: [remoteFolder.id],
      title: '远程夹视频',
      bvid: 'BV444',
      cid: 4440,
    );
    LocalFollow.follow(555, name: 'UP5新名字', face: 'face555', );
    LocalFollow.follow(666, name: 'UP6', face: 'face6');
    LocalWatchList.putHistory(
      business: 'archive',
      kid: 111,
      oid: 111,
      title: '视频A',
      progress: 80,
      viewAt: 2000, // 比本机新
    );
    LocalWatchList.putHistory(
      business: 'archive',
      kid: 222,
      oid: 222,
      title: '远程记录',
      viewAt: 1500,
    );
    LocalWatchList.putLater(
      aid: 111,
      title: '视频A',
      progress: -1, // 远程看完了
      addedAt: 400,
    );
    LocalWatchList.putLater(aid: 222, title: '远程稍后再看', addedAt: 600);
    LocalWatchProgress.put(1110, 100000); // 看完：等于总时长 100s
    LocalWatchProgress.put(2220, 5000);
    LocalWatchProgress.putLastCid('BV222', 2220);
    LocalDislike.add(aid: 222, title: '远程不感兴趣');
    final remoteBytes = exportBytes();

    // ---- 本机状态 ----
    await reset();
    seedAll();
    // 让本机的 viewAt 更早（远程较新，应生效）
    LocalWatchList.putHistory(
      business: 'archive',
      kid: 111,
      oid: 111,
      title: '视频A',
      progress: 30,
      viewAt: 1000,
    );
    LocalFollow.revision.value = 0;

    final summary = await LocalDataArchive.import(remoteBytes, replace: false);
    expect(summary, isNot('没有新增内容'));

    // 收藏：并集；默认夹（同 id 同标题）合并条目
    expect(LocalFav.containsVideo(111, LocalFav.videoType), isTrue);
    expect(LocalFav.containsVideo(333, LocalFav.videoType), isTrue);
    expect(LocalFav.folders().map((e) => e.title), contains('远程夹'));
    expect(LocalFav.containsVideo(444, LocalFav.videoType), isTrue);
    expect(LocalFav.containsVideo(222, LocalFav.videoType), isTrue);

    // 关注：并集；名字保留本机的，空头像/缺字段补全
    expect(LocalFollow.isFollowed(555), isTrue);
    expect(LocalFollow.isFollowed(666), isTrue);
    expect(LocalFollow.infoOf(555)?.name, 'UP5');
    expect(LocalFollow.infoOf(555)?.face, 'face5');
    expect(LocalFollow.infoOf(666)?.name, 'UP6');

    // 观看记录：同一 kid 取 viewAt 更大的
    final history = LocalWatchList.listHistory(type: 'all').list!;
    expect(history.map((e) => e.title), contains('远程记录'));
    final h111 = history.firstWhere((e) => e.kid == 111);
    expect(h111.progress, 80, reason: 'viewAt 2000 的记录应覆盖 viewAt 1000 的');

    // 稍后再看：并集，进度 -1 优先
    final later = LocalWatchList.listLater(page: 1).list!;
    expect(later.map((e) => e.aid), containsAll([111, 222]));
    expect(later.firstWhere((e) => e.aid == 111).progress, -1);

    // 进度：取较大值（远程已看完 = 整段时长）
    expect(LocalWatchProgress.get(1110), 100000);
    expect(LocalWatchProgress.get(2220), 5000);

    // 不感兴趣：并集
    expect(LocalDislike.containsAid(111), isTrue);
    expect(LocalDislike.containsAid(222), isTrue);

    // 通知界面刷新
    expect(LocalFollow.revision.value, greaterThan(0));
  });

  test('合并导入：id 冲突但标题不同的收藏夹另起新 id，不串数据', () async {
    // 远程：id=2 的夹子叫"远程夹"，里面有视频 333
    await reset();
    LocalFav.folders(); // id=1 默认
    final remoteFolder = LocalFav.addFolder(title: '远程夹', privacy: 0);
    expect(remoteFolder.id, 2);
    LocalFav.addItem(
      rid: 333,
      type: LocalFav.videoType,
      folderIds: [remoteFolder.id],
      title: '远程夹视频',
      bvid: 'BV333',
      cid: 3330,
    );
    final remoteBytes = exportBytes();

    // 本机：id=2 的夹子叫"本地夹"，里面有视频 222
    await reset();
    LocalFav.folders();
    final localFolder = LocalFav.addFolder(title: '本地夹', privacy: 0);
    expect(localFolder.id, 2);
    LocalFav.addItem(
      rid: 222,
      type: LocalFav.videoType,
      folderIds: [localFolder.id],
      title: '本地夹视频',
      bvid: 'BV222',
      cid: 2220,
    );

    await LocalDataArchive.import(remoteBytes, replace: false);

    // 本地夹还是"本地夹"，内容还是 222
    expect(LocalFav.folder(2)!.title, '本地夹');
    expect(LocalFav.folder(2)!.mediaCount, 1);
    expect(LocalFav.folderIdsOf(222, LocalFav.videoType), {2});

    // 远程夹另起新 id（3），里面有 333
    final remote = LocalFav.folders().firstWhere((e) => e.title == '远程夹');
    expect(remote.id, isNot(2));
    expect(remote.mediaCount, 1);
    expect(LocalFav.folderIdsOf(333, LocalFav.videoType), {remote.id});
    expect(LocalFav.folderIdsOf(333, LocalFav.videoType), isNot(contains(2)));
  });

  test('非法归档会抛异常，且不改动现有数据', () async {
    await reset();
    LocalFollow.follow(555, name: 'UP5');

    // 不是 zip
    expect(
      () => LocalDataArchive.import(
        Uint8List.fromList([1, 2, 3]),
        replace: true,
      ),
      throwsA(anything),
    );

    // 有效 zip，但没有 meta.json
    Uint8List zipWith(Map<String, String> files) {
      final out = OutputMemoryStream();
      final encoder = ZipEncoder()..startEncode(out);
      for (final e in files.entries) {
        encoder.add(ArchiveFile.string(e.key, e.value));
      }
      encoder.endEncode();
      return out.getBytes();
    }

    await expectLater(
      LocalDataArchive.import(zipWith({'a.txt': 'hi'}), replace: true),
      throwsA(isA<UnsupportedError>()),
    );

    // meta 类型不对
    await expectLater(
      LocalDataArchive.import(
        zipWith({
          'meta.json': jsonEncode({'type': 'data_archive', 'formatVersion': 1 << 16}),
        }),
        replace: true,
      ),
      throwsA(isA<UnsupportedError>()),
    );

    // 格式版本过新
    await expectLater(
      LocalDataArchive.import(
        zipWith({
          'meta.json': jsonEncode({'type': 'local_data', 'formatVersion': 2 << 16}),
        }),
        replace: true,
      ),
      throwsA(isA<UnsupportedError>()),
    );

    // 失败后本机数据没被清掉
    expect(LocalFollow.isFollowed(555), isTrue);
  });
}
