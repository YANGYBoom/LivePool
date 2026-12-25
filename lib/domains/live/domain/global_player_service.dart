import 'dart:developer';

import 'package:livepool/core/config/settings_service.dart';
import 'package:livepool/core/player/core/live_playback_control.dart';
import 'package:livepool/core/player/kernel/floating_playback.dart';
import 'package:livepool/core/player/core/playback_lifecycle_coordinator.dart';
import 'package:livepool/core/player/core/live_audio_service.dart';
import 'package:livepool/domains/live/domain/android_pip_on_leave.dart';
import 'package:livepool/domains/live/domain/live_player_facade.dart';
import 'package:livepool/domains/live/domain/ohos_pip_on_background.dart';
import 'package:livepool/domains/live/domain/playback_source_interceptor.dart';
import 'package:livepool/core/player/models/player_engine.dart';
import 'package:livepool/core/platform/playback_session_bridge.dart';

class GlobalPlayerService {
  GlobalPlayerService._();

  static final GlobalPlayerService instance = GlobalPlayerService._();

  static PlaybackSourceInterceptor Function()? sourceInterceptorFactory;

  late final LivePlayerFacade playerManager;
  late final FloatingPlayback floating;

  late final PlaybackLifecycleCoordinator lifecycle;

  /// 鸿蒙退到后台自动进系统小窗；其它平台内部直接短路。
  late OhosPipOnBackground backgroundPip;

  /// Android 退到后台自动进系统小窗；非 Android 内部直接短路。
  late AndroidPipOnLeave androidPipOnLeave;

  LivePlayerFacade get player => playerManager;
  bool _initialized = false;
  Future<void>? _initializationFuture;

  bool get initialized => _initialized;

  Future<void> initialize({PlayerEngine defaultEngine = PlayerEngine.mediaKit}) async {
    if (_initialized) return;
    final inFlight = _initializationFuture;
    if (inFlight != null) {
      await inFlight;
      return;
    }

    final operation = _initialize(defaultEngine);
    _initializationFuture = operation;
    try {
      await operation;
    } finally {
      if (identical(_initializationFuture, operation)) _initializationFuture = null;
    }
  }

  Future<void> _initialize(PlayerEngine defaultEngine) async {
    playerManager = LivePlayerFacade(defaultEngine: defaultEngine, sourceInterceptor: sourceInterceptorFactory?.call());
    LivePlaybackControl.pauseIfPlaying = () async {
      if (playerManager.isPlayingNow) await playerManager.pause();
    };
    floating = FloatingPlayback(facade: playerManager);
    playerManager.floating = floating;
    lifecycle = PlaybackLifecycleCoordinator(
      pauseForLifecycle: () async => null,
      resumeFromLifecycle: (_) async => false,
      shouldContinueInBackground: () => LiveAudioService.shouldContinueInBackground,
      isAudioOnly: () => playerManager.desiredAudioOnlyMode,
      isSleepSessionActive: () => LiveAudioService.isSleepSessionActive,
      commitAudioOnlyPowerSaving: () => playerManager.setAudioOnly(true),
      prepareAudioOnlyVideoRestore: () => playerManager.setAudioOnly(false),
    )..start();
    backgroundPip = OhosPipOnBackground(
      facade: playerManager,
      enabled: () => SettingsService.to.player.ohosPipOnBackground.value,
    )..start();
    androidPipOnLeave = AndroidPipOnLeave(
      facade: playerManager,
      enabled: () => SettingsService.to.player.ohosPipOnBackground.value,
    )..start();
    // 系统播控（锁屏卡片 / 播控中心）按下的按键回到这里执行，并把状态写回 AVSession。
    PlaybackSessionBridge.bindCommandHandler((String command) async {
      switch (command) {
        case 'play':
          await playerManager.resume();
          await PlaybackSessionBridge.updateState(playing: true, positionMs: 0);
          break;
        case 'pause':
          await playerManager.pause();
          await PlaybackSessionBridge.updateState(playing: false, positionMs: 0);
          break;
        case 'stop':
          await playerManager.pause();
          await PlaybackSessionBridge.updateState(playing: false, positionMs: 0);
          break;
        default:
          break;
      }
    });
    _initialized = true;
    log("GlobalPlayerService: kernel facade ready.", name: "GlobalPlayerService");
  }

  Future<void> dispose() async {
    if (!_initialized) return;
    androidPipOnLeave.dispose();
    backgroundPip.dispose();
    await lifecycle.dispose();
    await floating.closeAppFloating();
    await playerManager.dispose();
    _initialized = false;
    log("GlobalPlayerService: Disposed.", name: "GlobalPlayerService");
  }
}
