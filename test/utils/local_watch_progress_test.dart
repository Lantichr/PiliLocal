import 'dart:io';

import 'package:PiliPlus/utils/local_watch_progress.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-progress-test-');
    Hive.init(tempDir.path);
    GStorage.watchProgress = await Hive.openBox<int>('watchProgress');
    GStorage.localCache = await Hive.openBox('localCache');
    // Pref.buvid 现在读 setting 箱（上游把 buvid 移到 SettingBoxKey）
    GStorage.setting = await Hive.openBox('setting');
  });

  setUp(() async {
    await GStorage.watchProgress.clear();
    await GStorage.localCache.clear();
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test('保存与读取进度', () {
    LocalWatchProgress.put(111, 5000);
    expect(LocalWatchProgress.get(111), 5000);
    expect(LocalWatchProgress.get(222), 0);
  });

  test('非正数进度不写入', () {
    LocalWatchProgress.put(111, 0);
    LocalWatchProgress.put(111, -1);
    expect(LocalWatchProgress.get(111), 0);
    expect(GStorage.watchProgress.containsKey('111'), isFalse);
  });

  test('接近片尾视为已看完（与离线文件源判定一致）', () {
    LocalWatchProgress.put(111, 9900);
    expect(LocalWatchProgress.get(111, total: 10000), 0);
    expect(LocalWatchProgress.get(111), 9900, reason: '没有总时长时不做已看完判断');
  });

  test('标记已看完记为整段时长', () {
    LocalWatchProgress.markCompleted(111, 10000);
    expect(GStorage.watchProgress.get('111'), 10000);
    expect(LocalWatchProgress.get(111, total: 10000), 0);
  });

  test('时长未知时不写入已看完', () {
    LocalWatchProgress.markCompleted(112, 0);
    expect(LocalWatchProgress.get(112), 0);
    expect(GStorage.watchProgress.containsKey('112'), isFalse);
  });

  test('进度按分P（cid）隔离', () {
    LocalWatchProgress.put(1, 1000);
    LocalWatchProgress.put(2, 2000);
    expect(LocalWatchProgress.get(1), 1000);
    expect(LocalWatchProgress.get(2), 2000);
  });

  test('记录并读取最后观看的分P', () {
    LocalWatchProgress.putLastCid('BV1xx411c7mD', 456);
    expect(LocalWatchProgress.getLastCid('BV1xx411c7mD'), 456);
    expect(LocalWatchProgress.getLastCid('BV1yy411c7mD'), isNull);
    expect(LocalWatchProgress.getLastCid(''), isNull);
  });

  test('非法参数不会覆盖已有记录', () {
    LocalWatchProgress.putLastCid('BV1xx411c7mD', 456);
    LocalWatchProgress.putLastCid('', 789);
    LocalWatchProgress.putLastCid('BV1xx411c7mD', 0);
    expect(LocalWatchProgress.getLastCid('BV1xx411c7mD'), 456);
  });
}
