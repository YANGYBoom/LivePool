import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/config/volume_settings_controller.dart';

/// 固定静音只作用于本应用：开关打开后任何音量请求都落到 0，
/// 关掉后按原值放行；旧备份缺字段时必须是关闭。
void main() {
  group('固定静音的解析与钳制', () {
    test('旧备份缺少开关字段时默认关闭', () {
      final parsed = VolumeSettingsController.parseConfig(<String, dynamic>{});
      expect(parsed.mute, isFalse);
    });

    test('备份里的开关原样恢复', () {
      final parsed = VolumeSettingsController.parseConfig(<String, dynamic>{'globalVolumeMute': true});
      expect(parsed.mute, isTrue);
    });

    test('开启时任何音量都锁到 0', () {
      expect(VolumeSettingsController.resolveForcedMute(true, 1.0), 0.0);
      expect(VolumeSettingsController.resolveForcedMute(true, 0.5), 0.0);
      expect(VolumeSettingsController.resolveForcedMute(true, 0.0), 0.0);
    });

    test('关闭时按原值放行并夹在 0..1', () {
      expect(VolumeSettingsController.resolveForcedMute(false, 0.5), 0.5);
      expect(VolumeSettingsController.resolveForcedMute(false, 1.6), 1.0);
      expect(VolumeSettingsController.resolveForcedMute(false, -0.2), 0.0);
      expect(VolumeSettingsController.resolveForcedMute(false, double.nan), 0.0);
    });
  });
}
