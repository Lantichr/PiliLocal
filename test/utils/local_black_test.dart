import 'dart:io';

import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/local_black.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  // GlobalData 构造会读屏幕尺寸（DeviceUtils -> WidgetsBinding）
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-black-test-');
    Hive.init(tempDir.path);
    GStorage.localCache = await Hive.openBox('localCache');
    // Pref.setBlackMid 会通过 GlobalData 读写设置
    GStorage.setting = await Hive.openBox('setting');
  });

  setUp(() async {
    await GStorage.localCache.clear();
    GlobalData().blackMids = <int>{};
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test('未登录时启用本地黑名单', () {
    expect(LocalBlack.enabled, isTrue);
  });

  test('拉黑写入本地集合与昵称，推荐流过滤直接生效', () {
    LocalBlack.block(111, uname: '某UP', face: 'face111');
    expect(LocalBlack.mids, contains(111));
    // 推荐/热门/相关视频的解析读的就是 GlobalData().blackMids
    expect(GlobalData().blackMids, contains(111));
    expect(Pref.blackMids, contains(111));

    final list = LocalBlack.list(pn: 1);
    expect(list.total, 1);
    final item = list.list!.single;
    expect(item.mid, 111);
    expect(item.uname, '某UP');
    expect(item.face, 'face111');
    expect(item.mtime, isPositive);
  });

  test('未提供昵称时展示占位名（管理页用了 uname!）', () {
    LocalBlack.block(222);
    final item = LocalBlack.list(pn: 1).list!.single;
    expect(item.uname, isNotNull);
    expect(item.uname, '用户222');
    expect(LocalBlack.missingInfo(), [222]);
  });

  test('只有昵称没有头像时同样需要回填', () {
    // 视频卡片拉黑时能拿到昵称，但 BaseOwner 没有 face
    LocalBlack.block(111, uname: '某UP');
    expect(LocalBlack.missingInfo(), [111]);

    // 只补头像也算补齐
    LocalBlack.updateInfo(111, face: 'face111');
    expect(LocalBlack.missingInfo(), isEmpty);
    expect(LocalBlack.list(pn: 1).list!.single.face, 'face111');
  });

  test('解除拉黑同时清掉集合与信息', () {
    LocalBlack.block(111, uname: '某UP');
    LocalBlack.unblock(111);
    expect(LocalBlack.mids, isNot(contains(111)));
    expect(GlobalData().blackMids, isNot(contains(111)));
    expect(LocalBlack.list(pn: 1).total, 0);
    expect(LocalBlack.missingInfo(), isEmpty);
  });

  test('列表按拉黑时间倒序，且本地不分页', () {
    LocalBlack.block(1, uname: 'a');
    LocalBlack.block(2, uname: 'b');
    LocalBlack.block(3, uname: 'c');
    final list = LocalBlack.list(pn: 1, ps: 2);
    // 一次性返回全部：管理页 dispose 回写集合时不会丢条目
    expect(list.list, hasLength(3));
    expect(list.total, 3);
    expect(LocalBlack.list(pn: 2).list, isEmpty);
  });

  test('回填昵称/头像只补缺失项', () {
    LocalBlack.block(111);
    LocalBlack.block(222, uname: '已有名字', face: 'face222');
    expect(LocalBlack.missingInfo(), [111]);

    LocalBlack.updateInfo(111, uname: '补上的名字', face: 'face');
    expect(LocalBlack.missingInfo(), isEmpty);
    final item = LocalBlack.list(
      pn: 1,
    ).list!.firstWhere((e) => e.mid == 111);
    expect(item.uname, '补上的名字');
    expect(item.face, 'face');

    // 什么都不传时不写入
    LocalBlack.block(333);
    LocalBlack.updateInfo(333);
    expect(LocalBlack.missingInfo(), contains(333));
  });
}
