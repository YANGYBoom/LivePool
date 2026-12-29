import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:livepool/core/platform/platform_utils.dart';
import 'package:livepool/get/get.dart';

/// 系统字号的 Dart 端。
///
/// 应用默认用固定倍率渲染，忽略系统「字体大小」。设置里打开「跟随系统字号」
/// 之后需要真实的系统倍率：引擎虽然会把它塞进 settings channel，但部分鸿蒙
/// 版本上 Dart 侧读到的仍是 1.0，所以这里直接向原生要
/// （`ohos/entry/src/main/ets/common/SystemFontBridge.ets` 读
/// `context.config.fontSizeScale`），配置变化时由原生主动推。
///
/// 非鸿蒙平台退回引擎上报的 `PlatformDispatcher.textScaleFactor`。
class SystemTextScale {
  SystemTextScale._();

  static const MethodChannel _channel = MethodChannel('livepool/system_font');

  /// 当前系统字号倍率。1.0 表示系统未放大。
  static final RxDouble factor = 1.0.obs;

  static bool get _nativeSupported => !kIsWeb && PlatformUtils.isOhos;

  static bool _listening = false;

  /// 读一次当前倍率并订阅后续变化。重复调用是安全的。
  static Future<void> initialize() async {
    if (_listening) return;
    _listening = true;

    if (!_nativeSupported) {
      factor.value = _clampFactor(_engineFactor());
      return;
    }

    _channel.setMethodCallHandler((call) async {
      if (call.method != 'onScaleChanged') return null;
      factor.value = _clampFactor((call.arguments as num?)?.toDouble() ?? 1.0);
      debugPrint('SystemTextScale: pushed scale=${call.arguments} -> ${factor.value}');
      return null;
    });

    try {
      final value = await _channel.invokeMethod<num>('currentScale');
      factor.value = _clampFactor(value?.toDouble() ?? 1.0);
      debugPrint('SystemTextScale: native currentScale=$value -> ${factor.value}');
    } catch (error) {
      debugPrint('SystemTextScale: currentScale failed -> $error');
      factor.value = _clampFactor(_engineFactor());
    }
  }

  /// 引擎上报的系统倍率，作为原生桥不可用时的兜底。
  static double _engineFactor() {
    final scaler = WidgetsBinding.instance.platformDispatcher.textScaleFactor;
    return scaler.isFinite && scaler > 0 ? scaler : 1.0;
  }

  /// 系统倍率有上下界：鸿蒙最大档接近 3.2×，0.5 以下会让文字不可读。
  static double _clampFactor(double value) => value.clamp(0.5, 3.2).toDouble();

  @visibleForTesting
  static void debugReset({double initial = 1.0}) {
    _listening = false;
    factor.value = initial;
  }
}
