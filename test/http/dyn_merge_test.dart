import 'dart:io';

import 'package:PiliPlus/http/member.dart';
import 'package:PiliPlus/models/dynamics/result.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// 服务端 `load_next` 时会连取几页，合并时不能丢内容、不能重复。
void main() {
  late Directory tempDir;

  setUpAll(() async {
    // DynamicsDataModel 的静态过滤开关会读 Pref（setting box）
    tempDir = await Directory.systemTemp.createTemp('piliplus-dynmerge-');
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  DynamicsDataModel page({
    required List<String?> ids,
    required String offset,
    bool? hasMore,
    int? total,
    bool loadNext = false,
  }) => DynamicsDataModel.fromJson({
    'offset': offset,
    'has_more': hasMore,
    'total': total,
    'load_next': loadNext,
    'items': ids.map((e) => {'id_str': e}).toList(),
  });

  test('合并两页并按 idStr 去重，顺序保持', () {
    final first = page(ids: ['a', 'b'], offset: 'off1', hasMore: true);
    final second = page(ids: ['b', 'c'], offset: 'off2', hasMore: false, total: 9);
    final merged = MemberHttp.mergeDyn(first, second);

    expect(merged.items!.map((e) => e.idStr).toList(), ['a', 'b', 'c']);
    // 游标/是否还有更多/总数用后面那页的
    expect(merged.offset, 'off2');
    expect(merged.hasMore, isFalse);
    expect(merged.total, 9);
    // 合并后不应再让调用方跟着 load_next 递归
    expect(merged.loadNext, isFalse);
  });

  test('两页都为空时 items 保持 null（页面显示空态）', () {
    final merged = MemberHttp.mergeDyn(
      page(ids: const [], offset: 'a', hasMore: true),
      page(ids: const [], offset: 'b', hasMore: false),
    );
    expect(merged.items, isNull);
    expect(merged.offset, 'b');
  });

  test('idStr 为空时不参与去重，但也不会丢', () {
    final merged = MemberHttp.mergeDyn(
      page(ids: [null, 'a'], offset: 'a', hasMore: true),
      page(ids: [null, 'a'], offset: 'b', hasMore: false),
    );
    // 两条没有 id 的都保留，重复的 'a' 只留一条
    expect(merged.items, hasLength(3));
  });
}
