import 'package:PiliPlus/http/dynamics.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/member.dart';
import 'package:PiliPlus/http/msg.dart';
import 'package:PiliPlus/models/common/dynamic/dynamics_type.dart';
import 'package:PiliPlus/models/dynamics/result.dart';
import 'package:PiliPlus/pages/common/common_controller.dart';
import 'package:PiliPlus/pages/common/common_list_controller.dart';
import 'package:PiliPlus/pages/dynamics/controller.dart';
import 'package:PiliPlus/pages/main/controller.dart';
import 'package:PiliPlus/services/account_service.dart';
import 'package:PiliPlus/utils/extension/scroll_controller_ext.dart';
import 'package:PiliPlus/utils/local_dyn_cache.dart';
import 'package:PiliPlus/utils/local_follow.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

class DynamicsTabController
    extends CommonListController<DynamicsDataModel, DynamicItemModel>
    with AccountMixin, RefreshImplMixin {
  DynamicsTabController({required this.dynamicsType});
  final DynamicsTabType dynamicsType;

  String? offset;

  late final mainController = Get.find<MainController>();
  final dynamicsController = Get.find<DynamicsController>();

  @override
  void onInit() {
    super.onInit();
    queryData();
  }

  @override
  Future<void> onRefresh() {
    if (dynamicsType == .all) {
      mainController.setDynCount();
    }
    offset = null;
    // 下拉刷新要拿新内容，先清掉该 UP 首屏缓存
    if (LocalFollow.enabled && dynamicsType == .up) {
      LocalDynCache.remove(dynamicsController.hostMid, null);
    }
    return super.onRefresh();
  }

  @override
  List<DynamicItemModel>? getDataList(DynamicsDataModel response) {
    offset = response.offset;
    // 未登录时「UP」页签来自空间动态，has_more=false 即到底
    if (LocalFollow.enabled && response.hasMore == false) {
      isEnd = true;
    }
    return response.items;
  }

  @override
  Future<LoadingState<DynamicsDataModel>> customGetData() async {
    if (LocalFollow.enabled) {
      // 未登录：只有「UP」页签能看（用该 UP 的空间动态，和用户主页的"动态"页签同一个接口），
      // 「全部/投稿/番剧/专栏」是服务端聚合流，未登录拿不到
      if (dynamicsType == .up) {
        final mid = dynamicsController.hostMid;
        if (mid > 0) {
          return MemberHttp.memberDynamic(
            offset: offset,
            mid: mid,
            // 未登录时首屏先用缓存立刻出内容（切换 UP 不用等），再后台刷新
            preferCache: true,
          );
        }
        return const Error('先在上方选一个 UP');
      }
      return const Error('账号未登录：点上方头像可看单个 UP 的动态');
    }
    return DynamicsHttp.followDynamic(
      offset: offset,
      type: dynamicsType,
      hostMid: dynamicsController.hostMid,
      tempBannedList: dynamicsController.tempBannedList,
    );
  }

  Future<void> onRemove(int index, dynamic dynamicId) async {
    final res = await MsgHttp.removeDynamic(dynIdStr: dynamicId);
    if (res.isSuccess) {
      loadingState
        ..value.data!.removeAt(index)
        ..refresh();
      SmartDialog.showToast('删除成功');
    } else {
      res.toast();
    }
  }

  /// 重置游标等状态（切换 UP 与点重试都需要）。
  /// 注意：这里**不清缓存** —— 切换 UP 要靠缓存立刻出内容；
  /// 只在下拉刷新（用户明确要求新内容）时才清。
  void _resetForReload() {
    if (LocalFollow.enabled && dynamicsType == .up) {
      // 空间动态偶发慢（内部会自动重试），点"重试"时不能被上一次还在途的请求挡住，
      // 否则会出现"闪一下加载又回到没有数据"
      offset = null;
      isEnd = false;
      isLoading = false;
    }
    scrollController.jumpToTop();
  }

  @override
  Future<void> onReload() {
    _resetForReload();
    return super.onReload();
  }

  void onBlock(int index) {
    if (dynamicsType != .up) {
      loadingState
        ..value.data!.removeAt(index)
        ..refresh();
    }
  }

  void onUnfold(DynamicItemModel item, int index) {
    try {
      final list = loadingState.value.data!;
      final ids = item.modules.moduleFold!.ids!;
      final flag = index + ids.length + 1;
      for (int i = index + 1; i < flag; i++) {
        list[i].visible = true;
      }
      item.modules.moduleFold = null;
      loadingState.refresh();
    } catch (_) {}
  }

  @override
  void onChangeAccount(bool isLogin) => onReload();
}
