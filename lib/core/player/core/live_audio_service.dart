import 'dart:async';

import 'dart:io';

import 'package:livepool/core/index.dart';
import 'package:livepool/core/player/core/background_playback_policy.dart';
import 'package:livepool/core/player/core/background_playback_service.dart';
import 'package:livepool/core/player/core/playback_lifecycle_coordinator.dart';
import 'package:livepool/core/platform/playback_session_bridge.dart';
import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:livepool/core/perf/trace_log.dart';

class LiveAudioService {
  LiveAudioService._();

  static Timer? _sleepTimer;
  static int _sleepMinutes = 60;
  static Future<void> Function()? _pauseCommand;

  static bool get isSleepSessionActive => BackgroundPlaybackService.sleepSessionActive;

  static bool get shouldContinueInBackground => BackgroundPlaybackPolicy.shouldContinue(
    backgroundPlaybackEnabled: SettingsService.to.app.enableBackgroundPlay.v,
    sleepSessionActive: isSleepSessionActive,
    audioOnlySessionActive: BackgroundPlaybackService.audioOnlySessionActive,
  );

  static void configurePlaybackCommands({
    required Future<void> Function() play,
    required Future<void> Function() pause,
    required Future<void> Function() stop,
    required Future<PlaybackLifecyclePauseToken?> Function() pauseForInterruption,
    required Future<bool> Function(PlaybackLifecyclePauseToken token) resumeFromInterruption,
  }) {
    _pauseCommand = pause;
  }

  static Future<void> setPlayer(
    dynamic player, {
    required bool audioOnly,
    int? sessionId,
    bool Function()? isSourceCurrent,
    double Function()? targetVolume,
  }) async {
    if (isSourceCurrent?.call() == false) return;
    BackgroundPlaybackService.audioOnlySessionActive = audioOnly;
    await syncKeepAlive();
  }

  /// 只做"会话侧"的准备：长时任务 + AVSession + 元数据。
  ///
  /// **必须在打开播放器之前调用。** 鸿蒙上 AVSession 的 activate / 长时任务
  /// 的申请会让系统重新评估本应用的音频焦点，正在跑的 AVPlayer 会收到一次
  /// 音频中断并自动 pause —— 真机轨迹里正好是"开播 1.4 秒后停、再过 4 秒被
  /// 看门狗拉回来"。把会话建在开播之前，这次焦点变化就落在一块还没出声的
  /// 播放器上，不会有可听的中断。
  static Future<void> prepare(String roomId, String title, String author, String? cover) async {
    plTrace('[audio] prepare room=$roomId keepAlive=${SettingsService.to.app.enableBackgroundPlay.v}');
    if (BackgroundPlaybackService.sleepSessionActive) {
      _armSleepTimer();
    }
    await syncKeepAlive();
    await PlaybackSessionBridge.updateMetadata(title: title, artist: author);
  }

  /// 播放真正开始之后再把"正在播放"写回系统（播控卡片 / 锁屏按钮）。
  static Future<void> markPlaying() async {
    plTrace('[audio] markPlaying');
    // 开播前那次 setKeepAlive 可能因为"还没有音频流"被拒绝过长时任务，
    // 这时再要一次（原生侧只在未启动时重试，不会重复申请）。
    if (SettingsService.to.app.enableBackgroundPlay.v) {
      await PlaybackSessionBridge.setKeepAlive(true);
    }
    await PlaybackSessionBridge.updateState(playing: true, positionMs: 0);
  }

  /// 兼容入口：准备 + 立即标记播放。用于没有独立 open 阶段的场景。
  static Future<void> start(String roomId, String title, String author, String? cover) async {
    await prepare(roomId, title, author, cover);
    await markPlaying();
  }

  static Future<void> stop() async {
    plTrace('[audio] stop');
    _cancelSleepTimer();
    await PlaybackSessionBridge.updateState(playing: false, positionMs: 0);
    await syncKeepAlive();
  }

  static Future<void> configureSleepTimer({required bool enabled, required int minutes}) async {
    _sleepMinutes = minutes.clamp(1, AppSettingsController.maxSleepMinutes).toInt();
    BackgroundPlaybackService.sleepSessionActive = enabled;
    if (enabled) {
      _armSleepTimer();
    } else {
      _cancelSleepTimer();
    }
  }

  static void _armSleepTimer() {
    _cancelSleepTimer();
    _sleepTimer = Timer(Duration(minutes: _sleepMinutes), () {
      BackgroundPlaybackService.sleepSessionActive = false;
      unawaited(_pauseCommand?.call());
    });
  }

  static void _cancelSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
  }

  static Future<void> configureBackgroundPlayback({required bool enabled}) {
    return BackgroundPlaybackService.setKeepAlive(enabled);
  }

  static Future<void> syncKeepAlive() {
    return configureBackgroundPlayback(enabled: SettingsService.to.app.enableBackgroundPlay.v);
  }

  static Future<bool> requestPlatformPermissions() async {
    if (!Platform.isAndroid) return true;

    if (await Permission.notification.status != PermissionStatus.granted) {
      bool confirm = await _showExplainDialog(
        title: i18n("permission_notification_title"),
        content: i18n("permission_notification_content"),
      );
      if (confirm) await Permission.notification.request();
      if (await Permission.notification.status != PermissionStatus.granted) return false;
    }

    if (await Permission.ignoreBatteryOptimizations.status != PermissionStatus.granted) {
      bool confirm = await _showExplainDialog(
        title: i18n("permission_battery_title"),
        content: i18n("permission_battery_content"),
      );
      if (confirm) await Permission.ignoreBatteryOptimizations.request();
    }
    return true;
  }

  static Future<bool> _showExplainDialog({required String title, required String content}) async {
    bool isConfirm = false;
    await SmartDialog.show(
      builder: (context) => Container(
        width: 300,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: Theme.of(context).cardColor, borderRadius: BorderRadius.circular(15)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: AppTextStyles.t18.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            Text(content, textAlign: TextAlign.center, style: AppTextStyles.t14),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                TextButton(onPressed: () => SmartDialog.dismiss(), child: Text(i18n("permission_cancel"))),
                ElevatedButton(
                  onPressed: () {
                    isConfirm = true;
                    SmartDialog.dismiss();
                  },
                  child: Text(i18n("permission_go_enable")),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    return isConfirm;
  }
}
