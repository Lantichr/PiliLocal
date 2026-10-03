import 'dart:io';

import 'package:PiliPlus/http/follow.dart';
import 'package:PiliPlus/http/member.dart';
import 'package:PiliPlus/utils/local_follow.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// 未登录时「我的-关注」列表来自本地，不产生网络请求。
/// （关注时缺昵称/头像的条目会触发名片接口回填，这里让条目信息完整。）
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-followpage-');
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

  void followAll() {
    LocalFollow.follow(111, name: 'UP甲', face: 'face111');
    LocalFollow.follow(222, name: 'UP乙', face: 'face222');
    LocalFollow.follow(333, name: 'UP丙', face: 'face333');
    // 关注时间精度到秒，直接改写保证顺序确定
    GStorage.localFollow.put('111', '{"mid":111,"name":"UP甲","face":"face111","time":100}');
    GStorage.localFollow.put('222', '{"mid":222,"name":"UP乙","face":"face222","time":300}');
    GStorage.localFollow.put('333', '{"mid":333,"name":"UP丙","face":"face333","time":200}');
  }

  test('followings 返回本地关注列表（按关注时间倒序）', () async {
    followAll();
    final res = await FollowHttp.followings(vmid: 0, pn: 1, ps: 20);
    final data = res.dataOrNull!;
    expect(data.total, 3);
    expect(data.list!.map((e) => e.mid).toList(), [222, 333, 111]);
    final first = data.list!.first;
    expect(first.uname, 'UP乙');
    expect(first.face, 'face222');
    // 列表项用 attribute != -1 判断「已关注」
    expect(first.attribute, LocalFollow.attrFollowing);
  });

  test('followings 分页与 total', () async {
    followAll();
    final p1 = (await FollowHttp.followings(vmid: 0, pn: 1, ps: 2)).dataOrNull!;
    expect(p1.list, hasLength(2));
    expect(p1.total, 3);
    final p2 = (await FollowHttp.followings(vmid: 0, pn: 2, ps: 2)).dataOrNull!;
    expect(p2.list, hasLength(1));
    final p3 = (await FollowHttp.followings(vmid: 0, pn: 3, ps: 2)).dataOrNull!;
    expect(p3.list, isEmpty);
    expect(p3.total, 3);
  });

  test('没有本地关注时返回空列表（页面显示空状态）', () async {
    final data = (await FollowHttp.followings(vmid: 0, pn: 1)).dataOrNull!;
    expect(data.total, 0);
    expect(data.list, isEmpty);
  });

  test('信息不全的条目有兜底文案，不会因 uname!/face! 崩', () async {
    // 直接从本地写入一条只有 mid 的关注
    GStorage.localFollow.put('999', '{"mid":999,"time":100}');
    final data = (await FollowHttp.followings(vmid: 0, pn: 1)).dataOrNull!;
    final item = data.list!.single;
    expect(item.uname, isNotNull);
    expect(item.uname, '用户999');
    expect(item.face, isNotNull);
  });

  test('未登录时关注分组返回空（页面自建「全部关注」页签）', () async {
    final res = await MemberHttp.followUpTags();
    expect(res.dataOrNull, isEmpty);
  });
}
