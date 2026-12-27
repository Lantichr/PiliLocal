import 'dart:convert';

import 'package:PiliPlus/models/model_owner.dart';
import 'package:PiliPlus/models_new/history/data.dart';
import 'package:PiliPlus/models_new/history/history.dart';
import 'package:PiliPlus/models_new/history/list.dart';
import 'package:PiliPlus/models_new/later/data.dart';
import 'package:PiliPlus/models_new/later/list.dart';
import 'package:PiliPlus/models_new/later/stat.dart';
import 'package:PiliPlus/models_new/video/video_detail/dimension.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:hive_ce/hive.dart';

/// 本地「观看记录」与「稍后再看」。
///
/// 只在未登录时启用（[enabled]）：登录后依旧使用服务端，避免两套数据互相覆盖。
/// 数据以 JSON 字符串存在 box `localWatchList` 里，key 分别为
/// `h:<business>_<kid>`（与服务端删除接口使用的标识一致）和 `l:<aid>`。
abstract final class LocalWatchList {
  /// 每页条数，与服务端保持一致
  static const int pageSize = 20;

  static const String _historyPrefix = 'h:';
  static const String _laterPrefix = 'l:';

  static Box<String> get _box => GStorage.localWatchList;

  /// 未登录时启用本地观看记录 / 稍后再看
  static bool get enabled => !Accounts.main.isLogin;

  /// 历史记录里的进度单位是秒；`-1` 表示已看完（与服务端一致）
  static int progressFromMilliseconds(int milliseconds, int? totalMilliseconds) {
    if (milliseconds <= 0) return 0;
    if (totalMilliseconds != null &&
        totalMilliseconds > 0 &&
        milliseconds >= totalMilliseconds - 400) {
      return -1;
    }
    return milliseconds ~/ 1000;
  }

  // ---------------------------------------------------------------- 观看记录

  /// 写入或更新一条观看记录（[title] 为空时不写入，避免产生无法展示的条目）
  static void putHistory({
    required String business,
    required int kid,
    required int oid,
    int? epid,
    String? bvid,
    int? cid,
    int? page,
    String? title,
    String? cover,
    int? videos,
    String? authorName,
    int? authorMid,
    int? duration,
    int? progress,
    int? viewAt,
  }) {
    if (kid <= 0 || oid <= 0 || title == null || title.isEmpty) return;
    _box.put(
      '$_historyPrefix${business}_$kid',
      jsonEncode({
        'business': business,
        'kid': kid,
        'oid': oid,
        'epid': ?epid,
        'bvid': ?bvid,
        'cid': ?cid,
        if (page != null && page > 0) 'page': page,
        'title': title,
        'cover': ?cover,
        'videos': videos ?? 1,
        'authorName': ?authorName,
        'authorMid': ?authorMid,
        'duration': ?duration,
        'progress': progress ?? 0,
        'viewAt': viewAt ?? _nowSeconds,
      }),
    );
  }

  /// 观看记录列表，沿用服务端的 `oid + view_at` 游标分页
  static HistoryData listHistory({
    required String type,
    int? max,
    int? viewAt,
  }) {
    var records = _readHistory();
    if (type != 'all' && type.isNotEmpty) {
      records = records.where((e) => e.business == type);
    }
    if (max != null && max != 0) {
      final cursorViewAt = viewAt ?? 0;
      records = records.where(
        (e) =>
            e.viewAt < cursorViewAt ||
            (e.viewAt == cursorViewAt && e.oid < max),
      );
    }
    final list = records.toList()
      ..sort((a, b) {
        final byTime = b.viewAt.compareTo(a.viewAt);
        return byTime != 0 ? byTime : b.oid.compareTo(a.oid);
      });
    return HistoryData(list: list.take(pageSize).map((e) => e.toItem()).toList());
  }

  /// 搜索观看记录（标题或 UP 名包含关键词）
  static HistoryData searchHistory({
    required int pn,
    required String keyword,
  }) {
    final key = keyword.trim().toLowerCase();
    final list = _readHistory().where((e) {
      if (key.isEmpty) return true;
      return e.title.toLowerCase().contains(key) ||
          e.authorName.toLowerCase().contains(key);
    }).toList()..sort((a, b) => b.viewAt.compareTo(a.viewAt));
    final start = (pn - 1) * pageSize;
    return HistoryData(
      list: start >= list.length
          ? const []
          : list.skip(start).take(pageSize).map((e) => e.toItem()).toList(),
    );
  }

  /// 删除观看记录，[kid] 为 `business_kid` 逗号分隔的列表（与服务端接口一致）
  static void delHistory(String kid) {
    for (final key in kid.split(',')) {
      final trimmed = key.trim();
      if (trimmed.isEmpty) continue;
      _box.delete('$_historyPrefix$trimmed');
    }
  }

