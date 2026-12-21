import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:livepool/core/platform/platform_utils.dart';

/// 鸿蒙原生启动层（ArkTS 全屏覆盖层：app 图标 + 「LivePool」字标）的 Dart 端。
///
/// 覆盖层由 `ohos/entry/src/main/ets/components/LaunchOverlay.ets` 绘制，挂在
/// Index 页最上层。它存在的唯一原因：Flutter 的 XComponent 在引擎出首帧之前
/// 是一块白底，系统启动窗口收起后到首帧之间会闪白。原生层用和启动窗口同一个
/// 底色接住这段时间，顺带播一段入场动画。
///
/// 所以撤掉它的时机很关键：**必须等到 Flutter 第一帧真的画完**，早一帧就会
/// 把白屏露出来。非鸿蒙平台 [isSupported] 为 false，无需任何处理。
class LaunchOverlay {
  LaunchOverlay._();

  static const MethodChannel _channel = MethodChannel('livepool/launch');

  static bool get isSupported => !kIsWeb && PlatformUtils.isOhos;

  /// 通知原生层淡出并卸载覆盖层。
  ///
  /// 失败只记日志：原生层自己还有 8 秒兜底定时器，最坏情况是启动层多停一会，
  /// 不会永久遮挡界面。
  static Future<void> dismiss() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('dismiss');
    } catch (error) {
      debugPrint('LaunchOverlay: dismiss failed -> $error');
    }
  }
}
