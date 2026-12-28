import 'package:livepool/core/config/font_settings_controller.dart';

/// 应用内倍率与系统字号倍率的合成结果。
///
/// 关闭「跟随系统字号」时只看应用内倍率；打开后两者相乘，再夹在
/// [FontSettingsController.minTextScaleFactor] 与
/// [FontSettingsController.maxCombinedTextScaleFactor] 之间。系统字号最大
/// 可到 3.2×，不封顶会让小格、徽标这类紧凑布局整片溢出。
double resolveTextScaleFactor({required double inAppFactor, required double systemFactor, required bool followSystem}) {
  final system = followSystem && systemFactor.isFinite && systemFactor > 0 ? systemFactor : 1.0;
  return (inAppFactor * system)
      .clamp(FontSettingsController.minTextScaleFactor, FontSettingsController.maxCombinedTextScaleFactor)
      .toDouble();
}
