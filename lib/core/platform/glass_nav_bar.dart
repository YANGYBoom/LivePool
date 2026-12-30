import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:livepool/core/platform/platform_utils.dart';

/// 一个交给原生底栏渲染的栏目。
///
/// 图标不上送：ArkTS 侧按 [key] 映射到系统符号（`sys.symbol.*`），
/// 这样图标永远跟随系统风格，也不需要为多套分辨率出图。
class GlassNavItem {
  const GlassNavItem({required this.key, required this.label});

  final String key;
  final String label;

  Map<String, dynamic> toJson() => <String, dynamic>{'key': key, 'label': label};
}

/// 鸿蒙原生沉浸光感底栏（ArkTS，`uiMaterial.ImmersiveMaterial`）的 Dart 端。
///
/// 底栏本身由 ArkTS 绘制并浮在 Flutter 画面之上，所以这里只负责下推栏目、
/// 选中项与主题外观参数，并接收点击回调。非鸿蒙平台 [isSupported] 为 false，
/// 调用方应回退到 Flutter 自绘的 NavigationBar。
class GlassNavBar {
  GlassNavBar._();

  static const MethodChannel _channel = MethodChannel('livepool/glass_nav');

  /// 与 ArkTS 侧 `BAR_HEIGHT` 对齐的基准高度（1× 档位）。
  static const double _baseBarHeight = 56;

  /// 胶囊与屏幕底边的间距（ArkTS 侧 `BOTTOM_MARGIN`）。
  static const double bottomMargin = 16;

  /// 最近一次下推的窗口宽度（vp）。
  static double _viewportWidth = 360;

  /// 宽屏（Pura X 内屏 / 折叠屏展开）放大档位，必须与 ArkTS 侧保持一致。
  static double get scale {
    if (_viewportWidth >= 840) return 1.3;
    if (_viewportWidth >= 600) return 1.18;
    return 1;
  }

  static double get barHeight => (_baseBarHeight * scale).roundToDouble();

  /// 列表内容需要多留的底部高度：胶囊上沿 + 呼吸余量。
  ///
  /// 固定按移动端最宽档位计算，不随首帧下推的视口宽度抖动：底栏浮在 Flutter
  /// 之上，滚动区内边距忽大忽小会让最后一行上下跳。手机上多留的 10vp 藏在
  /// 胶囊背后，看不出来。
  static double get contentInset => (_baseBarHeight * 1.18).roundToDouble() + bottomMargin + 16;

  /// 一次性提示（toast）需要抬升的高度：胶囊上沿 + 呼吸余量。
  ///
  /// 比 [contentInset] 更贴身：列表末尾要留滚动余量，提示只要不被胶囊挡住。
  /// 底栏是 ArkTS 画的、浮在 Flutter 画面之上，所以 Flutter 自己的
  /// overlay 里画在底边的东西（例如 SmartDialog 的 toast）一定会被它压住，
  /// 在 Dart 层只能把这部分内容抬上去。
  static double get noticeInset => bottomMargin + barHeight + 8;

  /// 原生底栏被点击时回调（参数是下推时 items 的下标）。
  static void Function(int index)? onSelected;

  static bool get isSupported {
    if (kIsWeb) return false;
    return PlatformUtils.isOhos;
  }

  static bool _handlerBound = false;
  static String _lastPayload = '';

  static Future<void> _ensureHandler() async {
    if (_handlerBound) return;
    _handlerBound = true;
    _channel.setMethodCallHandler((MethodCall call) async {
      if (call.method != 'onSelected') return null;
      final dynamic raw = call.arguments;
      if (raw is! String) return null;
      try {
        final Map<String, dynamic> args = jsonDecode(raw) as Map<String, dynamic>;
        final int index = (args['selected'] as num?)?.toInt() ?? (args['index'] as num?)?.toInt() ?? 0;
        onSelected?.call(index);
      } catch (error) {
        debugPrint('GlassNavBar: bad onSelected payload -> $error');
      }
      return null;
    });
  }

  /// 下推栏目、选中项和主题样式。内容没变时不发消息，避免每帧过通道。
  static Future<void> configure({
    required List<GlassNavItem> items,
    required int selectedIndex,
    bool visible = true,
    bool isDarkTheme = false,
    Color primaryColor = const Color(0xFF59C6F6),
    Color? barSurfaceColor,
    Color? barIdleColor,
    Color? barOutlineColor,
    double viewportWidth = 0,
  }) async {
    if (!isSupported) return;
    if (viewportWidth > 0) _viewportWidth = viewportWidth;
    await _ensureHandler();
    String colorHex(Color color) => '#${color.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase()}';
    final Color resolvedSurface = barSurfaceColor ?? (isDarkTheme ? const Color(0xEB1B222A) : const Color(0xF0F8FAFC));
    final Color resolvedInactive = barIdleColor ?? (isDarkTheme ? const Color(0xD1B7C1CC) : const Color(0xD1536273));
    final Color resolvedOutline = barOutlineColor ?? (isDarkTheme ? const Color(0x38303943) : const Color(0x80FFFFFF));
    final String payload = jsonEncode(<String, dynamic>{
      'items': items.map((GlassNavItem item) => item.toJson()).toList(),
      'selected': selectedIndex,
      'visible': visible,
      'isDarkTheme': isDarkTheme,
      'primaryColor': colorHex(primaryColor),
      'barSurfaceColor': colorHex(resolvedSurface),
      'barIdleColor': colorHex(resolvedInactive),
      'barOutlineColor': colorHex(resolvedOutline),
      'viewportWidth': _viewportWidth,
    });
    if (payload == _lastPayload) return;
    _lastPayload = payload;
    try {
      await _channel.invokeMethod<void>('configure', payload);
    } on PlatformException catch (error) {
      debugPrint('GlassNavBar.configure failed: ${error.message}');
    }
  }

  /// 清掉「上一条已下推内容」缓存。
  ///
  /// 首页壳重建（例如横竖屏切换、页面被系统重新创建）后，原生侧的栏目/显隐
  /// 可能已经不是 Dart 这边记录的那一份，而 `configure` 的去重会让完全相同的
  /// 内容不再下推 —— 底栏就会一直留在旧状态里。壳重挂时先清缓存再推一次。
  static void resetCache() {
    _lastPayload = '';
  }

  /// 只更新选中项（切页时用，比整包 configure 便宜）。
  static Future<void> setSelected(int selectedIndex) async {
    if (!isSupported) return;
    await _ensureHandler();
    try {
      await _channel.invokeMethod<void>('setSelected', jsonEncode(<String, dynamic>{'selected': selectedIndex}));
    } on PlatformException catch (error) {
      debugPrint('GlassNavBar.setSelected failed: ${error.message}');
    }
  }

  /// 显隐。进入二级页面或离开首页时收起，返回首页后再恢复。
  static Future<void> setVisible(bool visible) async {
    if (!isSupported) return;
    await _ensureHandler();
    try {
      await _channel.invokeMethod<void>('setVisible', jsonEncode(<String, dynamic>{'visible': visible}));
    } on PlatformException catch (error) {
      debugPrint('GlassNavBar.setVisible failed: ${error.message}');
    }
  }
}
