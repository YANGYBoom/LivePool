import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/player/presentation/pip_failure_message.dart';

/// 直播间点画中画只会弹「打开画中画失败，请重试」，因为 UI 把驱动抛出的原因
/// 全吞了。这里锁住归类结果：不同原因要落到不同文案，用户才知道是该去系统
/// 设置开权限、等画面出图，还是干脆换个房间。
void main() {
  group('画中画失败原因归类', () {
    test('系统不允许小窗', () {
      expect(
        pipFailureMessageKey(UnsupportedError('System picture-in-picture is not available on this device.')),
        'pip_unavailable',
      );
      expect(
        pipFailureMessageKey(UnsupportedError('The platform refused to enter picture-in-picture.')),
        'pip_unavailable',
      );
      expect(pipFailureMessageKey(StateError('pip: unsupported')), 'pip_unavailable');
      expect(
        pipFailureMessageKey(StateError('No system picture-in-picture implementation is installed.')),
        'pip_unavailable',
      );
    });

    test('没有播放地址', () {
      expect(pipFailureMessageKey(StateError('pip: no playback source')), 'pip_no_source');
      expect(pipFailureMessageKey(StateError('pip: empty-url')), 'pip_no_source');
    });

    test('画面尺寸还没上报', () {
      expect(
        pipFailureMessageKey(StateError('Picture-in-picture needs a video size. Call onVideoSize() first.')),
        'pip_wait_frame',
      );
    });

    test('正在开窗', () {
      expect(pipFailureMessageKey(StateError('pip: busy')), 'pip_busy');
    });

    test('认不出的原因仍回退到通用文案', () {
      expect(pipFailureMessageKey(StateError('pip: start-error')), 'pip_enter_failed');
      expect(pipFailureMessageKey(Exception('boom')), 'pip_enter_failed');
    });
  });
}