  /// 清空观看记录
  static void clearHistory() => _deleteByPrefix(_historyPrefix);

  // ------------------------------------------------------------ 稍后再看

  /// 写入或更新一条稍后再看
  static void putLater({
    required int aid,
    required String title,
    String? bvid,
    int? cid,
    String? pic,
    int? pubdate,
    int? duration,
    int? ownerMid,
    String? ownerName,
    String? ownerFace,
    int? width,
    int? height,
    int? progress,
    int? view,
    int? danmaku,
    int? addedAt,
  }) {
    if (aid <= 0 || title.isEmpty) return;
    _box.put(
      '$_laterPrefix$aid',
      jsonEncode({
        'aid': aid,
        'bvid': ?bvid,
        'cid': ?cid,
        'pic': ?pic,
        'title': title,
        'pubdate': ?pubdate,
        'duration': ?duration,
        'ownerMid': ?ownerMid,
        'ownerName': ?ownerName,
        'ownerFace': ?ownerFace,
        'width': ?width,
        'height': ?height,
        'progress': progress ?? 0,
        'view': ?view,
        'danmaku': ?danmaku,
        'addedAt': addedAt ?? _nowSeconds,
      }),
    );
  }

  /// 补齐播放量/弹幕数（打开列表时对老数据做一次回填）
  static void updateLaterStat(
    int aid, {
    int? view,
    int? danmaku,
  }) {
    final key = '$_laterPrefix$aid';
    final raw = _box.get(key);
    if (raw == null) return;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      if (data['view'] == view && data['danmaku'] == danmaku) return;
      if (view != null) data['view'] = view;
      if (danmaku != null) data['danmaku'] = danmaku;
      _box.put(key, jsonEncode(data));
    } catch (_) {}
  }

  /// 还没有播放量数据的条目（最多 [limit] 条），用于回填
  static List<({int aid, String bvid})> laterMissingStat({int limit = 10}) {
    final result = <({int aid, String bvid})>[];
    for (final record in _readLater()) {
      if (result.length >= limit) break;
      if (record.data['view'] != null) continue;
      final bvid = record.data['bvid'] as String?;
      if (bvid == null || bvid.isEmpty || record.aid <= 0) continue;
      result.add((aid: record.aid, bvid: bvid));
    }
    return result;
  }

  /// 更新稍后再看里的播放进度（不在列表中时什么都不做）
  static void updateLaterProgress(int aid, int progress) {
    final key = '$_laterPrefix$aid';
    final raw = _box.get(key);
    if (raw == null) return;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      if (data['progress'] == progress) return;
      data['progress'] = progress;
      _box.put(key, jsonEncode(data));
    } catch (_) {}
  }

  /// 稍后再看列表。[viewed] 0=全部、2=未看完（与服务端参数一致）
  static LaterData listLater({
    required int page,
    int viewed = 0,
    String keyword = '',
    bool asc = false,
  }) {
    var records = _readLater();
    if (viewed == 2) {
      records = records.where((e) => e.progress != -1);
    }
    final key = keyword.trim().toLowerCase();
    if (key.isNotEmpty) {
      records = records.where((e) => e.title.toLowerCase().contains(key));
    }
    final list = records.toList()
      ..sort(
        (a, b) => asc
            ? a.addedAt.compareTo(b.addedAt)
            : b.addedAt.compareTo(a.addedAt),
      );
    final start = (page - 1) * pageSize;
    return LaterData(
      count: list.length,
      list: start >= list.length
          ? const []
          : list.skip(start).take(pageSize).map((e) => e.toItem()).toList(),
    );
  }

  /// 移除稍后再看，[aids] 为 aid（int）或逗号分隔的 aid 列表（与服务端接口一致）
  static void delLater(Object aids) {
    for (final aid in aids.toString().split(',')) {
      final trimmed = aid.trim();
      if (trimmed.isEmpty) continue;
      _box.delete('$_laterPrefix$trimmed');
    }
  }

  /// 清空稍后再看。`cleanType`：null/0=全部、1=已失效、2=已看完
  static void clearLater([int? cleanType]) {
    switch (cleanType) {
      case 1:
        // 本地无法判断视频是否已失效
        break;
      case 2:
        for (final record in _readLater()) {
          if (record.progress == -1) {
            _box.delete('$_laterPrefix${record.aid}');
          }
        }
      default:
        _deleteByPrefix(_laterPrefix);
    }
  }

  // ---------------------------------------------------------------- 内部实现

  static int get _nowSeconds => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  /// 展示用进度：优先取本地播放进度，取不到再回退到写入记录时的值。
  /// 这样即使进程被强杀、来不及回写，列表里的进度也依然正确。
  static int? _effectiveProgress({
    required int? cid,
    required int? durationSeconds,
    required int? stored,
  }) {
    if (cid == null) return stored;
    try {
      final milliseconds = GStorage.watchProgress.get(cid.toString());
      if (milliseconds == null || milliseconds <= 0) return stored;
      return progressFromMilliseconds(
        milliseconds,
        durationSeconds == null || durationSeconds <= 0
            ? null
            : durationSeconds * Duration.millisecondsPerSecond,
      );
    } catch (_) {
      return stored;
    }
  }

  static void _deleteByPrefix(String prefix) {
    final keys = _box.keys.where((e) => e.startsWith(prefix)).toList();
    if (keys.isNotEmpty) {
      _box.deleteAll(keys);
    }
  }

  static Iterable<_HistoryRecord> _readHistory() sync* {
    for (final entry in _box.toMap().entries) {
      if (!entry.key.startsWith(_historyPrefix)) continue;
      try {
        yield _HistoryRecord(
          jsonDecode(entry.value) as Map<String, dynamic>,
        );
      } catch (_) {}
    }
  }

  static Iterable<_LaterRecord> _readLater() sync* {
    for (final entry in _box.toMap().entries) {
      if (!entry.key.startsWith(_laterPrefix)) continue;
      try {
        yield _LaterRecord(jsonDecode(entry.value) as Map<String, dynamic>);
      } catch (_) {}
    }
  }
}

