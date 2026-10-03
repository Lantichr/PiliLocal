import 'dart:io';

import 'package:PiliPlus/utils/local_follow.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-follow-test-');
    Hive.init(tempDir.path);
    GStorage.localFollow = await Hive.openBox<String>('localFollow');
    GStorage.localCache = await Hive.openBox('localCache');
    GStorage.setting = await Hive.openBox('setting');
  });

  setUp(() => GStorage.localFollow.clear());

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test('未登录时启用本地关注', () {
    expect(LocalFollow.enabled, isTrue);
    expect(LocalFollow.count, 0);
    expect(LocalFollow.isFollowed(111), isFalse);
    expect(LocalFollow.isFollowed(null), isFalse);
  });

  test('关注写入本地并带上昵称/头像', () {
    LocalFollow.follow(111, name: '某UP', face: 'face111');
    expect(LocalFollow.isFollowed(111), isTrue);
    expect(LocalFollow.count, 1);
    expect(LocalFollow.mids, {111});
    expect(LocalFollow.missingInfo(), isEmpty);

    final raw = GStorage.localFollow.get('111')!;
    expect(raw.contains('"name":"某UP"'), isTrue);
    expect(raw.contains('"face":"face111"'), isTrue);
  });

  test('只有 mid 时算缺信息，可回填', () {
    LocalFollow.follow(222);
    expect(LocalFollow.missingInfo(), [222]);

    LocalFollow.updateInfo(222, name: '补的名字');
    expect(LocalFollow.missingInfo(), [222], reason: '头像还缺');

    LocalFollow.updateInfo(222, face: 'face222');
    expect(LocalFollow.missingInfo(), isEmpty);
    expect(GStorage.localFollow.get('222')!.contains('"name":"补的名字"'), isTrue);
  });

  test('只给已关注的用户回填', () {
    LocalFollow.updateInfo(333, name: '不存在');
    expect(LocalFollow.isFollowed(333), isFalse);
    expect(LocalFollow.count, 0);
  });

  test('取关后状态与数据都清掉', () {
    LocalFollow.follow(111, name: 'A', face: 'f');
    LocalFollow.unfollow(111);
    expect(LocalFollow.isFollowed(111), isFalse);
    expect(LocalFollow.count, 0);
    // 重复取关不报错
    LocalFollow.unfollow(111);
    expect(LocalFollow.count, 0);
  });

  test('重复关注保留首次关注时间，并更新昵称', () {
    LocalFollow.follow(111, name: '旧名字', face: 'old');
    final first = GStorage.localFollow.get('111')!;
    LocalFollow.follow(111, name: '新名字');
    final second = GStorage.localFollow.get('111')!;
    expect(second.contains('"name":"新名字"'), isTrue);
    // 时间不变
    String timeOf(String raw) =>
        RegExp(r'"time":(\d+)').firstMatch(raw)!.group(1)!;
    expect(timeOf(second), timeOf(first));
    // 没传头像时保留旧头像
    expect(second.contains('"face":"old"'), isTrue);
  });

  test('列表按关注时间倒序', () {
    LocalFollow.follow(1, name: 'a');
    LocalFollow.follow(2, name: 'b');
    LocalFollow.follow(3, name: 'c');
    // 关注时间精度到秒，直接改写存储里的时间，避免依赖真实时钟
    GStorage.localFollow.put('1', '{"mid":1,"name":"a","time":100}');
    GStorage.localFollow.put('2', '{"mid":2,"name":"b","time":300}');
    GStorage.localFollow.put('3', '{"mid":3,"name":"c","time":200}');
    expect(LocalFollow.orderedMids, [2, 3, 1]);
  });

  test('非法 mid 忽略', () {
    LocalFollow.follow(0);
    LocalFollow.follow(-5);
    expect(LocalFollow.count, 0);
    expect(LocalFollow.isFollowed(0), isFalse);
    expect(LocalFollow.isFollowed(-5), isFalse);
  });

  test('关注/取关会通知界面刷新，重复操作与回填不通知', () {
    var notified = 0;
    void listener() => notified++;
    LocalFollow.revision.addListener(listener);
    addTearDown(() => LocalFollow.revision.removeListener(listener));

    LocalFollow.follow(111, name: 'A');
    expect(notified, 1, reason: '新关注要通知');

    // 重复关注（只更新信息）不通知，避免界面无意义刷新
    LocalFollow.follow(111, name: 'A2');
    expect(notified, 1);

    // 回填昵称/头像不通知（回填是展示层自己触发的，连着补多个会刷很多次）
    LocalFollow.updateInfo(111, face: 'face');
    expect(notified, 1);

    LocalFollow.unfollow(111);
    expect(notified, 2, reason: '取关要通知');

    // 取关不存在的用户不通知
    LocalFollow.unfollow(111);
    expect(notified, 2);
  });
}
