import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/video_controller_panel.dart';

/// 播放页右上角动作槽位的平台差异。
///
/// 画中画按钮原先只在 Android / Windows 出现，因为只有这两个平台有可用的
/// 小窗实现。鸿蒙这条原生渲染道（`PipBridge` + `PiPWindow`）接通后，槽位
/// 规则要跟着放开，否则按钮在鸿蒙上根本不存在，桥接代码永远走不到。
void main() {
  group('画中画槽位', () {
    test('Android 有画中画槽位', () {
      final slots = resolveTopActionTrailingSlots(
        fullscreen: false,
        android: true,
        windows: false,
      );
      expect(slots, contains(TopActionTrailingSlot.pip));
    });

    test('Windows 有画中画槽位', () {
      final slots = resolveTopActionTrailingSlots(
        fullscreen: false,
        android: false,
        windows: true,
      );
      expect(slots, contains(TopActionTrailingSlot.pip));
    });

    test('鸿蒙有画中画槽位', () {
      final slots = resolveTopActionTrailingSlots(
        fullscreen: false,
        android: false,
        windows: false,
        ohos: true,
      );
      expect(slots, contains(TopActionTrailingSlot.pip));
    });

    test('没有小窗实现的平台不挂画中画槽位', () {
      final slots = resolveTopActionTrailingSlots(
        fullscreen: false,
        android: false,
        windows: false,
      );
      expect(slots, isNot(contains(TopActionTrailingSlot.pip)));
    });

    test('鸿蒙不挂投屏槽位', () {
      // 投屏是 Android 专有实现，鸿蒙放开画中画不能顺带把投屏也带出来。
      final slots = resolveTopActionTrailingSlots(
        fullscreen: false,
        android: false,
        windows: false,
        ohos: true,
      );
      expect(slots, isNot(contains(TopActionTrailingSlot.cast)));
    });
  });
}