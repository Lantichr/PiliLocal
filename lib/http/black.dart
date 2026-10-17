import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/member.dart';
import 'package:PiliPlus/models_new/blacklist/data.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/local_black.dart';

abstract final class BlackHttp {
  static Future<LoadingState<BlackListData>> blackList({
    required int pn,
    int ps = 50,
  }) async {
    if (LocalBlack.enabled) {
      // 本地模式一次性返回全部，避免管理页 dispose 回写时丢掉未加载的部分。
      // 先补齐昵称/头像再返回，否则首屏会没有头像（要再进一次才有）。
      await _backfillInfo();
      return Success(LocalBlack.list(pn: pn, ps: ps));
    }
    final res = await Request().get(
      Api.blackList,
      queryParameters: {
        'pn': pn,
        'ps': ps,
        're_version': 0,
        'jsonp': 'jsonp',
        'csrf': Accounts.main.csrf,
      },
    );
    if (res.data['code'] == 0) {
      return Success(BlackListData.fromJson(res.data['data']));
    } else {
      return Error(res.data['message']);
    }
  }

  /// 本地拉黑的条目可能只有 mid（例如从举报弹窗、私信页拉黑），
  /// 也可能只有昵称没有头像（视频卡片的 owner 拿不到 face），
  /// 打开管理页时用公开名片接口补齐
  static Future<void> _backfillInfo() async {
    final mids = LocalBlack.missingInfo();
    if (mids.isEmpty) return;
    await Future.wait(mids.map(_fillInfo));
  }

  static Future<void> _fillInfo(int mid) async {
    try {
      final res = await MemberHttp.memberCardInfo(mid: mid);
      final card = res.dataOrNull?.card;
      if (card?.name != null) {
        LocalBlack.updateInfo(mid, uname: card!.name, face: card.face);
      }
    } catch (_) {}
  }
}
