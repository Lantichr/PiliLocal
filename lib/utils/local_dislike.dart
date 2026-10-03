import 'dart:convert';

import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:hive_ce/hive.dart';

/// 本地「不感兴趣」（未登录时使用）。
///
/// 只作用于本机：标记过的稿件会从推荐 / 热门 / 相关视频 / 排行榜里被过滤掉。
/// 服务端的 `/x/feed/dislike` 需要 APP `access_key`（未登录拿不到），
/// 因此本地模式改用「本地隐藏」来达到同样的可见效果——区别是 B 站的算法
/// 不会因此改变，其它客户端/网页端也仍然看得到。
abstract final class LocalDislike {
  /// 未登录时启用
  static bool get enabled => !Accounts.main.isLogin;

  static Box<dynamic> get _box => GStorage.localCache;

  /// 解析结果缓存：过滤时每个列表项都会查一次，避免重复 decode
  static Set<int>? _cache;

  static Set<int> get aids {
    final cached = _cache;
    if (cached != null) return cached;
    final result = <int>{};
    for (final item in _read()) {
      final aid = item['aid'];
      if (aid is int && aid > 0) result.add(aid);
    }
    return _cache = result;
  }

  static int get count => aids.length;

  static bool containsAid(int? aid) =>
      aid != null && aid > 0 && aids.contains(aid);

  static void add({required int aid, String? title}) {
    if (aid <= 0) return;
    _write(
      _read()
        ..removeWhere((e) => e['aid'] == aid)
        ..add({'aid': aid, 'title': ?title, 'time': _nowSeconds}),
    );
  }

  static void remove(int aid) {
    final list = _read();
    final length = list.length;
    list.removeWhere((e) => e['aid'] == aid);
    if (list.length != length) _write(list);
  }

  static void clear() {
    if (_read().isNotEmpty) _write(const []);
  }

  // ------------------------------------------------------------ 内部实现

  static int get _nowSeconds => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  static List<Map<String, dynamic>> _read() {
    final raw = _box.get(LocalCacheKey.dislikedItems);
    if (raw is! String || raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List)
          .whereType<Map>()
          .map(Map<String, dynamic>.from)
          .toList();
    } catch (_) {
      return [];
    }
  }

  static void _write(List<Map<String, dynamic>> list) {
    _box.put(LocalCacheKey.dislikedItems, jsonEncode(list));
    _cache = null;
  }
}
