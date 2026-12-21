import 'package:flutter/foundation.dart';
import 'package:livepool/core/platform/native_trace.dart';
import 'package:livepool/core/platform/platform_utils.dart';

/// 轻量轨迹日志：只在 `--dart-define=PL_TRACE=true` 时编译进产物。
///
/// 用来排查「进直播先播后停」「全屏返回丢页面」这类跨层（路由 / 播放器 /
/// 原生底栏）的时序问题：单点打日志看不出因果，统一带一个 tag 便于
/// `hilog | grep PLTRACE` 按时间顺序读。
///
/// 注意：鸿蒙上 Dart 的 `print` / `dart:developer log` 都进不了 hilog，
/// 必须走原生通道（见 [nativeTrace]），否则日志在真机上完全看不到。
void plTrace(String message) {
  if (!const bool.fromEnvironment('PL_TRACE', defaultValue: false)) return;
  final line = '[PLTRACE] $message';
  if (PlatformUtils.isOhos) {
    nativeTrace(line);
  } else {
    debugPrint(line);
  }
}
