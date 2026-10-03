import 'dart:convert';

import 'package:PiliPlus/models_new/blacklist/data.dart';
import 'package:PiliPlus/models_new/blacklist/list.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';

/// 本地黑名单（未登录时使用）。
///
/// 集合沿用 App 已有的 [Pref.blackMids]（存放在 localCache，推荐流本来就按它过滤），
/// 这里额外保存 `mid -> 昵称/头像/拉黑时间`，供黑名单管理页展示；
/// 缺信息的条目由调用方用公开接口（`/x/web-interface/card`）补齐。
abstract final class LocalBlack {
  /// 未登录时启用本地黑名单
  static bool get enabled => !Accounts.main.isLogin;

  /// 已拉黑的 mid 集合（与推荐流过滤共用同一份数据）
  static Set<int> get mids => Pref.blackMids;

  static void block(int mid, {String? uname, String? face}) {
    if (mid <= 0) return;
    Pref.setBlackMid(mid);
    _merge(mid, uname: uname, face: face, mtime: _nowSeconds);
  }

  static void unblock(int mid) {
    Pref.removeBlackMid(mid);
    final info = _read();
    if (info.remove('$mid') != null) {
      _write(info);
    }
  }

  /// 黑名单列表：本地一次性全部返回。
  ///
  /// 管理页在 dispose 时会用列表内容回写 [Pref.blackMids]，若这里分页返回，
  /// 未加载到的部分会被丢掉，所以本地模式不做分页。
  static BlackListData list({required int pn, int ps = 50}) {
    final info = _read();
    final items =
        mids.map((mid) {
          final data = info['$mid'];
          return BlackListItem(
            mid: mid,
            mtime: (data?['mtime'] as int?) ?? 0,
            // 管理页用了 uname!，不能为空
            uname: (data?['uname'] as String?) ?? '用户$mid',
            face: data?['face'] as String?,
          );
        }).toList()..sort(
          (a, b) => (b.mtime ?? 0).compareTo(a.mtime ?? 0),
        );
    return BlackListData(list: pn == 1 ? items : const [], total: items.length);
  }

  /// 还缺昵称或头像的 mid，用于回填（最多 [limit] 个）
  static List<int> missingInfo({int limit = 20}) {
    final info = _read();
    final result = <int>[];
    for (final mid in mids) {
      if (result.length >= limit) break;
      final data = info['$mid'];
      final uname = data?['uname'] as String?;
      final face = data?['face'] as String?;
      // 拉黑时可能只带了昵称（拿不到头像），所以两者缺一都要回填
      if (uname == null ||
          uname.isEmpty ||
          face == null ||
          face.isEmpty) {
        result.add(mid);
      }
    }
    return result;
  }

  /// 只补传进来的字段；昵称与头像都可以单独更新
  static void updateInfo(int mid, {String? uname, String? face}) {
    if (mid <= 0) return;
    if ((uname == null || uname.isEmpty) && (face == null || face.isEmpty)) {
      return;
    }
    _merge(mid, uname: uname, face: face);
  }

  // ------------------------------------------------------------ 内部实现

  static int get _nowSeconds => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  static Map<String, Map<String, dynamic>> _read() {
    final raw = GStorage.localCache.get(LocalCacheKey.blackMidsInfo);
    if (raw is! String || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return {
        for (final e in decoded.entries)
          if (e.value is Map)
            e.key: Map<String, dynamic>.from(e.value as Map),
      };
    } catch (_) {
      return {};
    }
  }

  static void _write(Map<String, Map<String, dynamic>> info) {
    GStorage.localCache.put(LocalCacheKey.blackMidsInfo, jsonEncode(info));
  }

  static void _merge(
    int mid, {
    String? uname,
    String? face,
    int? mtime,
  }) {
    final info = _read();
    final data = info['$mid'] ?? <String, dynamic>{};
    if (uname != null && uname.isNotEmpty) data['uname'] = uname;
    if (face != null && face.isNotEmpty) data['face'] = face;
    if (mtime != null) data['mtime'] = mtime;
    info['$mid'] = data;
    _write(info);
  }
}
