import 'dart:convert';
import 'dart:typed_data';

import 'package:PiliPlus/build_config.dart';
import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/utils/device_utils.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/local_dislike.dart';
import 'package:PiliPlus/utils/local_follow.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:archive/archive.dart';

/// 本地模式数据的导出 / 导入：收藏夹、关注、观看记录、稍后再看、播放进度、
/// 黑名单信息、不感兴趣。
///
/// 与 `ConfigArchive`（导入/导出所有数据）**分开**：这个包只含本地模式数据，
/// **不含任何账号信息**（cookie / access_key / token），可以安全地在设备之间传递。
///
/// 归档是一个 zip：`meta.json` + 若干 JSON 数据文件。导入支持两种方式：
/// - 合并（默认）：保留本机现有数据，只补充缺少的条目；同一视频取较新的记录
/// - 覆盖：先清空本机现有的本地数据，再按压缩包恢复
///
/// 动态缓存（`dynCache`）是缓存，不参与导出。
abstract final class LocalDataArchive {
  static const String metaFileName = 'meta.json';
  static const String favFileName = 'local_fav.json';
  static const String followFileName = 'local_follow.json';
  static const String watchFileName = 'local_watch.json';
  static const String progressFileName = 'local_progress.json';
  static const String miscFileName = 'local_misc.json';

  static const String _type = 'local_data';

  /// 归档格式版本：主版本不同则不兼容，次版本只做提示
  static const int _majorVersion = 1;
  static const int _minorVersion = 0;

  /// 解压后总大小上限
  static const int _maxTotalBytes = 32 * 1024 * 1024;

  // ---------------------------------------------------------------- 导出

  static void export(OutputStream stream) {
    ZipEncoder()
      ..startEncode(stream)
      ..add(ArchiveFile.string(favFileName, jsonEncode(_exportFav())))
      ..add(ArchiveFile.string(followFileName, jsonEncode(_exportFollow())))
      ..add(ArchiveFile.string(watchFileName, jsonEncode(_exportWatch())))
      ..add(ArchiveFile.string(progressFileName, jsonEncode(_exportProgress())))
      ..add(ArchiveFile.string(miscFileName, jsonEncode(_exportMisc())))
      ..add(ArchiveFile.string(metaFileName, jsonEncode(_buildMeta())))
      ..endEncode();
  }

  static Map<String, dynamic> _buildMeta() => {
    'type': _type,
    'formatVersion': (_majorVersion << 16) | _minorVersion,
    'appName': Constants.appName,
    'versionCode': BuildConfig.versionCode,
    'versionName': BuildConfig.versionName,
    'commitHash': BuildConfig.commitHash,
    'buildTime': BuildConfig.buildTime,
    'platform': DeviceUtils.platformName,
    'exportTime': DateTime.now().toIso8601String(),
    'files': const [
      favFileName,
      followFileName,
      watchFileName,
      progressFileName,
      miscFileName,
    ],
  };

  static Map<String, dynamic> _exportFav() {
    final folders = <Map<String, dynamic>>[];
    final items = <Map<String, dynamic>>[];
    for (final entry in GStorage.localFav.toMap().entries) {
      final data = _decodeMap(entry.value);
      if (data.isEmpty) continue;
      if (entry.key.startsWith('f:')) {
        folders.add(data);
      } else if (entry.key.startsWith('i:')) {
        final parts = entry.key.substring(2).split(':');
        if (parts.length != 3) continue;
        final folderId = int.tryParse(parts[0]);
        if (folderId == null) continue;
        items.add({...data, 'folderId': folderId});
      }
    }
    return {'folders': folders, 'items': items};
  }

  static List<Map<String, dynamic>> _exportFollow() {
    final result = <Map<String, dynamic>>[];
    for (final entry in GStorage.localFollow.toMap().entries) {
      final data = _decodeMap(entry.value);
      final mid = _int(data['mid']) ?? int.tryParse(entry.key);
      if (mid == null || mid <= 0) continue;
      result.add({...data, 'mid': mid});
    }
    return result;
  }

