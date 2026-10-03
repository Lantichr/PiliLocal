import 'dart:io';

import 'package:PiliPlus/http/black.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/local_black.dart';
import 'package:PiliPlus/utils/local_follow.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// 未登录状态下 relationMod / blackList 走本地分支，不产生网络请求。
/// （blackList 的昵称回填会联网，这里只断言列表本身。）
void main() {
  // GlobalData 构造会读屏幕尺寸（DeviceUtils -> WidgetsBinding）
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-black-http-test-');
    Hive.init(tempDir.path);
    GStorage.localCache = await Hive.openBox('localCache');
    GStorage.localFollow = await Hive.openBox<String>('localFollow');
    // Pref.setBlackMid 会通过 GlobalData 读写设置
    GStorage.setting = await Hive.openBox('setting');
  });

  setUp(() async {
    await GStorage.localCache.clear();
    await GStorage.localFollow.clear();
    GlobalData().blackMids = <int>{};
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test('relationMod(act: 5) 在本地拉黑并带上昵称/头像', () async {
    final res = await VideoHttp.relationMod(
      mid: 111,
      act: 5,
      reSrc: 11,
      uname: '某UP',
      face: 'face111',
    );
    expect(res.isSuccess, isTrue);
    expect(LocalBlack.mids, contains(111));
    expect(GlobalData().blackMids, contains(111));

    // 昵称/头像齐全时不会触发联网回填
    expect(LocalBlack.missingInfo(), isEmpty);
    final list = await BlackHttp.blackList(pn: 1);
    final item = list.dataOrNull!.list!.single;
    expect(item.mid, 111);
    expect(item.uname, '某UP');
    expect(item.face, 'face111');
    expect(list.dataOrNull!.total, 1);
  });

  test('relationMod(act: 6) 在本地解除拉黑', () async {
    await VideoHttp.relationMod(
      mid: 111,
      act: 5,
      reSrc: 11,
      uname: '某UP',
      face: 'face111',
    );
    final res = await VideoHttp.relationMod(mid: 111, act: 6, reSrc: 11);
    expect(res.isSuccess, isTrue);
    expect(LocalBlack.mids, isNot(contains(111)));
    expect((await BlackHttp.blackList(pn: 1)).dataOrNull!.total, 0);
  });

  test('关注已在 4a 支持本地，移除粉丝等操作仍然报错', () async {
    // act 1 = 关注 → 4a 起走本地关注
    final follow = await VideoHttp.relationMod(
      mid: 111,
      act: 1,
      reSrc: 11,
      uname: 'A',
    );
    expect(follow.isSuccess, isTrue);
    expect(LocalFollow.isFollowed(111), isTrue);
    expect(LocalBlack.mids, isEmpty, reason: '关注不应写进黑名单');

    // act 7 = 移除粉丝 → 仍需要登录
    final removeFan = await VideoHttp.relationMod(mid: 111, act: 7, reSrc: 11);
    expect(removeFan, isA<Error>());
  });

  test('黑名单管理页的移除会同步本地集合', () async {
    await VideoHttp.relationMod(
      mid: 111,
      act: 5,
      reSrc: 11,
      uname: 'A',
      face: 'faceA',
    );
    await VideoHttp.relationMod(
      mid: 222,
      act: 5,
      reSrc: 11,
      uname: 'B',
      face: 'faceB',
    );
    expect((await BlackHttp.blackList(pn: 1)).dataOrNull!.total, 2);

    // 管理页的移除按钮走的就是 act 6
    await VideoHttp.relationMod(mid: 111, act: 6, reSrc: 11);
    final list = await BlackHttp.blackList(pn: 1);
    expect(list.dataOrNull!.total, 1);
    expect(list.dataOrNull!.list!.single.mid, 222);
  });
}
