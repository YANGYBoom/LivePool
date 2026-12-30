import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:livepool/core/perf/trace_log.dart';
import 'package:livepool/core/platform/pip_bridge.dart';
import 'package:livepool/core/platform/platform_utils.dart';
import 'package:livepool/domains/live/domain/live_player_facade.dart';

/// 鸿蒙「退到后台自动进系统小窗」。
///
/// 为什么由系统起窗而不是本端起：鸿蒙的 `startPiP()` 必须在应用还在前台时
/// 调用，实测等到 `hidden` / `inactive` 再调都会直接建窗失败（1300013）。
/// 官方路线是前台把 `PiPController` 备好并 `setAutoStartEnabled(true)`，
/// 应用切后台时由系统起窗，所以这里的职责是：
/// 1. 直播真正在播（且开关打开）时调用 [LivePlayerFacade.prepareOhosPip] 预备；
/// 2. 暂停或离开直播时释放预备，避免暂停状态下还挂着自动起窗；
/// 3. 订阅原生小窗状态，交给 [LivePlayerFacade.handleOhosPipState] 处理让声与复原；
/// 4. 回到前台时收窗并复原播放。
///
/// 与 `PlaybackLifecycleCoordinator` 的分工：协调器决定「后台该不该暂停」，
/// 闸门只管小窗这一条的预备、接管与复原。
class OhosPipOnBackground with WidgetsBindingObserver {
  OhosPipOnBackground({required this.facade, required this.enabled});

  final LivePlayerFacade facade;

  /// 懒读设置：构造时设置服务可能还没起来。
  final bool Function() enabled;

  bool _started = false;
  bool _disposed = false;
  StreamSubscription<bool>? _transportSub;
  StreamSubscription<bool>? _pipSub;
  StreamSubscription<Object?>? _commitSub;

  /// 预备/释放串行泵：切回前台重开流时 transport 会先 false 再 true，
  /// 若 stop 与 prepare 并发下发，先到的 stop 可能把后到的 prepare 建好的
  /// 控制器收掉（或反过来留下不该有的自动起窗）。统一在这里排队按最新状态收敛。
  bool _syncing = false;
  bool _syncDirty = false;
  bool _syncPlaying = false;

  void start() {
    if (_started || _disposed) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    if (!PlatformUtils.isOhos) return;
    _transportSub ??= facade.onTransportPlaying.listen((bool playing) {
      unawaited(_syncPreparation(playing: playing));
    });
    // 开播那一拍流地址可能还没落地（先有 playing 再有 commit），
    // 所以两条流都听：拿到地址就预备，避免因为时序漏掉。
    _commitSub ??= facade.onCommitChanged.listen((Object? _) {
      unawaited(_syncPreparation(playing: facade.isTransportPlaying));
    });
    _pipSub ??= PipBridge.onStateChange.listen((bool active) {
      unawaited(facade.handleOhosPipState(active));
    });
  }

  bool _readEnabled() {
    try {
      return enabled();
    } catch (_) {
      // 设置服务没就绪时按关闭处理：宁可不开小窗，也不要在启动过程中抛错。
      return false;
    }
  }

