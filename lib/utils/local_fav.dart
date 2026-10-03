import 'dart:convert';

import 'package:PiliPlus/models/model_owner.dart';
import 'package:PiliPlus/models/common/fav_order_type.dart';
import 'package:PiliPlus/models_new/fav/fav_detail/cnt_info.dart';
import 'package:PiliPlus/models_new/fav/fav_detail/data.dart';
import 'package:PiliPlus/models_new/fav/fav_detail/media.dart';
import 'package:PiliPlus/models_new/fav/fav_detail/ugc.dart';
import 'package:PiliPlus/models_new/fav/fav_folder/data.dart';
import 'package:PiliPlus/models_new/fav/fav_folder/list.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:hive_ce/hive.dart';

/// 本地收藏夹（未登录时使用）。
///
/// 只实现「视频」收藏（服务端 type = 2）：收藏夹的增删改排序、收藏项的增删排序、
/// 收藏状态与「该视频在哪些夹子里」。番剧/课程/专栏/话题等类型仍需要登录。
///
/// 数据以 JSON 字符串存在 box `localFav`：`f:<id>` 为收藏夹，`i:<folderId>:<rid>:<type>`
/// 为收藏项。收藏夹 [FavFolderInfo.mid] 固定为 0，于是 `fav_detail` 页面会认为
/// 当前用户是夹主（可以移除/排序）。
abstract final class LocalFav {
  static const int videoType = 2;

  /// 默认收藏夹 id（懒创建）
  static const int defaultFolderId = 1;

  static const String _folderPrefix = 'f:';
  static const String _itemPrefix = 'i:';

  static Box<String> get _box => GStorage.localFav;

  /// 未登录时启用本地收藏
  static bool get enabled => !Accounts.main.isLogin;

  // ------------------------------------------------------------ 收藏夹

  /// 全部收藏夹（按 sort 排序，保证至少有一个默认夹）
  static List<FavFolderInfo> folders() {
    final result = _readFolders();
    if (result.isEmpty) {
      _createDefaultFolder();
      return _readFolders();
    }
    result.sort((a, b) {
      final bySort = (_sortOf(a.id)).compareTo(_sortOf(b.id));
      return bySort != 0 ? bySort : a.id.compareTo(b.id);
    });
    return result;
  }

  static FavFolderData folderList({required int pn, required int ps}) {
    final list = folders();
    final start = (pn - 1) * ps;
    return FavFolderData(
      count: list.length,
      list: start >= list.length ? const [] : list.skip(start).take(ps).toList(),
      hasMore: start + ps < list.length,
    );
  }

  static FavFolderInfo? folder(int mediaId) {
    final raw = _box.get('$_folderPrefix$mediaId');
    if (raw == null) return null;
    final data = _decode(raw);
    if (data == null) return null;
    return _toFolderInfo(data, _countOf(mediaId));
  }

  /// 收藏夹列表，并标注该稿件是否在各自夹子里（收藏状态）
  static FavFolderData foldersWithFavState({
    required int rid,
    required int type,
  }) {
    final ids = folderIdsOf(rid, type);
    final list = folders()
        .map(
          (e) => FavFolderInfo(
            id: e.id,
            fid: e.fid,
            mid: e.mid,
            attr: e.attr,
            title: e.title,
            cover: e.cover,
            upper: e.upper,
            intro: e.intro,
            favState: ids.contains(e.id) ? 1 : 0,
            mediaCount: e.mediaCount,
          ),
        )
        .toList();
    return FavFolderData(count: list.length, list: list, hasMore: false);
  }

  static FavFolderInfo addFolder({
    required String title,
    required int privacy,
    String cover = '',
    String intro = '',
  }) {
    final id = _nextFolderId();
    final data = <String, dynamic>{
      'id': id,
      'title': title.isEmpty ? '新建收藏夹' : title,
      'cover': cover,
      'intro': intro,
      'attr': privacy,
      'sort': id,
      'ctime': _nowSeconds,
    };
    _box.put('$_folderPrefix$id', jsonEncode(data));
    return _toFolderInfo(data, 0);
  }

  static FavFolderInfo? editFolder({
    required int mediaId,
    required String title,
    required int privacy,
    String cover = '',
    String intro = '',
  }) {
    final key = '$_folderPrefix$mediaId';
    final data = _decode(_box.get(key));
    if (data == null) return null;
    data['title'] = title.isEmpty ? data['title'] : title;
    data['attr'] = privacy;
    data['intro'] = intro;
    if (cover.isNotEmpty) data['cover'] = cover;
    _box.put(key, jsonEncode(data));
    return _toFolderInfo(data, _countOf(mediaId));
  }

  /// [mediaIds] 逗号分隔的收藏夹 id
  static void deleteFolders(String mediaIds) {
    for (final id in _parseIds(mediaIds)) {
      _box.delete('$_folderPrefix$id');
      // 连同夹内条目一起删除
      final itemKeys = _box.keys
          .where((e) => e.startsWith('$_itemPrefix$id:'))
          .toList();
      if (itemKeys.isNotEmpty) _box.deleteAll(itemKeys);
    }
    // 不允许一个夹子都不剩
    folders();
  }

