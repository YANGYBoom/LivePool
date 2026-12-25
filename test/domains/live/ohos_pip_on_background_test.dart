import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/domains/live/domain/ohos_pip_on_background.dart';

/// 「退到后台自动进小窗」的判定规则。
///
/// 这条链路最怕两件事：一是在没播的情况下预备/起窗（小窗里一片黑，用户还得
/// 手动关），二是用户自己按了暂停又被回前台时自动接上（等于替用户做决定）。
/// 所以把规则抽成纯函数锁在这里。
void main() {
  group('开播时预备小窗', () {
    bool prepare({bool isOhos = true, bool enabled = true, bool playing = true}) =>
        shouldPreparePip(isOhos: isOhos, enabled: enabled, playing: playing);

    test('鸿蒙 + 开关开 + 正在播：预备', () {
      expect(prepare(), isTrue);
    });

    test('开关关闭：不预备', () {
      expect(prepare(enabled: false), isFalse);
    });

    test('没在播：不预备（避免暂停时还挂自动起窗）', () {
      expect(prepare(playing: false), isFalse);
    });

    test('非鸿蒙平台：一律不接管', () {
      expect(prepare(isOhos: false), isFalse);
    });
  });

  group('回到前台收拾小窗', () {
    test('小窗还开着：要收窗', () {
      expect(shouldRestorePipOnResume(isOhos: true, inPip: true, pausedForPip: true), isTrue);
    });

    test('小窗在后台被关掉、播放器仍因让路暂停：要恢复', () {
      expect(shouldRestorePipOnResume(isOhos: true, inPip: false, pausedForPip: true), isTrue);
    });

    test('用户自己按的暂停：不替用户恢复', () {
      expect(shouldRestorePipOnResume(isOhos: true, inPip: false, pausedForPip: false), isFalse);
    });

    test('非鸿蒙平台：不接管恢复', () {
      expect(shouldRestorePipOnResume(isOhos: false, inPip: true, pausedForPip: true), isFalse);
    });
  });

  group('没在播时是否放掉预备控制器', () {
    bool release({
      bool inPip = false,
      bool pausedForPip = false,
      AppLifecycleState? lifecycle = AppLifecycleState.resumed,
    }) => shouldReleasePreparedPip(inPip: inPip, pausedForPip: pausedForPip, lifecycle: lifecycle);

    test('用户按了暂停（前台、没小窗）：收控制器', () {
      expect(release(), isTrue);
    });

    test('小窗已接管出画：不能收，否则刚起的小窗被销毁', () {
      expect(release(inPip: true), isFalse);
    });

    test('为小窗让声而暂停：不能收', () {
      expect(release(pausedForPip: true), isFalse);
    });

    test('应用已不在前台：不能收', () {
      expect(release(lifecycle: AppLifecycleState.paused), isFalse);
      expect(release(lifecycle: AppLifecycleState.hidden), isFalse);
    });

    test('生命周期未知（首帧前）：按前台处理', () {
      expect(release(lifecycle: null), isTrue);
    });
  });

  group('回前台要不要回到直播边缘', () {
    test('一秒内快速进出小窗：原地恢复，省掉重连黑窗', () {
      expect(shouldReopenAtLiveEdge(Duration.zero), isFalse);
      expect(shouldReopenAtLiveEdge(const Duration(milliseconds: 900)), isFalse);
    });

    test('停留到肉眼可见差距：重新开流从直播边缘接上', () {
      expect(shouldReopenAtLiveEdge(pipLiveEdgeReopenThreshold), isTrue);
      expect(shouldReopenAtLiveEdge(const Duration(seconds: 20)), isTrue);
    });
  });
}