class _HistoryRecord {
  _HistoryRecord(this.data);

  final Map<String, dynamic> data;

  String get title => (data['title'] as String?) ?? '';
  String get authorName => (data['authorName'] as String?) ?? '';
  String get business => (data['business'] as String?) ?? 'archive';
  int get oid => (data['oid'] as int?) ?? 0;
  int get viewAt => (data['viewAt'] as int?) ?? 0;

  HistoryItemModel toItem() {
    final duration = data['duration'] as int?;
    return HistoryItemModel(
      title: data['title'] as String?,
      cover: data['cover'] as String?,
      videos: (data['videos'] as int?) ?? 1,
      authorName: data['authorName'] as String?,
      authorMid: data['authorMid'] as int?,
      viewAt: data['viewAt'] as int?,
      progress: LocalWatchList._effectiveProgress(
        cid: data['cid'] as int?,
        durationSeconds: duration,
        stored: data['progress'] as int?,
      ),
      duration: duration,
      kid: data['kid'] as int?,
      history: History(
        oid: data['oid'] as int?,
        epid: data['epid'] as int?,
        bvid: data['bvid'] as String?,
        page: data['page'] as int?,
        cid: data['cid'] as int?,
        business: data['business'] as String?,
      ),
    );
  }
}

class _LaterRecord {
  _LaterRecord(this.data);

  final Map<String, dynamic> data;

  String get title => (data['title'] as String?) ?? '';
  int get aid => (data['aid'] as int?) ?? 0;
  int get addedAt => (data['addedAt'] as int?) ?? 0;

  /// 展示/过滤用进度，同样优先取本地播放进度
  int? get progress => LocalWatchList._effectiveProgress(
    cid: data['cid'] as int?,
    durationSeconds: data['duration'] as int?,
    stored: data['progress'] as int?,
  );

  Owner? get owner {
    final mid = data['ownerMid'] as int?;
    final name = data['ownerName'] as String?;
    if (mid == null && name == null) return null;
    return Owner(mid: mid, name: name, face: data['ownerFace'] as String?);
  }

  Dimension? get dimension {
    final width = data['width'] as int?;
    final height = data['height'] as int?;
    // 上游 Dimension 现在要求 width/height 都非空，缺一个就当作没有尺寸
    if (width == null || height == null || width <= 0 || height <= 0) {
      return null;
    }
    return Dimension(width: width, height: height);
  }

  LaterItemModel toItem() => LaterItemModel(
    aid: data['aid'] as int?,
    bvid: data['bvid'] as String?,
    cid: data['cid'] as int?,
    pic: data['pic'] as String?,
    title: data['title'] as String?,
    pubdate: data['pubdate'] as int?,
    duration: (data['duration'] as int?) ?? 0,
    progress: progress,
    owner: owner,
    dimension: dimension,
    stat: stat,
  );

  Stat? get stat {
    final view = data['view'] as int?;
    final danmaku = data['danmaku'] as int?;
    if (view == null && danmaku == null) return null;
    return Stat(view: view, danmaku: danmaku);
  }
}