  /// [sort] 逗号分隔的收藏夹 id，顺序即新顺序
  static void sortFolders(String sort) {
    var index = 0;
    for (final id in _parseIds(sort)) {
      final key = '$_folderPrefix$id';
      final data = _decode(_box.get(key));
      if (data == null) continue;
      data['sort'] = index++;
      _box.put(key, jsonEncode(data));
    }
  }

  // ------------------------------------------------------------ 收藏项

  static FavDetailData folderDetail({
    required int mediaId,
    required int pn,
    required int ps,
    FavOrderType order = FavOrderType.mtime,
    int type = 0,
    String keyword = '',
  }) {
    final info = folder(mediaId);
    var items = _readItems(mediaId);
    if (type != 0) {
      items = items.where((e) => e.type == type).toList();
    }
    final key = keyword.trim().toLowerCase();
    if (key.isNotEmpty) {
      items = items
          .where(
            (e) =>
                e.title.toLowerCase().contains(key) ||
                e.upperName.toLowerCase().contains(key),
          )
          .toList();
    }
    switch (order) {
      case FavOrderType.view:
        items.sort((a, b) => b.play.compareTo(a.play));
      case FavOrderType.pubtime:
        items.sort((a, b) => b.pubdate.compareTo(a.pubdate));
      case FavOrderType.mtime:
        items.sort((a, b) {
          final bySort = a.sort.compareTo(b.sort);
          return bySort != 0 ? bySort : b.favTime.compareTo(a.favTime);
        });
    }
    final start = (pn - 1) * ps;
    return FavDetailData(
      info: info == null
          ? null
          : FavFolderInfo(
              id: info.id,
              fid: info.fid,
              mid: info.mid,
              attr: info.attr,
              title: info.title,
              cover: info.cover,
              upper: info.upper,
              intro: info.intro,
              favState: info.favState,
              // 用过滤后的数量，分页判尾才正确
              mediaCount: items.length,
            ),
      medias: start >= items.length
          ? const []
          : items.skip(start).take(ps).map((e) => e.toItem()).toList(),
      hasMore: start + ps < items.length,
    );
  }

  /// 加入收藏夹
  static void addItem({
    required int rid,
    required int type,
    required List<int> folderIds,
    String title = '',
    String cover = '',
    String intro = '',
    int? duration,
    int? pubdate,
    int? upperMid,
    String? upperName,
    String? upperFace,
    String? bvid,
    int? cid,
    int? play,
    int? danmaku,
    int? favTime,
  }) {
    if (rid <= 0 || folderIds.isEmpty) return;
    final now = _nowSeconds;
    for (final folderId in folderIds) {
      // 默认收藏夹尚未创建时先补上，避免收藏被静默丢弃
      if (folder(folderId) == null) {
        if (folderId != defaultFolderId) continue;
        _createDefaultFolder();
      }
      final key = '$_itemPrefix$folderId:$rid:$type';
      // 已存在时只更新元数据，保留收藏时间与排序
      final old = _decode(_box.get(key));
      _box.put(
        key,
        jsonEncode({
          'rid': rid,
          'type': type,
          'title': title.isEmpty ? (old?['title'] ?? '') : title,
          'cover': cover.isEmpty ? (old?['cover'] ?? '') : cover,
          'intro': intro.isEmpty ? (old?['intro'] ?? '') : intro,
          'duration': duration ?? old?['duration'],
          'pubdate': pubdate ?? old?['pubdate'],
          'upperMid': upperMid ?? old?['upperMid'],
          'upperName': upperName ?? old?['upperName'],
          'upperFace': upperFace ?? old?['upperFace'],
          'bvid': bvid ?? old?['bvid'],
          'cid': cid ?? old?['cid'],
          'play': play ?? old?['play'],
          'danmaku': danmaku ?? old?['danmaku'],
          'favTime': old?['favTime'] ?? favTime ?? now,
          'sort': old?['sort'] ?? favTime ?? now,
        }),
      );
    }
  }

  /// 从指定收藏夹移除
  static void removeItems({
    required List<(int, int)> items,
    required List<int> folderIds,
  }) {
    for (final folderId in folderIds) {
      for (final (rid, type) in items) {
        _box.delete('$_itemPrefix$folderId:$rid:$type');
      }
    }
    folders();
  }

  /// 从所有收藏夹移除
  static void removeFromAll({required int rid, required int type}) {
    final keys = _box.keys
        .where((e) => e.endsWith(':$rid:$type') && e.startsWith(_itemPrefix))
        .toList();
    if (keys.isNotEmpty) _box.deleteAll(keys);
  }

  /// 是否收藏在任意夹子里
  static bool containsVideo(int rid, int type) =>
      folderIdsOf(rid, type).isNotEmpty;

