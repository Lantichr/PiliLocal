import 'dart:io';

import 'package:PiliPlus/utils/local_dislike.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-dislike-test-');
    Hive.init(tempDir.path);
    GStorage.localCache = await Hive.openBox('localCache');
    GStorage.setting = await Hive.openBox('setting');
  });

  setUp(() => GStorage.localCache.clear());

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test('未登录时启用本地不感兴趣', () {
    expect(LocalDislike.enabled, isTrue);
    expect(LocalDislike.count, 0);
    expect(LocalDislike.containsAid(111), isFalse);
  });

  test('标记后立即生效（含缓存失效）', () {
    LocalDislike.add(aid: 111, title: '某个视频');
    expect(LocalDislike.containsAid(111), isTrue);
    expect(LocalDislike.count, 1);
    // 缓存被清掉，重新从存储解析
    expect(LocalDislike.aids, {111});
  });

  test('重复标记不会产生多条', () {
    LocalDislike.add(aid: 111, title: 'A');
    LocalDislike.add(aid: 111, title: 'B');
    expect(LocalDislike.count, 1);
    // 后写入的标题覆盖前者
    final raw = GStorage.localCache.get(LocalCacheKey.dislikedItems) as String;
    expect(raw.contains('"title":"B"'), isTrue);
  });

  test('撤销后恢复显示，未标记时撤销是空操作', () {
    LocalDislike.add(aid: 111);
    LocalDislike.remove(111);
    expect(LocalDislike.containsAid(111), isFalse);
    expect(LocalDislike.count, 0);

    // 再次撤销不报错
    LocalDislike.remove(111);
    expect(LocalDislike.count, 0);
  });

  test('非法 aid 被忽略', () {
    LocalDislike.add(aid: 0);
    LocalDislike.add(aid: -5);
    expect(LocalDislike.count, 0);
    expect(LocalDislike.containsAid(0), isFalse);
    expect(LocalDislike.containsAid(null), isFalse);
  });

  test('清空', () {
    LocalDislike.add(aid: 1);
    LocalDislike.add(aid: 2);
    expect(LocalDislike.count, 2);
    LocalDislike.clear();
    expect(LocalDislike.count, 0);
    expect(LocalDislike.containsAid(1), isFalse);
  });

  test('存储损坏时按空处理，不影响启动', () {
    GStorage.localCache.put(LocalCacheKey.dislikedItems, 'not-json');
    expect(LocalDislike.count, 0);
    expect(LocalDislike.containsAid(111), isFalse);
    // 仍可正常写入
    LocalDislike.add(aid: 111);
    expect(LocalDislike.containsAid(111), isTrue);
  });
}
