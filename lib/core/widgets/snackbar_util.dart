import 'package:livepool/core/index.dart';

/// 带语义的短提示。
///
/// 这里**不再**用 `Get.snackbar`：它把内容画进 Flutter 的 overlay 并贴底，
/// 而鸿蒙的胶囊底栏是 ArkTS 画的、浮在 Flutter 画面之上，overlay 里的东西
/// 一定会被压住，Dart 侧改不了 z-order。统一转给 [ToastUtil]，由它把底部
/// 提示抬到底栏上沿之上。
class SnackBarUtil {
  static void success(String text) => ToastUtil.show(text);

  static void error(String text) => ToastUtil.show(text, tone: ToastTone.error);
}