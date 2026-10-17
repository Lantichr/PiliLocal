import 'dart:io';

import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/user.dart';
import 'package:PiliPlus/utils/local_fav.dart';
import 'package:PiliPlus/utils/local_watch_list.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// 这些用例全部在「未登录」状态下运行，因此 [UserHttp] 会走本地分支，不产生任何网络请求。
void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-user-local-test-');
    Hive.init(tempDir.path);
    GStorage.localWatchList = await Hive.openBox<String>('localWatchList');
    GStorage.localFav = await Hive.openBox<String>('localFav');
    GStorage.watchProgress = await Hive.openBox<int>('watchProgress');
    GStorage.localCache = await Hive.openBox('localCache');
    // Pref.buvid 现在读 setting 箱（上游把 buvid 移到 SettingBoxKey）
    GStorage.setting = await Hive.openBox('setting');
  });

  setUp(() async {
    await GStorage.localWatchList.clear();
    await GStorage.watchProgress.clear();
    await GStorage.localCache.clear();
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test('未登录时启用本地模式', () {
    expect(LocalWatchList.enabled, isTrue);
  });

  test('historyList / delHistory / clearHistory 走本地', () async {
    LocalWatchList.putHistory(
      business: 'archive',
      kid: 111,
      oid: 111,
      bvid: 'BV111',
      cid: 1110,
      title: '本地视频',
      videos: 1,
      duration: 100,
      viewAt: 1000,
    );

    final list = await UserHttp.historyList(type: 'all');
    expect(list, isA<Success>());
    expect(list.dataOrNull!.list, hasLength(1));
    expect(list.dataOrNull!.list!.single.title, '本地视频');

    await UserHttp.delHistory('archive_111');
    expect(
      (await UserHttp.historyList(type: 'all')).dataOrNull!.list,
      isEmpty,
    );

    LocalWatchList.putHistory(
      business: 'archive',
      kid: 222,
      oid: 222,
      title: 'x',
      videos: 1,
    );
    await UserHttp.clearHistory();
    expect(
      (await UserHttp.historyList(type: 'all')).dataOrNull!.list,
      isEmpty,
    );
  });

  test('searchHistory 走本地', () async {
    LocalWatchList.putHistory(
      business: 'archive',
      kid: 1,
      oid: 1,
      title: '猫猫',
      authorName: '甲',
      videos: 1,
    );
    LocalWatchList.putHistory(
      business: 'archive',
      kid: 2,
      oid: 2,
      title: '狗狗',
      authorName: '乙',
      videos: 1,
    );
    final res = await UserHttp.searchHistory(pn: 1, keyword: '猫猫');
    expect(res.dataOrNull!.list, hasLength(1));
  });

  test('historyStatus / pauseHistory 走本地且不请求服务端', () async {
    expect((await UserHttp.historyStatus()).dataOrNull, isFalse);
    await UserHttp.pauseHistory(true);
    expect((await UserHttp.historyStatus()).dataOrNull, isTrue);
    await UserHttp.pauseHistory(false);
    expect((await UserHttp.historyStatus()).dataOrNull, isFalse);
  });

  test('seeYouLater / toViewClear 走本地', () async {
    LocalWatchList.putLater(
      aid: 1,
      title: '稍后1',
      bvid: 'BV1',
      cid: 10,
      duration: 100,
      addedAt: 1,
    );
    LocalWatchList.putLater(
      aid: 2,
      title: '稍后2',
      bvid: 'BV2',
      cid: 20,
      duration: 100,
      addedAt: 2,
    );

    final res = await UserHttp.seeYouLater(page: 1);
    expect(res.dataOrNull!.count, 2);
    expect(res.dataOrNull!.list!.first.aid, 2);

    // 注意：toViewDel 会弹 toast，需要 UI 环境，这里只覆盖不弹 toast 的 toViewClear
    await UserHttp.toViewClear();
    expect((await UserHttp.seeYouLater(page: 1)).dataOrNull!.count, 0);
  });

  test('getMediaList 在稍后再看来源返回本地列表', () async {
    LocalWatchList.putLater(
      aid: 1,
      title: '稍后1',
      bvid: 'BV1',
      cid: 10,
      duration: 100,
      ownerMid: 9,
      ownerName: 'UP',
      addedAt: 1,
    );
    // type: 2 == SourceType.watchLater.mediaType
    final res = await UserHttp.getMediaList(type: 2, bizId: 0, ps: 20);
    final items = res.dataOrNull!.mediaList;
    expect(items, hasLength(1));
    expect(items.single.aid, 1);
    expect(items.single.title, '稍后1');
    expect(items.single.cid, 10, reason: 'cid 来自 pages.first.id');
    expect(items.single.upper!.name, 'UP');

    // 收藏夹来源（type: 3）本地返回该夹子的内容
    LocalFav.folders();
    LocalFav.addItem(
      rid: 9,
      type: LocalFav.videoType,
      folderIds: [LocalFav.defaultFolderId],
      title: '收藏的视频',
      bvid: 'BV9',
      cid: 90,
      duration: 100,
      upperName: 'UP9',
    );
    final fav = await UserHttp.getMediaList(
      type: 3,
      bizId: LocalFav.defaultFolderId,
      ps: 20,
    );
    expect(fav.dataOrNull!.mediaList, hasLength(1));
    expect(fav.dataOrNull!.mediaList.single.title, '收藏的视频');
    expect(fav.dataOrNull!.mediaList.single.cid, 90);

    // 其他来源本地返回空，不报错
    final empty = await UserHttp.getMediaList(type: 4, bizId: 0, ps: 20);
    expect(empty.dataOrNull!.mediaList, isEmpty);
  });
}
