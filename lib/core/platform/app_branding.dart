import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:livepool/core/platform/platform_utils.dart';

/// 页面设计 → 系统品牌资源的同步桥（鸿蒙原生 `livepool/branding`）。
///
/// 夜场放映厅与经典设计各自对应一套桌面图标和启动图：原生侧把当前页面
/// 设计写入 Preferences 供下次冷启动的启动层读取，并在 API 26+ 上通过
/// alternateIcons 切换桌面图标。其它平台暂时只做空操作。
class AppBranding {
  AppBranding._();

  static const MethodChannel _channel = MethodChannel('livepool/branding');

  static Future<void> syncPageDesign(String design) async {
    if (kIsWeb || !PlatformUtils.isOhos) return;
    try {
      await _channel.invokeMethod<void>('setPageDesign', <String, Object>{'pageDesign': design});
    } catch (error) {
      debugPrint('AppBranding: sync pageDesign failed -> $error');
    }
  }

  /// 切换页面设计后不阻塞 UI 交互的后台同步。
  static void syncPageDesignUnawaited(String design) {
    unawaited(syncPageDesign(design));
  }
}