  static Map<String, dynamic> _exportWatch() {
    final history = <Map<String, dynamic>>[];
    final later = <Map<String, dynamic>>[];
    for (final entry in GStorage.localWatchList.toMap().entries) {
      final data = _decodeMap(entry.value);
      if (data.isEmpty) continue;
      if (entry.key.startsWith('h:')) {
        history.add(data);
      } else if (entry.key.startsWith('l:')) {
        later.add(data);
      }
    }
    return {'history': history, 'later': later};
  }

  static Map<String, dynamic> _exportProgress() {
    final progress = <String, int>{};
    for (final entry in GStorage.watchProgress.toMap().entries) {
      final value = _int(entry.value);
      if (value == null || value <= 0) continue;
      progress[entry.key.toString()] = value;
    }
    final lastCid = <String, int>{};
    for (final entry in GStorage.localCache.toMap().entries) {
      if (!entry.key.startsWith(LocalCacheKey.lastCidPrefix)) continue;
      final value = _int(entry.value);
      if (value == null || value <= 0) continue;
      lastCid[entry.key.substring(LocalCacheKey.lastCidPrefix.length)] = value;
    }
    return {'progress': progress, 'lastCid': lastCid};
  }

  static Map<String, dynamic> _exportMisc() {
    final info = _decodeRaw(GStorage.localCache.get(LocalCacheKey.blackMidsInfo));
    final disliked = _decodeRaw(
      GStorage.localCache.get(LocalCacheKey.dislikedItems),
    );
    return {
      'blackMids': Pref.blackMids.toList(),
      'blackMidsInfo': info is Map ? info : <String, dynamic>{},
      'disliked': disliked is List ? disliked : <dynamic>[],
    };
  }

  // ---------------------------------------------------------------- 导入

  /// 导入归档。[replace] 为 true 时先清空本机本地数据再恢复；否则合并。
  ///
  /// 返回一句中文的变更摘要；归档不合法时抛异常。
  static Future<String> import(
    Uint8List bytes, {
    required bool replace,
  }) async {
    if (bytes.length > _maxTotalBytes) {
      throw UnsupportedError('数据包过大');
    }

    final archive = ZipDecoder().decodeBytes(bytes);

    final metaFile = archive.find(metaFileName);
    if (metaFile == null) {
      throw UnsupportedError('不是有效的数据包（缺少 $metaFileName）');
    }
    final meta = jsonDecode(utf8.decode(metaFile.content));
    if (meta is! Map || meta['type'] != _type) {
      throw UnsupportedError('不是本地数据的数据包');
    }
    final format = meta['formatVersion'];
    if (format is! int) {
      throw UnsupportedError('不是有效的数据包（缺少合法的 formatVersion）');
    }
    if ((format >> 16) > _majorVersion) {
      throw UnsupportedError('数据包格式过新（${format >> 16}.${format & 0xFFFF}），请升级应用后再导入');
    }

    final fav = _readJson(archive, favFileName, isMap: true);
    final follow = _readJson(archive, followFileName, isMap: false);
    final watch = _readJson(archive, watchFileName, isMap: true);
    final progress = _readJson(archive, progressFileName, isMap: true);
    final misc = _readJson(archive, miscFileName, isMap: true);

    final summary = _ImportSummary();
    await _applyFav(fav, replace: replace, summary: summary);
    await _applyFollow(follow, replace: replace, summary: summary);
    await _applyWatch(watch, replace: replace, summary: summary);
    await _applyProgress(progress, replace: replace, summary: summary);
    _applyMisc(misc, replace: replace, summary: summary);
    return summary.toString();
  }

  /// 读取一个数据文件：文件不存在时返回空；内容必须是预期的 JSON 类型
  static dynamic _readJson(
    Archive archive,
    String name, {
    required bool isMap,
  }) {
    final file = archive.find(name);
    if (file == null) return isMap ? <String, dynamic>{} : <dynamic>[];
    final total = file.size;
    if (total > _maxTotalBytes) throw UnsupportedError('数据包过大');
    final value = jsonDecode(utf8.decode(file.content));
    if (isMap) {
      if (value is! Map) throw UnsupportedError('$name 格式不正确');
      return Map<String, dynamic>.from(value);
    }
    if (value is! List) throw UnsupportedError('$name 格式不正确');
    return value;
  }

  // ---------------------------------------------------------------- 收藏夹