  Future<void> _syncPreparation({required bool playing}) async {
    if (_disposed) return;
    _syncPlaying = playing;
    _syncDirty = true;
    if (_syncing) return;
    _syncing = true;
    try {
      while (_syncDirty && !_disposed) {
        _syncDirty = false;
        final bool currentlyPlaying = _syncPlaying;
        if (shouldPreparePip(isOhos: PlatformUtils.isOhos, enabled: _readEnabled(), playing: currentlyPlaying)) {
          plTrace('[pip] preparing for background auto start');
          await facade.prepareOhosPip();
          continue;
        }
        // 暂停或关了开关：预备好的控制器要收掉，否则下次切后台系统还会起窗。
        // 但「没在播」不等于「用户按了暂停」—— 见 [shouldReleasePreparedPip]。
        if (!currentlyPlaying &&
            shouldReleasePreparedPip(
              inPip: facade.isInPip.value,
              pausedForPip: facade.isOhosPipPaused,
              lifecycle: WidgetsBinding.instance.lifecycleState,
            )) {
          plTrace('[pip] release prepared: playing=false inPip=${facade.isInPip.value}');
          await PipBridge.stop();
        }
      }
    } finally {
      _syncing = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    unawaited(handleState(state));
  }

  /// 公开给测试与手动复位用。
  Future<void> handleState(AppLifecycleState state) async {
    if (_disposed || !PlatformUtils.isOhos) return;
    if (state != AppLifecycleState.resumed) return;
    await _restoreOnResume();
  }

  Future<void> _restoreOnResume() async {
    if (!shouldRestorePipOnResume(
      isOhos: PlatformUtils.isOhos,
      inPip: facade.isInPip.value,
      pausedForPip: facade.isOhosPipPaused,
    )) {
      return;
    }
    try {
      await facade.restoreAfterOhosPip();
      plTrace('[pip] restore on resume');
    } catch (error) {
      plTrace('[pip] restore on resume failed: $error');
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_transportSub?.cancel());
    unawaited(_pipSub?.cancel());
    unawaited(_commitSub?.cancel());
    _transportSub = null;
    _pipSub = null;
    _commitSub = null;
    if (_started) WidgetsBinding.instance.removeObserver(this);
  }
}

/// 开播时该不该预备小窗。
@visibleForTesting
bool shouldPreparePip({required bool isOhos, required bool enabled, required bool playing}) {
  // 只有鸿蒙有这条原生渲染道，其它平台走应用内悬浮窗 / 系统 PiP 驱动。
  if (!isOhos) return false;
  if (!enabled) return false;
  return playing;
}

/// 「没在播」时该不该放掉预备好的小窗控制器。
///
/// 三种「没在播」都不是用户按的暂停，停掉控制器会把系统刚起的小窗一起销毁
/// （真机实测：起窗后 0.25s 主播放器让声暂停 → 这里误判 → 小窗 0.3s 就没了）：
/// 1. [inPip]：小窗已经接管出画；
/// 2. [pausedForPip]：为小窗让声而暂停，收窗时会自己恢复；
/// 3. 应用不在前台：切后台本身就可能让播放器停下。
@visibleForTesting
bool shouldReleasePreparedPip({
  required bool inPip,
  required bool pausedForPip,
  required AppLifecycleState? lifecycle,
}) {
  if (inPip || pausedForPip) return false;
  if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return false;
  return true;
}

/// 小窗里主播放器暂停多久之后，回前台要重新开流而不是原地恢复。
///
/// 小窗是另一条原生播放器，一直在直播边缘出画；主播放器却是暂停在
/// 「进小窗那一拍」的位置。停留时间短的时候两者差不多，原地 resume 最省；
/// 一旦超过一两秒，暂停点离直播边缘的差距已经肉眼可见（实测差几十秒），
/// 只能重新开一路流从直播边缘接上。
const Duration pipLiveEdgeReopenThreshold = Duration(milliseconds: 1200);

bool shouldReopenAtLiveEdge(Duration awayInPip) => awayInPip >= pipLiveEdgeReopenThreshold;

/// 回到前台时该不该收拾小窗。
///
/// 两种情况都要处理：小窗还开着（收窗并恢复播放），以及小窗在后台被用户
/// 关掉、Flutter 播放器还停在「因小窗让路」的暂停上（补一次恢复）。
/// 用户自己按的暂停不算在内 —— [pausedForPip] 只在小窗接管时置位。
@visibleForTesting
bool shouldRestorePipOnResume({required bool isOhos, required bool inPip, required bool pausedForPip}) {
  if (!isOhos) return false;
  return inPip || pausedForPip;
}
