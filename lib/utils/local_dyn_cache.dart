import 'dart:convert';

import 'package:PiliPlus/utils/storage.dart';
import 'package:hive_ce/hive.dart';

/// 空间动态（`/x/polymer/web-dynamic/v1/feed/space`）的本地缓存。
///
/// 只做**兜底**用：仍然优先请求网络，只有在服务端返回空页或失败时才回退到缓存，
/// 这样既不会显示过期数据、又不会因为服务端偶发抽风而让页面变成"没有数据"。
/// 存的是接口原始 `data`，读取时交给 `DynamicsDataModel.fromJson` 重新解析，
/// 所以字段增减都不会让缓存失效。
abstract final class LocalDynCache {
  /// 最多保留多少条（每个 UP 的每一页算一条）。
  /// 真的动态一页（20 条含 modules/转发原动态）通常是几十到几百 KB，
  /// 所以条数和体积都要限，超了先丢"最久没被用过"的。
  static int maxEntries = 400;

  /// 总占用上限（按 JSON 字符数估算，O(1) 读取长度、不必逐字节扫）。
  /// 中文一个字在磁盘上是 3 字节，所以实际磁盘占用大概在这个数字的 1~3 倍。
  static int maxTotalChars = 12 * 1024 * 1024;

  /// 命中缓存后多久才刷新一次"最近使用时间"（避免每次读都写盘）
  static int touchIntervalSeconds = 600;

  /// 兜底数据的最长保留时间
  static const Duration ttl = Duration(days: 3);

  static Box<String> get _box => GStorage.dynCache;

  static String _keyOf(int mid, String? offset) => '$mid:${offset ?? ''}';

  /// 读取缓存；[now] 仅用于测试注入时间
  static Map<String, dynamic>? get(int mid, String? offset, {int? now}) {
    final key = _keyOf(mid, offset);
    final raw = _box.get(key);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final time = decoded['t'];
      final data = decoded['d'];
      if (time is! int || data is! Map) return null;
      final current = now ?? _nowSeconds;
      if (current - time > ttl.inSeconds) {
        _box.delete(key);
        return null;
      }
      // 命中即"续期最近使用时间"（LRU），让常看的 UP 不容易被淘汰
      if (current - time > touchIntervalSeconds) {
        _box.put(
          key,
          jsonEncode({'t': current, 'd': data}),
        );
      }
      return Map<String, dynamic>.from(data);
    } catch (_) {
      return null;
    }
  }

  static void put(int mid, String? offset, Map<String, dynamic> data) {
    final key = _keyOf(mid, offset);
    try {
      _box.put(key, jsonEncode({'t': _nowSeconds, 'd': data}));
    } catch (_) {
      // 存不下就算了，缓存不该影响正常流程
      return;
    }
    _prune();
  }

  /// 手动刷新（下拉刷新 / 点重试）时先清掉首屏缓存，保证这次真的走网络
  static void remove(int mid, String? offset) {
    final key = _keyOf(mid, offset);
    if (_box.containsKey(key)) _box.delete(key);
  }

  static void clear() {
    if (_box.isNotEmpty) _box.clear();
  }

  // ------------------------------------------------------------ 内部实现

  static int get _nowSeconds => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  /// 超出条数或体积上限时，按"最久未使用"淘汰
  static void _prune() {
    if (_box.length <= maxEntries && _totalChars() <= maxTotalChars) return;
    final entries =
        _box.toMap().entries.map((e) {
          var time = 0;
          try {
            final decoded = jsonDecode(e.value);
            if (decoded is Map && decoded['t'] is int) {
              time = decoded['t'] as int;
            }
          } catch (_) {}
          return (key: e.key, time: time, chars: e.value.length);
        }).toList()..sort((a, b) => a.time.compareTo(b.time));

    var count = entries.length;
    var chars = entries.fold<int>(0, (sum, e) => sum + e.chars);
    final remove = <dynamic>[];
    for (final entry in entries) {
      if (count <= maxEntries && chars <= maxTotalChars) break;
      remove.add(entry.key);
      count--;
      chars -= entry.chars;
    }
    if (remove.isNotEmpty) _box.deleteAll(remove);
  }

  static int _totalChars() =>
      _box.values.fold<int>(0, (sum, e) => sum + e.length);
}