  static Future<void> _applyFav(
    Map<String, dynamic> data, {
    required bool replace,
    required _ImportSummary summary,
  }) async {
    final box = GStorage.localFav;
    // 注意：hive_ce 的 clear() 会先 await backend.clear() 再清内存，
    // 必须 await，否则后面写入的条目会被稍后的清空抹掉
    if (replace) await box.clear();

    final remoteFolders =
        (data['folders'] as List?)?.whereType<Map>() ?? const [];
    final remoteItems =
        (data['items'] as List?)?.whereType<Map>() ?? const [];

    // 当前的收藏夹（replace 时已经清空）
    final localFolders = <int, Map<String, dynamic>>{};
    for (final entry in box.toMap().entries) {
      if (!entry.key.startsWith('f:')) continue;
      final folder = _decodeMap(entry.value);
      final id = _int(folder['id']);
      if (id != null) localFolders[id] = folder;
    }
    var nextId = localFolders.keys.fold<int>(
      0,
      (max, id) => id > max ? id : max,
    );

    // 远程收藏夹 id → 本机收藏夹 id
    final idMap = <int, int>{};
    for (final raw in remoteFolders) {
      final folder = Map<String, dynamic>.from(raw);
      final id = _int(folder['id']);
      if (id == null || id <= 0) continue;
      final title = (folder['title'] as String?) ?? '';
      final existing = localFolders[id];
      if (existing != null && ((existing['title'] as String?) ?? '') == title) {
        // id 和标题都相同：同一个收藏夹，条目合并进去
        idMap[id] = id;
        continue;
      }
      // 新收藏夹；若 id 被本机另一个同名不同内容的夹子占用，换一个新 id
      final newId = existing == null ? id : ++nextId;
      if (newId > nextId) nextId = newId;
      idMap[id] = newId;
      folder['id'] = newId;
      if (existing != null) {
        folder['sort'] = newId;
      }
      box.put('f:$newId', jsonEncode(folder));
      summary.favFolders++;
    }

    for (final raw in remoteItems) {
      final item = Map<String, dynamic>.from(raw);
      final folderId = _int(item.remove('folderId'));
      if (folderId == null) continue;
      final mapped = idMap[folderId];
      if (mapped == null) continue;
      final rid = _int(item['rid']);
      final type = _int(item['type']);
      if (rid == null || rid <= 0 || type == null) continue;
      final key = 'i:$mapped:$rid:$type';
      final existingRaw = box.get(key);
      if (existingRaw == null) {
        box.put(key, jsonEncode(item));
        summary.favItems++;
      } else {
        // 已存在：保留本机字段，只补空值
        final existing = _decodeMap(existingRaw);
        var changed = false;
        for (final entry in item.entries) {
          final old = existing[entry.key];
          if (_isEmpty(old) && !_isEmpty(entry.value)) {
            existing[entry.key] = entry.value;
            changed = true;
          }
        }
        if (changed) box.put(key, jsonEncode(existing));
      }
    }
  }

  // ---------------------------------------------------------------- 关注

  static Future<void> _applyFollow(
    List<dynamic> data, {
    required bool replace,
    required _ImportSummary summary,
  }) async {
    final box = GStorage.localFollow;
    if (replace) await box.clear();
    var changed = false;

    for (final raw in data.whereType<Map>()) {
      final follow = Map<String, dynamic>.from(raw);
      final mid = _int(follow['mid']);
      if (mid == null || mid <= 0) continue;
      follow['mid'] = mid;
      final key = '$mid';
      final existing = _decodeMap(box.get(key));
      if (existing.isEmpty) {
        box.put(key, jsonEncode(follow));
        summary.follows++;
        changed = true;
      } else {
        var touched = false;
        if (_isEmpty(existing['name']) && !_isEmpty(follow['name'])) {
          existing['name'] = follow['name'];
          touched = true;
        }
        if (_isEmpty(existing['face']) && !_isEmpty(follow['face'])) {
          existing['face'] = follow['face'];
          touched = true;
        }
        // 关注时间取较早的（首次关注）
        final localTime = _int(existing['time']) ?? 0;
        final remoteTime = _int(follow['time']) ?? 0;
        if (remoteTime > 0 && (localTime == 0 || remoteTime < localTime)) {
          existing['time'] = remoteTime;
          touched = true;
        }
        if (touched) {
          box.put(key, jsonEncode(existing));
          changed = true;
        }
      }
    }
    if (changed) LocalFollow.revision.value++;
  }

