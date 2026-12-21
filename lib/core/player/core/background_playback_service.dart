import 'dart:io';

import 'package:flutter/services.dart';
import 'package:livepool/core/platform/platform_utils.dart';
import 'package:livepool/core/platform/playback_session_bridge.dart';
import 'package:livepool/core/utils/latest_async_value_queue.dart';

/// Holds Android CPU/Wi-Fi resources only while user-initiated background
/// playback is active. The foreground media service remains the primary
/// process-lifetime mechanism.
///
/// 鸿蒙走另一条路：`PlaybackSessionBridge` 用长时任务（audioPlayback）+ AVSession
/// 保证后台/锁屏继续播放，并让系统播控中心接管。
class BackgroundPlaybackService {
  static const _channel = MethodChannel('livepool/background_playback');
  static bool sleepSessionActive = false;
  static bool audioOnlySessionActive = false;
  static bool? _appliedKeepAlive;
  static final LatestAsyncValueQueue<bool> _keepAliveTransitions = LatestAsyncValueQueue<bool>(_applyKeepAlive);

  static Future<void> setKeepAlive(bool enabled) async {
    if (PlatformUtils.isOhos) {
      if (_appliedKeepAlive == enabled) return;
      await PlaybackSessionBridge.setKeepAlive(enabled);
      _appliedKeepAlive = enabled;
      return;
    }
    if (!Platform.isAndroid) return;
    if (!_keepAliveTransitions.isRunning && _appliedKeepAlive == enabled) return;
    await _keepAliveTransitions.submit(enabled);
  }

  static Future<void> _applyKeepAlive(bool enabled) async {
    if (_appliedKeepAlive == enabled) return;
    try {
      await _channel.invokeMethod<void>('setKeepAlive', {'enabled': enabled});
      _appliedKeepAlive = enabled;
    } on PlatformException {
      // Older installations do not expose this channel yet.
      _appliedKeepAlive = enabled;
    }
  }
}