  /// 该稿件所在的收藏夹 id
  static Set<int> folderIdsOf(int rid, int type) {
    final suffix = ':$rid:$type';
    final result = <int>{};
    for (final key in _box.keys) {
      if (!key.startsWith(_itemPrefix) || !key.endsWith(suffix)) continue;
      final parts = key.substring(_itemPrefix.length).split(':');
      if (parts.isEmpty) continue;
      final id = int.tryParse(parts.first);
      if (id != null) result.add(id);
    }
    return result;
  }

  /// 收藏夹内排序，[order] 为 `rid:type` 顺序即新顺序
  static void sortItems({required int mediaId, required List<String> order}) {
    final base = _nowSeconds;
    for (var i = 0; i < order.length; i++) {
      final key = '$_itemPrefix$mediaId:${order[i]}';
      final data = _decode(_box.get(key));
      if (data == null) continue;
      data['sort'] = base + i;
      _box.put(key, jsonEncode(data));
    }
  }

  // ------------------------------------------------------------ 内部实现

  static int get _nowSeconds => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  static Map<String, dynamic>? _decode(String? raw) {
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  static List<int> _parseIds(String raw) => raw
      .split(',')
      .map((e) => int.tryParse(e.trim()))
      .whereType<int>()
      .toList();

  static int _sortOf(int id) {
    final data = _decode(_box.get('$_folderPrefix$id'));
    return (data?['sort'] as int?) ?? id;
  }

  static int _nextFolderId() {
    var max = defaultFolderId;
    for (final key in _box.keys) {
      if (!key.startsWith(_folderPrefix)) continue;
      final id = int.tryParse(key.substring(_folderPrefix.length));
      if (id != null && id > max) max = id;
    }
    return max + 1;
  }

  static void _createDefaultFolder() {
    _box.put(
      '$_folderPrefix$defaultFolderId',
      jsonEncode({
        'id': defaultFolderId,
        'title': '默认收藏夹',
        'cover': '',
        'intro': '',
        'attr': 0,
        'sort': defaultFolderId,
        'ctime': _nowSeconds,
      }),
    );
  }

  static List<FavFolderInfo> _readFolders() {
    final result = <FavFolderInfo>[];
    for (final entry in _box.toMap().entries) {
      if (!entry.key.startsWith(_folderPrefix)) continue;
      final data = _decode(entry.value);
      if (data == null) continue;
      final id = (data['id'] as int?) ?? 0;
      result.add(_toFolderInfo(data, _countOf(id)));
    }
    return result;
  }

  static FavFolderInfo _toFolderInfo(Map<String, dynamic> data, int mediaCount) {
    return FavFolderInfo(
      id: (data['id'] as int?) ?? 0,
      fid: data['fid'] as int?,
      // 0 == 未登录用户的 mid，使收藏夹详情页认为自己是夹主
      mid: 0,
      attr: (data['attr'] as int?) ?? 0,
      title: (data['title'] as String?) ?? '',
      cover: (data['cover'] as String?) ?? '',
      intro: data['intro'] as String?,
      favState: 0,
      mediaCount: mediaCount,
    );
  }

  static int _countOf(int mediaId) {
    final prefix = '$_itemPrefix$mediaId:';
    return _box.keys.where((e) => e.startsWith(prefix)).length;
  }

  static List<_FavItem> _readItems(int mediaId) {
    final prefix = '$_itemPrefix$mediaId:';
    final result = <_FavItem>[];
    for (final entry in _box.toMap().entries) {
      if (!entry.key.startsWith(prefix)) continue;
      final data = _decode(entry.value);
      if (data == null) continue;
      result.add(_FavItem(data));
    }
    return result;
  }
}

class _FavItem {
  _FavItem(this.data);

  final Map<String, dynamic> data;

  int get rid => (data['rid'] as int?) ?? 0;
  int get type => (data['type'] as int?) ?? LocalFav.videoType;
  String get title => (data['title'] as String?) ?? '';
  String get upperName => (data['upperName'] as String?) ?? '';
  int get play => (data['play'] as int?) ?? 0;
  int get pubdate => (data['pubdate'] as int?) ?? 0;
  int get favTime => (data['favTime'] as int?) ?? 0;
  int get sort => (data['sort'] as int?) ?? favTime;

  FavDetailItemModel toItem() {
    final cid = data['cid'] as int?;
    final upperName = data['upperName'] as String?;
    final upperMid = data['upperMid'] as int?;
    return FavDetailItemModel(
      id: rid,
      type: type,
      title: data['title'] as String?,
      cover: data['cover'] as String?,
      intro: data['intro'] as String?,
      duration: data['duration'] as int?,
      upper: (upperName == null && upperMid == null)
          ? null
          : Owner(
              mid: upperMid,
              name: upperName,
              face: data['upperFace'] as String?,
            ),
      attr: 0,
      cntInfo: CntInfo(
        play: data['play'] as int?,
        danmaku: data['danmaku'] as int?,
      ),
      favTime: favTime,
      bvid: data['bvid'] as String?,
      ugc: cid == null ? null : Ugc(firstCid: cid),
    );
  }
}