  // ---------------------------------------------------------------- 观看记录 / 稍后再看

  static Future<void> _applyWatch(
    Map<String, dynamic> data, {
    required bool replace,
    required _ImportSummary summary,
  }) async {
    final box = GStorage.localWatchList;
    if (replace) await box.clear();

    final history = (data['history'] as List?)?.whereType<Map>() ?? const [];
    for (final raw in history) {
      final record = Map<String, dynamic>.from(raw);
      final business = (record['business'] as String?) ?? '';
      final kid = _int(record['kid']);
      if (kid == null || kid <= 0) continue;
      final key = 'h:${business}_$kid';
      final existingRaw = box.get(key);
      if (existingRaw == null) {
        box.put(key, jsonEncode(record));
        summary.history++;
      } else {
        // 同一记录：看哪边的 viewAt 更新
        final existing = _decodeMap(existingRaw);
        final localTime = _int(existing['viewAt']) ?? 0;
        final remoteTime = _int(record['viewAt']) ?? 0;
        if (remoteTime > localTime) {
          box.put(key, jsonEncode(record));
          summary.historyUpdated++;
        }
      }
    }

    final later = (data['later'] as List?)?.whereType<Map>() ?? const [];
    for (final raw in later) {
      final record = Map<String, dynamic>.from(raw);
      final aid = _int(record['aid']);
      if (aid == null || aid <= 0) continue;
      final key = 'l:$aid';
      final existingRaw = box.get(key);
      if (existingRaw == null) {
        box.put(key, jsonEncode(record));
        summary.later++;
      } else {
        final existing = _decodeMap(existingRaw);
        final merged = _mergeLater(existing, record);
        if (jsonEncode(merged) != jsonEncode(existing)) {
          box.put(key, jsonEncode(merged));
        }
      }
    }
  }

  /// 稍后再看：补全缺失字段；进度取较大值（已看完 -1 优先）；加入时间取较早的
  static Map<String, dynamic> _mergeLater(
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
  ) {
    final result = Map<String, dynamic>.from(local);
    for (final entry in remote.entries) {
      if (_isEmpty(result[entry.key]) && !_isEmpty(entry.value)) {
        result[entry.key] = entry.value;
      }
    }
    final localProgress = _int(local['progress']) ?? 0;
    final remoteProgress = _int(remote['progress']) ?? 0;
    if (localProgress == -1 || remoteProgress == -1) {
      result['progress'] = -1;
    } else if (remoteProgress > localProgress) {
      result['progress'] = remoteProgress;
    }
    final localTime = _int(local['addedAt']) ?? 0;
    final remoteTime = _int(remote['addedAt']) ?? 0;
    if (remoteTime > 0 && (localTime == 0 || remoteTime < localTime)) {
      result['addedAt'] = remoteTime;
    }
    return result;
  }

  // ---------------------------------------------------------------- 播放进度

  static Future<void> _applyProgress(
    Map<String, dynamic> data, {
    required bool replace,
    required _ImportSummary summary,
  }) async {
    final box = GStorage.watchProgress;
    final remoteProgress = (data['progress'] as Map?) ?? const {};
    if (replace) await box.clear();
    for (final entry in remoteProgress.entries) {
      final key = entry.key.toString();
      final value = _int(entry.value);
      if (value == null || value <= 0) continue;
      final local = box.get(key);
      if (local == null) {
        box.put(key, value);
        summary.progress++;
      } else if (value > local) {
        // 没有时间戳，取较大值（看到更后面 / 已看完的时长更大）
        box.put(key, value);
        summary.progressUpdated++;
      }
    }

    final cache = GStorage.localCache;
    if (replace) {
      final keys = cache.keys
          .where((e) => e.toString().startsWith(LocalCacheKey.lastCidPrefix))
          .toList();
      if (keys.isNotEmpty) await cache.deleteAll(keys);
    }
    final lastCid = (data['lastCid'] as Map?) ?? const {};
    for (final entry in lastCid.entries) {
      final bvid = entry.key.toString();
      final cid = _int(entry.value);
      if (bvid.isEmpty || cid == null || cid <= 0) continue;
      final key = '${LocalCacheKey.lastCidPrefix}$bvid';
      if (replace || cache.get(key) == null) {
        cache.put(key, cid);
      }
    }
  }

