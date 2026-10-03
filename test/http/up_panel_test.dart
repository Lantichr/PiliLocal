import 'dart:io';

import 'package:PiliPlus/models/dynamics/up.dart';
import 'package:PiliPlus/utils/local_follow.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// 「动态」页头像条的数据来自本地关注列表（未登录时）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-uppanel-');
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

  test('头像条按关注时间倒序展示本地关注', () {
    LocalFollow.follow(111, name: 'UP甲', face: 'face111');
    LocalFollow.follow(222, name: 'UP乙', face: 'face222');
    GStorage.localFollow.put(
      '111',
      '{"mid":111,"name":"UP甲","face":"face111","time":100}',
    );
    GStorage.localFollow.put(
      '222',
      '{"mid":222,"name":"UP乙","face":"face222","time":300}',
    );

    final model = FollowUpModel.fromUpList(LocalFollow.upListJson());
    expect(model.upList!.map((e) => e.mid).toList(), [222, 111]);
    expect(model.upList!.first.uname, 'UP乙');
    expect(model.upList!.first.face, 'face222');
    // 本地没有"有更新/直播"数据
    expect(model.upList!.first.hasUpdate, isNull);
    expect(model.liveUsers, isNull);
    expect(model.hasMore, isFalse);
  });

  test('信息不全的 UP 有兜底昵称（头像条用了 uname!）', () {
    GStorage.localFollow.put('999', '{"mid":999,"time":100}');
    final item = FollowUpModel.fromUpList(LocalFollow.upListJson()).upList!;
    expect(item.single.uname, isNotNull);
    expect(item.single.uname, '用户999');
    expect(item.single.face, isNull);
  });

  test('没有本地关注时头像条为空（只剩「全部动态」）', () {
    final model = FollowUpModel.fromUpList(LocalFollow.upListJson());
    expect(model.upList, isEmpty);
  });
}
