import 'dart:io';

import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/user.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/utils/local_black.dart';
import 'package:PiliPlus/utils/local_follow.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// 未登录时 relationMod / userRelation 走本地分支，不产生网络请求。
void main() {
  // Pref.setBlackMid 会通过 GlobalData 读写设置
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-follow-http-');
    Hive.init(tempDir.path);
    GStorage.localFollow = await Hive.openBox<String>('localFollow');
    GStorage.localCache = await Hive.openBox('localCache');
    GStorage.setting = await Hive.openBox('setting');
  });

  setUp(() async {
    await GStorage.localFollow.clear();
    await GStorage.localCache.clear();
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test('relationMod(act: 1) 本地关注，act 2 取关', () async {
    final follow = await VideoHttp.relationMod(
      mid: 111,
      act: 1,
      reSrc: 11,
      uname: '某UP',
      face: 'face111',
    );
    expect(follow.isSuccess, isTrue);
    expect(LocalFollow.isFollowed(111), isTrue);
    expect(LocalFollow.missingInfo(), isEmpty);

    final unfollow = await VideoHttp.relationMod(mid: 111, act: 2, reSrc: 11);
    expect(unfollow.isSuccess, isTrue);
    expect(LocalFollow.isFollowed(111), isFalse);
  });

  test('userRelation 的关注状态来自本地（attribute 0/2）', () async {
    final before = await UserHttp.userRelation(111);
    expect(before.dataOrNull!.attribute, LocalFollow.attrNone);

    await VideoHttp.relationMod(mid: 111, act: 1, reSrc: 11, uname: '某UP');
    final after = await UserHttp.userRelation(111);
    expect(after.dataOrNull!.attribute, LocalFollow.attrFollowing);
    expect(after.dataOrNull!.special, 0);
  });

  test('拉黑与关注互不影响（act 5/6 仍在本地黑名单）', () async {
    await VideoHttp.relationMod(mid: 111, act: 1, reSrc: 11, uname: 'A');
    await VideoHttp.relationMod(mid: 111, act: 5, reSrc: 11, uname: 'A');
    expect(LocalFollow.isFollowed(111), isTrue);
    expect(LocalBlack.mids, contains(111));

    await VideoHttp.relationMod(mid: 111, act: 6, reSrc: 11);
    expect(LocalFollow.isFollowed(111), isTrue, reason: '解除拉黑不影响关注');
  });

  test('移除粉丝(act 7)等操作仍然报错，不假装成功', () async {
    final res = await VideoHttp.relationMod(mid: 111, act: 7, reSrc: 11);
    expect(res, isA<Error>());
    expect(LocalFollow.isFollowed(111), isFalse);
  });
}
