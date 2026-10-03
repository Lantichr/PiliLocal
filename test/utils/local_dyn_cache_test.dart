import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/utils/local_dyn_cache.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-dyncache-');
    Hive.init(tempDir.path);
    GStorage.dynCache = await Hive.openBox<String>('dynCache');
  });

  setUp(() => GStorage.dynCache.clear());

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  Map<String, dynamic> sample(int n) => {
    'has_more': true,
    'offset': 'off$n',
    'items': [
      {'id_str': 'dyn$n'},
    ],
  };

  test('写入后能按 mid + offset 读回原始 data', () {
    LocalDynCache.put(111, null, sample(1));
    LocalDynCache.put(111, 'off1', sample(2));
    LocalDynCache.put(222, null, sample(3));

    expect(LocalDynCache.get(111, null)?['offset'], 'off1');
    expect(LocalDynCache.get(111, 'off1')?['offset'], 'off2');
    expect(LocalDynCache.get(222, null)?['offset'], 'off3');
    // 不同 UP / 不同页互不串
    expect(LocalDynCache.get(333, null), isNull);
    expect(LocalDynCache.get(111, 'off9'), isNull);
  });

  test('超过 TTL 的缓存不再返回并会被清掉', () {
    LocalDynCache.put(111, null, sample(1));
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    // 未过期
    expect(LocalDynCache.get(111, null, now: now), isNotNull);
    // 过期（TTL 之后）
    final later = now + LocalDynCache.ttl.inSeconds + 10;
    expect(LocalDynCache.get(111, null, now: later), isNull);
    expect(GStorage.dynCache.isEmpty, isTrue, reason: '过期项应被删除');
  });

  test('存储损坏时按没有缓存处理，不影响请求', () {
    GStorage.dynCache.put('111:', 'not-json');
    expect(LocalDynCache.get(111, null), isNull);
    GStorage.dynCache.put('222:', '{"t":"x","d":1}');
    expect(LocalDynCache.get(222, null), isNull);
    // 仍可正常写入
    LocalDynCache.put(222, null, sample(9));
    expect(LocalDynCache.get(222, null)?['offset'], 'off9');
  });

  test('超过条数上限时丢掉最久未使用的（可调小上限以便测试）', () {
    final savedEntries = LocalDynCache.maxEntries;
    final savedChars = LocalDynCache.maxTotalChars;
    LocalDynCache.maxEntries = 3;
    LocalDynCache.maxTotalChars = 1 << 30; // 本用例只验证条数
    addTearDown(() {
      LocalDynCache.maxEntries = savedEntries;
      LocalDynCache.maxTotalChars = savedChars;
    });

    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    for (var i = 0; i < 5; i++) {
      GStorage.dynCache.put(
        '${1000 + i}:',
        jsonEncode({
          't': now - 100 + i,
          'd': sample(i),
        }),
      );
    }
    // 再写一条触发清理
    LocalDynCache.put(9999, null, sample(999));
    expect(GStorage.dynCache.length, lessThanOrEqualTo(3));
    // 最新的还在，最旧的被淘汰
    expect(LocalDynCache.get(1000 + 4, null), isNotNull);
    expect(LocalDynCache.get(1000, null), isNull);
  });

  test('超过体积上限时也按最久未使用淘汰', () {
    final savedEntries = LocalDynCache.maxEntries;
    final savedChars = LocalDynCache.maxTotalChars;
    LocalDynCache.maxEntries = 1000;
    LocalDynCache.maxTotalChars = 400; // 只够放一条大页
    addTearDown(() {
      LocalDynCache.maxEntries = savedEntries;
      LocalDynCache.maxTotalChars = savedChars;
    });

    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    GStorage.dynCache.put(
      '111:',
      jsonEncode({
        't': now - 100,
        'd': {'blob': 'x' * 300},
      }),
    );
    GStorage.dynCache.put(
      '222:',
      jsonEncode({
        't': now - 50,
        'd': {'blob': 'y' * 300},
      }),
    );
    // 写入新的（同时触发清理）
    LocalDynCache.put(333, null, {'blob': 'z' * 100});

    // 最旧的先被淘汰，最近写的还在
    expect(LocalDynCache.get(111, null), isNull);
    expect(LocalDynCache.get(333, null), isNotNull);
    expect(GStorage.dynCache.length, lessThan(3));
  });

  test('读到缓存会续期"最近使用时间"（LRU）', () {
    final savedEntries = LocalDynCache.maxEntries;
    final savedChars = LocalDynCache.maxTotalChars;
    final savedTouch = LocalDynCache.touchIntervalSeconds;
    LocalDynCache.maxEntries = 2;
    LocalDynCache.maxTotalChars = 1 << 30;
    LocalDynCache.touchIntervalSeconds = 0; // 每次都续期
    addTearDown(() {
      LocalDynCache.maxEntries = savedEntries;
      LocalDynCache.maxTotalChars = savedChars;
      LocalDynCache.touchIntervalSeconds = savedTouch;
    });

    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    GStorage.dynCache.put(
      '111:',
      jsonEncode({
        't': now - 100,
        'd': sample(1),
      }),
    );
    GStorage.dynCache.put(
      '222:',
      jsonEncode({
        't': now - 50,
        'd': sample(2),
      }),
    );

    // 读一下最旧的，它应被续期成"最近使用"
    expect(LocalDynCache.get(111, null), isNotNull);

    // 写入新条目触发淘汰：应淘汰更久没用的 222，保留刚读过的 111
    LocalDynCache.put(333, null, sample(3));
    expect(LocalDynCache.get(111, null), isNotNull);
    expect(LocalDynCache.get(222, null), isNull);
  });

  test('remove 只清掉指定的一页（手动刷新时绕过缓存）', () {
    LocalDynCache.put(111, null, sample(1));
    LocalDynCache.put(111, 'off1', sample(2));

    LocalDynCache.remove(111, null);
    expect(LocalDynCache.get(111, null), isNull);
    expect(LocalDynCache.get(111, 'off1'), isNotNull);

    // 删不存在的也不报错
    LocalDynCache.remove(999, null);
  });

  test('清空', () async {
    LocalDynCache.put(111, null, sample(1));
    expect(GStorage.dynCache.containsKey('111:'), isTrue);
    LocalDynCache.clear();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(GStorage.dynCache.isEmpty, isTrue);
    expect(LocalDynCache.get(111, null), isNull);
  });
}
