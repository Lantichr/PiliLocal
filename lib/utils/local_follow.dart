import 'dart:convert';

import 'package:PiliPlus/http/member.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:hive_ce/hive.dart';

/// 本地关注（未登录时使用）。
///
/// 只作用于本机：关注/取关写在这里，关注状态也从这里读，
/// 因此视频页下方、用户主页的「关注」按钮在未登录时也能正常显示与切换。
/// 昵称/头像在关注时顺手存下来，供以后做「我的关注」列表页用；
/// `attribute` 沿用 B 站语义：0 未关注 / 2 已关注。
abstract final class LocalFollow {
  static const int attrNone = 0;
  static const int attrFollowing = 2;

  /// 未登录时启用
  static bool get enabled => !Accounts.main.isLogin;

  /// 关注列表变更通知：动态页头像条、我的页关注数靠它即时刷新
  /// （只关注/取关时自增，回填昵称头像不会触发，避免连着刷新很多次）
  static final ValueNotifier<int> revision = ValueNotifier(0);

  static Box<String> get _box => GStorage.localFollow;

  static bool isFollowed(int? mid) =>
      mid != null && mid > 0 && _box.containsKey('$mid');

  static int get count => _box.length;

  static Set<int> get mids =>
      _box.keys.map((e) => int.tryParse(e.toString())).whereType<int>().toSet();

  /// 按关注时间倒序（做列表页时用）
  static List<int> get orderedMids {
    final entries = _box.toMap().entries.map((e) {
      final data = _decode(e.value);
      return (
        mid: int.tryParse(e.key) ?? 0,
        time: (data?['time'] as int?) ?? 0,
      );
    }).toList()..sort((a, b) => b.time.compareTo(a.time));
    return entries.map((e) => e.mid).where((e) => e > 0).toList();
  }

  static void follow(int mid, {String? name, String? face}) {
    if (mid <= 0) return;
    final old = _decode(_box.get('$mid'));
    _box.put(
      '$mid',
      jsonEncode({
        'mid': mid,
        'name': (name?.isNotEmpty ?? false) ? name : old?['name'],
        'face': (face?.isNotEmpty ?? false) ? face : old?['face'],
        // 重复关注不刷新关注时间
        'time': old?['time'] ?? _nowSeconds,
      }),
    );
    if (old == null) revision.value++;
  }

  static void unfollow(int mid) {
    if (mid <= 0) return;
    if (_box.containsKey('$mid')) {
      _box.delete('$mid');
      revision.value++;
    }
  }

  /// 关注时存下来的昵称/头像
  static ({String? name, String? face})? infoOf(int mid) {
    final data = _decode(_box.get('$mid'));
    if (data == null) return null;
    return (name: data['name'] as String?, face: data['face'] as String?);
  }

  /// 「动态」页头像条的数据，形状与 `FollowUpModel.fromUpList` 的入参一致
  static Map<String, dynamic> upListJson() => {
    'items': orderedMids
        .map(
          (mid) => {
            'mid': mid,
            'uname': infoOf(mid)?.name ?? '用户$mid',
            'face': infoOf(mid)?.face,
          },
        )
        .toList(),
    'has_more': false,
  };

  /// 还缺昵称或头像的 mid，用于回填
  static List<int> missingInfo({int limit = 20}) {
    final result = <int>[];
    for (final entry in _box.toMap().entries) {
      if (result.length >= limit) break;
      final data = _decode(entry.value);
      final name = data?['name'] as String?;
      final face = data?['face'] as String?;
      if (name == null ||
          name.isEmpty ||
          face == null ||
          face.isEmpty) {
        final mid = int.tryParse(entry.key);
        if (mid != null) result.add(mid);
      }
    }
    return result;
  }

  /// 只补传进来的字段
  static void updateInfo(int mid, {String? name, String? face}) {
    if (mid <= 0 || !_box.containsKey('$mid')) return;
    if ((name == null || name.isEmpty) && (face == null || face.isEmpty)) {
      return;
    }
    final data = _decode(_box.get('$mid')) ?? <String, dynamic>{'mid': mid};
    if (name != null && name.isNotEmpty) data['name'] = name;
    if (face != null && face.isNotEmpty) data['face'] = face;
    data['mid'] = mid;
    _box.put('$mid', jsonEncode(data));
  }

  /// 关注时可能拿不到昵称/头像（例如从联合投稿卡片关注），
  /// 用公开名片接口补齐后再展示（关注列表、动态页头像条都用得到）
  static Future<void> backfillInfo({int limit = 20}) async {
    final mids = missingInfo(limit: limit);
    if (mids.isEmpty) return;
    await Future.wait(
      mids.map((mid) async {
        try {
          final res = await MemberHttp.memberCardInfo(mid: mid);
          final card = res.dataOrNull?.card;
          if (card?.name != null) {
            updateInfo(mid, name: card!.name, face: card.face);
          }
        } catch (_) {}
      }),
    );
  }

  // ------------------------------------------------------------ 内部实现

  static int get _nowSeconds => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  static Map<String, dynamic>? _decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }
}
