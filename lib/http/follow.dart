import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/error_msg.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models_new/follow/data.dart';
import 'package:PiliPlus/models_new/follow/list.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/local_follow.dart';
import 'package:dio/dio.dart' show Options, Headers;

abstract final class FollowHttp {
  static Future<LoadingState<FollowData>> followings({
    int? vmid,
    int? pn,
    int ps = 20,
    String orderType = '', // ''=>最近关注，'attention'=>最常访问
  }) async {
    if (LocalFollow.enabled) {
      // 未登录时「我的关注」列表来自本地，顺序按关注时间倒序
      await LocalFollow.backfillInfo();
      final mids = LocalFollow.orderedMids;
      final page = pn ?? 1;
      final start = (page - 1) * ps;
      return Success(
        FollowData(
          total: mids.length,
          list: start >= mids.length
              ? const []
              : mids
                    .skip(start)
                    .take(ps)
                    .map(_toItem)
                    .toList(),
        ),
      );
    }
    final res = await Request().get(
      Api.followings,
      queryParameters: {
        'vmid': vmid,
        'pn': pn,
        'ps': ps,
        'order': 'desc',
        'order_type': orderType,
      },
    );
    if (res.data['code'] == 0) {
      return Success(FollowData.fromJson(res.data['data']));
    } else {
      return Error(errorMsg[res.data['code']] ?? res.data['message']);
    }
  }

  /// 列表项用了 uname!/face!，这里保证非空
  static FollowItemModel _toItem(int mid) {
    final info = LocalFollow.infoOf(mid);
    return FollowItemModel(
      mid: mid,
      uname: info?.name ?? '用户$mid',
      face: info?.face ?? '',
      attribute: LocalFollow.attrFollowing,
    );
  }

  static Future<LoadingState<void>> sortFollowTag({
    required String tagids,
  }) async {
    final res = await Request().post(
      Api.sortFollowTag,
      queryParameters: {
        'x-bili-device-req-json':
            '{"platform":"web","device":"pc","spmid":"333.1387"}',
      },
      data: {
        'tagids': tagids,
        'csrf': Accounts.main.csrf,
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    if (res.data['code'] == 0) {
      return const Success(null);
    } else {
      return Error(res.data['message']);
    }
  }
}
