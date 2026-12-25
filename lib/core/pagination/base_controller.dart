import 'dart:async';

import 'package:livepool/core/index.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:livepool/core/network/site_transport_failure.dart';
import 'package:livepool/core/platform/platform_utils.dart';

class BaseController extends GetxController {
  var pageLoadding = false.obs;
  var loadding = false.obs;
  var pageEmpty = false.obs;
  var pageError = false.obs;
  var notLogin = false.obs;
  var errorMsg = "".obs;
  var showCellularBanner = false.obs;
  static bool neverShowCellularBanner = false;

  /// The native connectivity read is separate from committing visible state.
  /// Desktop requests retain their existing no-preflight policy.
  Future<List<ConnectivityResult>?> readRequestConnectivity() async {
    if (PlatformUtils.isDesktop) return null;
    // A platform without the plugin answers nothing at all; the timeout keeps
    // that from blocking the request behind a channel that never replies.
    return Connectivity().checkConnectivity().timeout(const Duration(seconds: 2));
  }

  /// Capture an ownership predicate before the asynchronous platform read.
  /// Stateful pagers can include their generation, not just route lifetime.
  bool Function() captureNetworkRequestOwnership() =>
      () => !isClosed;

  Future<bool> checkNetworkBeforeRequest() async {
    final ownsRequest = captureNetworkRequestOwnership();
    if (!ownsRequest()) return false;
    try {
      final connectivityResult = await readRequestConnectivity();
      if (!ownsRequest()) return false;
      if (connectivityResult == null) return true;
      if (connectivityResult.contains(ConnectivityResult.none) || connectivityResult.isEmpty) {
        handleError("network_disconnected", showPageError: true);
        return false;
      }
      showCellularBanner.value = connectivityResult.contains(ConnectivityResult.mobile) && !neverShowCellularBanner;
    } catch (_) {
      // A current plugin failure retains the existing fail-open policy;
      // a stale result must not admit another request or mutate the old view.
      return ownsRequest();
    }
    return ownsRequest();
  }

  void handleError(Object exception, {bool showPageError = false}) {
    var msg = exceptionToString(exception);
    final String? overrideKey = errorMessageKeyOverride(exception);
    if (overrideKey != null) {
      msg = i18n(overrideKey);
    }
    errorMsg.value = msg;
    final exceptionStr = exception.toString().toLowerCase();
    if (exceptionStr.contains("loginrequired") ||
        exceptionStr.contains("unauthorized") ||
        exceptionStr.contains("未登录")) {
      notLogin.value = true;
      pageError.value = false;
    } else {
      notLogin.value = false;
      pageError.value = true;
    }
    if (!showPageError) {
      ToastUtil.show(msg);
    }
  }

  /// 哪些失败要换成固定文案而不是原样显示技术错误。
  ///
  /// 平台一次都没答上话（DNS 污染、直连超时、代理没开）时，原样抛出
  /// `AngelPluginException(NETWORK: ...)` 或 `SocketException` 会让用户以为
  /// 「这个分区没有房间」。AngelLive 覆盖的境外平台在国内网络下必然走到这里，
  /// 所以统一换成可执行的提示。键名单独返回，纯函数便于测试。
  @visibleForTesting
  static String? errorMessageKeyOverride(Object exception) {
    if (exception == 'network_disconnected') {
      return 'network_disconnected_msg';
    }
    if (isUnreachableSiteFailure(exception)) {
      return 'site_unreachable_hint';
    }
    return null;
  }

  String exceptionToString(Object exception) {
    if (exception is String) return exception;
    String msg = exception.toString().replaceAll("Exception:", "").trim();
    if (msg.isEmpty) {
      msg = "未知错误，请重试";
    }
    return msg;
  }

  void onLogin() => notLogin.value = false;
  void onLogout() => notLogin.value = true;
}
