import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/domains/live/domain/android_pip_on_leave.dart';

void main() {
  group('退到后台自动小窗的登记条件', () {
    test('安卓在播且开关打开时登记', () {
      expect(
        shouldArmAutoEnterOnLeave(isAndroid: true, enabled: true, playing: true, inPip: false, audioOnly: false),
        isTrue,
      );
    });

    test('非安卓平台一律不登记', () {
      for (final bool playing in <bool>[true, false]) {
        expect(
          shouldArmAutoEnterOnLeave(isAndroid: false, enabled: true, playing: playing, inPip: false, audioOnly: false),
          isFalse,
        );
      }
    });

    test('开关关掉时不登记', () {
      expect(
        shouldArmAutoEnterOnLeave(isAndroid: true, enabled: false, playing: true, inPip: false, audioOnly: false),
        isFalse,
      );
    });

    test('没在播（暂停 / 网页视图已销毁）不登记', () {
      expect(
        shouldArmAutoEnterOnLeave(isAndroid: true, enabled: true, playing: false, inPip: false, audioOnly: false),
        isFalse,
      );
    });

    test('已经在小窗里不再重复登记', () {
      expect(
        shouldArmAutoEnterOnLeave(isAndroid: true, enabled: true, playing: true, inPip: true, audioOnly: false),
        isFalse,
        reason: '起窗时参数已被替换，重复登记只会互相覆盖',
      );
    });

    test('只听声音时不登记', () {
      expect(
        shouldArmAutoEnterOnLeave(isAndroid: true, enabled: true, playing: true, inPip: false, audioOnly: true),
        isFalse,
        reason: '音频模式缩出来的是一张停帧，后台播放策略才是这条路的归宿',
      );
    });
  });

  group('交给平台的小窗比例', () {
    test('横屏流按 16:9', () {
      final size = pipAspectSize(16 / 9);
      expect(size.height, 1000);
      expect(size.width, 1778);
    });

    test('竖屏流按 9:16', () {
      final size = pipAspectSize(9 / 16);
      expect(size.height, 1000);
      expect(size.width, 563);
    });

    test('没有可用的比例时退回 16:9', () {
      for (final double ratio in <double>[0, -1, double.nan, double.infinity]) {
        final size = pipAspectSize(ratio);
        expect(size.width, 1778, reason: 'ratio=$ratio');
        expect(size.height, 1000);
      }
    });

    test('极端比例被夹在合法范围内', () {
      expect(pipAspectSize(100).width, 4096);
      expect(pipAspectSize(0.0001).width, greaterThanOrEqualTo(1));
    });
  });
}