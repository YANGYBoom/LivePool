import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/config/font_settings_controller.dart';
import 'package:livepool/core/ui/text_scale.dart';

void main() {
  test('关闭跟随系统时只用应用内倍率', () {
    expect(
      resolveTextScaleFactor(inAppFactor: 1.2, systemFactor: 1.6, followSystem: false),
      closeTo(1.2, 0.001),
    );
  });

  test('打开跟随系统后系统倍率与应用内倍率相乘', () {
    expect(
      resolveTextScaleFactor(inAppFactor: 1.2, systemFactor: 1.5, followSystem: true),
      closeTo(1.8, 0.001),
    );
  });

  test('系统倍率超大时按上限收口', () {
    expect(
      resolveTextScaleFactor(inAppFactor: 2.0, systemFactor: 3.2, followSystem: true),
      closeTo(FontSettingsController.maxCombinedTextScaleFactor, 0.001),
    );
  });

  test('系统倍率被调小时不低于下限', () {
    expect(
      resolveTextScaleFactor(inAppFactor: 0.5, systemFactor: 0.5, followSystem: true),
      closeTo(FontSettingsController.minTextScaleFactor, 0.001),
    );
  });

  test('系统倍率无效时按 1.0 处理', () {
    expect(
      resolveTextScaleFactor(inAppFactor: 1.3, systemFactor: double.nan, followSystem: true),
      closeTo(1.3, 0.001),
    );
    expect(
      resolveTextScaleFactor(inAppFactor: 1.3, systemFactor: 0, followSystem: true),
      closeTo(1.3, 0.001),
    );
  });
}