import 'dart:io';

import 'package:PiliPlus/utils/local_watch_list.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-watchlist-test-');
    Hive.init(tempDir.path);
    GStorage.localWatchList = await Hive.openBox<String>('localWatchList');
    GStorage.watchProgress = await Hive.openBox<int>('watchProgress');
    // Pref.buvid 现在读 setting 箱（上游把 buvid 移到 SettingBoxKey）
    GStorage.setting = await Hive.openBox('setting');
  });

  setUp(() async {
    await GStorage.localWatchList.clear();
    await GStorage.watchProgress.clear();
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  void putArchive({
    required int aid,
    String title = '视频',
    String author = 'UP',
    int viewAt = 1000,
    int progress = 0,
    int duration = 100,
  }) {
    LocalWatchList.putHistory(
      business: 'archive',
      kid: aid,
      oid: aid,
      bvid: 'BV$aid',
      cid: aid * 10,
      page: 1,
      title: title,
      cover: 'cover$aid',
      videos: 1,
      authorName: author,
      authorMid: aid,
      duration: duration,
      progress: progress,
      viewAt: viewAt,
    );
  }

  test('写入并读出一条观看记录', () {
    putArchive(aid: 111, title: '测试视频', author: '某UP', viewAt: 1234);
    final data = LocalWatchList.listHistory(type: 'all');
    expect(data.list, hasLength(1));
    final item = data.list!.single;
    expect(item.title, '测试视频');
    expect(item.authorName, '某UP');
    expect(item.viewAt, 1234);
    expect(item.videos, 1);
    expect(item.kid, 111);
    expect(item.history.oid, 111);
    expect(item.history.bvid, 'BV111');
    expect(item.history.cid, 1110);
    expect(item.history.business, 'archive');
  });

  test('标题为空或 id 非法时不写入', () {
    LocalWatchList.putHistory(
      business: 'archive',
      kid: 1,
      oid: 1,
      title: '',
    );
    LocalWatchList.putHistory(
      business: 'archive',
      kid: 0,
      oid: 0,
      title: 'x',
    );
    expect(LocalWatchList.listHistory(type: 'all').list, isEmpty);
  });

  test('同一稿件重复观看只更新同一条', () {
    putArchive(aid: 111, title: '第一次', progress: 10, viewAt: 100);
    putArchive(aid: 111, title: '第二次', progress: 50, viewAt: 200);
    final list = LocalWatchList.listHistory(type: 'all').list!;
    expect(list, hasLength(1));
    expect(list.single.title, '第二次');
    expect(list.single.progress, 50);
    expect(list.single.viewAt, 200);
  });

  test('按 view_at + oid 游标分页，不重复不遗漏', () {
    for (var i = 1; i <= 25; i++) {
      putArchive(aid: i, title: '视频$i', viewAt: 1000 + i);
    }
    final first = LocalWatchList.listHistory(type: 'all').list!;
    expect(first, hasLength(LocalWatchList.pageSize));
    // 最新的排在最前
    expect(first.first.history.oid, 25);

    final last = first.last;
    final second = LocalWatchList.listHistory(
      type: 'all',
      max: last.history.oid,
      viewAt: last.viewAt,
    ).list!;
    expect(second, hasLength(5));

    final ids = {...first.map((e) => e.history.oid), ...second.map((e) => e.history.oid)};
    expect(ids, hasLength(25));
  });

  test('按业务类型过滤', () {
    putArchive(aid: 111);
    LocalWatchList.putHistory(
      business: 'pgc',
      kid: 222,
      oid: 222,
      epid: 222,
      title: '番剧',
      videos: 1,
    );
    expect(LocalWatchList.listHistory(type: 'all').list, hasLength(2));
    expect(LocalWatchList.listHistory(type: 'pgc').list, hasLength(1));
    expect(
      LocalWatchList.listHistory(type: 'pgc').list!.single.title,
      '番剧',
    );
  });

  test('按 business_kid 删除与清空', () {
    putArchive(aid: 111);
    putArchive(aid: 222);
    LocalWatchList.delHistory('archive_111');
    expect(LocalWatchList.listHistory(type: 'all').list, hasLength(1));

    LocalWatchList.delHistory('archive_222,pgc_333');
    expect(LocalWatchList.listHistory(type: 'all').list, isEmpty);

    putArchive(aid: 333);
    LocalWatchList.clearHistory();
    expect(LocalWatchList.listHistory(type: 'all').list, isEmpty);
  });

  test('搜索观看记录（标题或UP名）并分页', () {
    putArchive(aid: 1, title: '猫猫视频', author: '甲');
    putArchive(aid: 2, title: '狗狗视频', author: '乙');
    putArchive(aid: 3, title: '其他', author: '猫猫UP');
    expect(LocalWatchList.searchHistory(pn: 1, keyword: '猫猫').list, hasLength(2));
    expect(LocalWatchList.searchHistory(pn: 1, keyword: '狗狗').list, hasLength(1));
    expect(LocalWatchList.searchHistory(pn: 1, keyword: '不存在').list, isEmpty);
    expect(LocalWatchList.searchHistory(pn: 2, keyword: '猫猫').list, isEmpty);
  });

  test('稍后再看：写入、排序、计数与分页', () {
    for (var i = 1; i <= 25; i++) {
      LocalWatchList.putLater(
        aid: i,
        title: '稍后$i',
        bvid: 'BV$i',
        cid: i,
        duration: 100,
        ownerMid: i,
        ownerName: 'UP$i',
        addedAt: 1000 + i,
      );
    }
    final page1 = LocalWatchList.listLater(page: 1);
    expect(page1.count, 25);
    expect(page1.list, hasLength(LocalWatchList.pageSize));
    // 默认按加入时间倒序
    expect(page1.list!.first.aid, 25);
    expect(page1.list!.first.owner!.name, 'UP25');
    expect(page1.list!.first.duration, 100);

    final page2 = LocalWatchList.listLater(page: 2);
    expect(page2.list, hasLength(5));
    expect(page2.count, 25);

    final asc = LocalWatchList.listLater(page: 1, asc: true);
    expect(asc.list!.first.aid, 1);
  });

  test('稍后再看：未看完过滤与关键词', () {
    LocalWatchList.putLater(aid: 1, title: '看完的', duration: 100, progress: -1, addedAt: 1);
    LocalWatchList.putLater(aid: 2, title: '没看完的', duration: 100, progress: 30, addedAt: 2);
    expect(LocalWatchList.listLater(page: 1).count, 2);
    final unfinished = LocalWatchList.listLater(page: 1, viewed: 2);
    expect(unfinished.count, 1);
    expect(unfinished.list!.single.aid, 2);
    expect(LocalWatchList.listLater(page: 1, keyword: '看完').count, 2);
    expect(LocalWatchList.listLater(page: 1, keyword: '没看').count, 1);
  });

  test('稍后再看：删除、清空已看完、清空全部', () {
    LocalWatchList.putLater(aid: 1, title: 'a', duration: 1, progress: -1);
    LocalWatchList.putLater(aid: 2, title: 'b', duration: 1, progress: 5);
    LocalWatchList.delLater('1,2');
    expect(LocalWatchList.listLater(page: 1).count, 0);

    LocalWatchList.putLater(aid: 1, title: 'a', duration: 1, progress: -1);
    LocalWatchList.putLater(aid: 2, title: 'b', duration: 1, progress: 5);
    LocalWatchList.clearLater(2);
    final left = LocalWatchList.listLater(page: 1);
    expect(left.count, 1);
    expect(left.list!.single.aid, 2);

    LocalWatchList.clearLater();
    expect(LocalWatchList.listLater(page: 1).count, 0);
  });

  test('更新稍后再看进度只影响已存在的条目', () {
    LocalWatchList.putLater(aid: 1, title: 'a', duration: 100, progress: 0);
    LocalWatchList.updateLaterProgress(1, 42);
    expect(LocalWatchList.listLater(page: 1).list!.single.progress, 42);
    LocalWatchList.updateLaterProgress(999, 42);
    expect(LocalWatchList.listLater(page: 1).count, 1);
  });

  test('稍后再看带播放量与弹幕数', () {
    LocalWatchList.putLater(
      aid: 1,
      title: 'a',
      bvid: 'BV1',
      cid: 10,
      duration: 100,
      view: 12345,
      danmaku: 678,
      addedAt: 1,
    );
    final item = LocalWatchList.listLater(page: 1).list!.single;
    expect(item.stat!.view, 12345);
    expect(item.stat!.danmaku, 678);
  });

  test('缺失播放量的条目可被回填，且只回填一次', () {
    LocalWatchList.putLater(aid: 1, title: 'a', bvid: 'BV1', cid: 10, addedAt: 1);
    LocalWatchList.putLater(
      aid: 2,
      title: 'b',
      bvid: 'BV2',
      cid: 20,
      view: 999,
      addedAt: 2,
    );
    // 没有 bvid 的条目无法回填
    LocalWatchList.putLater(aid: 3, title: 'c', cid: 30, addedAt: 3);

    final missing = LocalWatchList.laterMissingStat();
    expect(missing, hasLength(1));
    expect(missing.single.aid, 1);
    expect(missing.single.bvid, 'BV1');

    LocalWatchList.updateLaterStat(1, view: 555, danmaku: 66);
    final item = LocalWatchList.listLater(
      page: 1,
    ).list!.firstWhere((e) => e.aid == 1);
    expect(item.stat!.view, 555);
    expect(item.stat!.danmaku, 66);
    expect(LocalWatchList.laterMissingStat(), isEmpty);

    // 不存在的条目不会被创建
    LocalWatchList.updateLaterStat(999, view: 1);
    expect(LocalWatchList.listLater(page: 1).count, 3);
  });

  test('进度换算：秒 / 已看完 / 无进度', () {
    expect(LocalWatchList.progressFromMilliseconds(0, 100000), 0);
    expect(LocalWatchList.progressFromMilliseconds(30000, 100000), 30);
    expect(LocalWatchList.progressFromMilliseconds(99900, 100000), -1);
    expect(LocalWatchList.progressFromMilliseconds(30000, null), 30);
  });

  test('观看记录的进度以本地播放进度为准', () {
    putArchive(aid: 111, duration: 100, progress: 0);
    GStorage.watchProgress.put('1110', 30000);
    expect(LocalWatchList.listHistory(type: 'all').list!.single.progress, 30);
    // 接近片尾视为已看完
    GStorage.watchProgress.put('1110', 99900);
    expect(LocalWatchList.listHistory(type: 'all').list!.single.progress, -1);
  });

  test('稍后再看的进度与未看完过滤同样取自本地播放进度', () {
    LocalWatchList.putLater(
      aid: 1,
      title: 'a',
      cid: 10,
      duration: 100,
      progress: 0,
    );
    GStorage.watchProgress.put('10', 60000);
    final unfinished = LocalWatchList.listLater(page: 1, viewed: 2);
    expect(unfinished.count, 1);
    expect(unfinished.list!.single.progress, 60);

    GStorage.watchProgress.put('10', 100000);
    expect(LocalWatchList.listLater(page: 1, viewed: 2).count, 0);
    expect(LocalWatchList.listLater(page: 1).list!.single.progress, -1);
  });
}
