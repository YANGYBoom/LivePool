import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/config/danmaku_settings_controller.dart';

void main() {
  group('弹幕同屏上限', () {
    test('常规模式夹在滑块范围内', () {
      expect(DanmakuSettingsController.resolveVisibleCount(massMode: false, configured: 48), 48);
      expect(
        DanmakuSettingsController.resolveVisibleCount(massMode: false, configured: 999),
        DanmakuSettingsController.mainMaxVisibleCount,
      );
      expect(
        DanmakuSettingsController.resolveVisibleCount(massMode: false, configured: 1),
        DanmakuSettingsController.minimumVisibleCount,
      );
    });

    test('海量模式保留安全硬上限而不再无界', () {
      expect(DanmakuSettingsController.massModeMaxVisibleCount, DanmakuSettingsController.mainMaxVisibleCount);
      expect(
        DanmakuSettingsController.resolveVisibleCount(massMode: true, configured: 12),
        DanmakuSettingsController.massModeMaxVisibleCount,
      );
      expect(
        DanmakuSettingsController.resolveVisibleCount(massMode: true, configured: 120),
        DanmakuSettingsController.massModeMaxVisibleCount,
      );
    });

    test('小窗与多画面按各自上限收紧', () {
      expect(
        DanmakuSettingsController.resolveVisibleCount(
          massMode: true,
          configured: 120,
          cap: DanmakuSettingsController.compactMaxVisibleCount,
        ),
        DanmakuSettingsController.compactMaxVisibleCount,
      );
      expect(
        DanmakuSettingsController.resolveVisibleCount(
          massMode: false,
          configured: 48,
          cap: DanmakuSettingsController.multiviewCellMaxVisibleCount,
        ),
        DanmakuSettingsController.multiviewCellMaxVisibleCount,
      );
      expect(
        DanmakuSettingsController.resolveVisibleCount(
          massMode: false,
          configured: 8,
          cap: DanmakuSettingsController.compactMaxVisibleCount,
        ),
        DanmakuSettingsController.minimumVisibleCount,
      );
    });
  });
}
