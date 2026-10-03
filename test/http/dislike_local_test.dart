import 'dart:io';

import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/utils/local_dislike.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// 未登录时 feedDislike / feedDislikeCancel 走本地分支，不产生网络请求。
void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-dislike-http-');
    Hive.init(tempDir.path);
    GStorage.localCache = await Hive.openBox('localCache');
    GStorage.setting = await Hive.openBox('setting');
  });

  setUp(() => GStorage.localCache.clear());

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test('feedDislike 在未登录时写入本地隐藏列表', () async {
    final res = await VideoHttp.feedDislike(
      goto: 'av',
      id: 80433022,
      reasonId: 1,
    );
    expect(res.isSuccess, isTrue);
    expect(LocalDislike.containsAid(80433022), isTrue);
  });

  test('feedDislikeCancel 撤销本地隐藏', () async {
    await VideoHttp.feedDislike(goto: 'av', id: 80433022, reasonId: 1);
    final res = await VideoHttp.feedDislikeCancel(goto: 'av', id: 80433022);
    expect(res.isSuccess, isTrue);
    expect(LocalDislike.containsAid(80433022), isFalse);
  });

  test('反馈类型参数（feedbackId）同样走本地', () async {
    final res = await VideoHttp.feedDislike(
      goto: 'av',
      id: 111,
      feedbackId: 2,
    );
    expect(res.isSuccess, isTrue);
    expect(LocalDislike.containsAid(111), isTrue);
  });
}