  // ---------------------------------------------------------------- 黑名单 / 不感兴趣

  static void _applyMisc(
    Map<String, dynamic> data, {
    required bool replace,
    required _ImportSummary summary,
  }) {
    final cache = GStorage.localCache;

    // ---- 黑名单 mid ----
    final remoteMids =
        (data['blackMids'] as List?)
            ?.map(_int)
            .whereType<int>()
            .where((e) => e > 0)
            .toSet() ??
        <int>{};
    final global = GlobalData();
    if (replace) {
      global.blackMids
        ..clear()
        ..addAll(remoteMids);
    } else {
      global.blackMids.addAll(remoteMids);
    }
    Pref.blackMids = global.blackMids;

    // ---- 黑名单昵称/头像 ----
    final localInfo = replace
        ? <String, dynamic>{}
        : _decodeMap(cache.get(LocalCacheKey.blackMidsInfo));
    final remoteInfo = (data['blackMidsInfo'] as Map?) ?? const {};
    for (final entry in remoteInfo.entries) {
      final mid = entry.key.toString();
      final remote = entry.value is Map
          ? Map<String, dynamic>.from(entry.value as Map)
          : <String, dynamic>{};
      final local = localInfo[mid];
      if (local is Map) {
        final merged = Map<String, dynamic>.from(local);
        for (final field in remote.entries) {
          if (_isEmpty(merged[field.key]) && !_isEmpty(field.value)) {
            merged[field.key] = field.value;
          }
        }
        localInfo[mid] = merged;
      } else {
        localInfo[mid] = remote;
      }
    }
    if (localInfo.isEmpty) {
      if (replace) cache.delete(LocalCacheKey.blackMidsInfo);
    } else {
      cache.put(LocalCacheKey.blackMidsInfo, jsonEncode(localInfo));
    }

    // ---- 不感兴趣 ----
    if (replace) LocalDislike.clear();
    final remoteDisliked =
        (data['disliked'] as List?)?.whereType<Map>() ?? const [];
    for (final raw in remoteDisliked) {
      final aid = _int(raw['aid']);
      if (aid == null || aid <= 0) continue;
      if (LocalDislike.containsAid(aid)) continue;
      LocalDislike.add(aid: aid, title: raw['title'] as String?);
      summary.disliked++;
    }
  }

  // ---------------------------------------------------------------- 工具

  static int? _int(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  static bool _isEmpty(Object? value) =>
      value == null || (value is String && value.isEmpty);

  static Map<String, dynamic> _decodeMap(Object? raw) {
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is! String || raw.isEmpty) return <String, dynamic>{};
    try {
      final data = jsonDecode(raw);
      if (data is Map) return Map<String, dynamic>.from(data);
    } catch (_) {}
    return <String, dynamic>{};
  }

  static Object? _decodeRaw(Object? raw) {
    if (raw is! String || raw.isEmpty) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }
}

class _ImportSummary {
  int favFolders = 0;
  int favItems = 0;
  int follows = 0;
  int history = 0;
  int historyUpdated = 0;
  int later = 0;
  int progress = 0;
  int progressUpdated = 0;
  int disliked = 0;

  @override
  String toString() {
    final parts = <String>[
      if (favFolders > 0) '收藏夹 +$favFolders',
      if (favItems > 0) '收藏 +$favItems',
      if (follows > 0) '关注 +$follows',
      if (history > 0) '观看记录 +$history',
      if (historyUpdated > 0) '观看记录更新 $historyUpdated',
      if (later > 0) '稍后再看 +$later',
      if (progress > 0) '进度 +$progress',
      if (progressUpdated > 0) '进度更新 $progressUpdated',
      if (disliked > 0) '不感兴趣 +$disliked',
    ];
    return parts.isEmpty ? '没有新增内容' : parts.join('，');
  }
}
