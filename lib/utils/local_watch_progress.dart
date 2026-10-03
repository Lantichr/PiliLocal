import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:hive_ce/hive.dart';

/// 本地播放进度与「最后观看的分P」。
///
/// 与账号无关：不依赖登录态，也不依赖服务端的 `last_play_time` / `last_play_cid`，
/// 因此未登录（或暂停观看记录）时依然能够续播。
///
/// 进度存放在 [GStorage.watchProgress]（key 为 cid，value 为毫秒），
/// 在线播放与离线缓存文件共用同一份数据。
abstract final class LocalWatchProgress {
  static const int _finishedGap = 400;

  static Box<int> get _box => GStorage.watchProgress;

  static Box<dynamic> get _localCache => GStorage.localCache;

  /// 读取进度（毫秒）。返回 0 表示没有进度或已看完（应从头播放）。
  ///
  /// 传入 [total] 时会按离线文件源相同的规则判断「已看完」。
  static int get(int cid, {int? total}) {
    final progress = _box.get(cid.toString());
    if (progress == null || progress <= 0) {
      return 0;
    }
    if (total != null && total > 0 && progress >= total - _finishedGap) {
      return 0;
    }
    return progress;
  }

  /// 保存进度（毫秒）。
  static void put(int cid, int progress) {
    if (progress <= 0) return;
    _put(cid, progress);
  }

  /// 标记已看完，记为整段时长。
  static void markCompleted(int cid, int total) {
    if (total <= 0) return;
    _put(cid, total);
  }

  /// 记录「该稿件最后观看的分P」，用于无账号时替代服务端 `last_play_cid`。
  static void putLastCid(String bvid, int cid) {
    if (bvid.isEmpty || cid <= 0) return;
    final key = '${LocalCacheKey.lastCidPrefix}$bvid';
    if (_localCache.get(key) == cid) return;
    _localCache.put(key, cid);
  }

  /// 读取「该稿件最后观看的分P」，没有记录时返回 null。
  static int? getLastCid(String bvid) {
    if (bvid.isEmpty) return null;
    final cid = _localCache.get('${LocalCacheKey.lastCidPrefix}$bvid');
    return cid is int && cid > 0 ? cid : null;
  }

  static void _put(int cid, int value) {
    final key = cid.toString();
    if (_box.get(key) == value) return;
    _box.put(key, value);
  }
}
