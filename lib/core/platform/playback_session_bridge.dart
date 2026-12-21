import 'dart:async';

import 'package:flutter/services.dart';
import 'package:livepool/core/platform/platform_utils.dart';

/// 鸿蒙侧的后台播放 / 系统媒体会话桥。
///
/// 对应原生 `ohos/entry/src/main/ets/common/PlaybackSessionBridge.ets`：
/// - `setKeepAlive` 申请/释放长时任务（audioPlayback），保证退到后台或被锁屏时
///   进程不被冻结，音频可以继续播；
/// - `updateMetadata` / `updateState` 把当前直播间写进 AVSession，系统播控中心和
///   锁屏卡片才能显示标题并给出播放/暂停按钮；
/// - 系统按键通过 `onCommand` 反向回传给 Flutter，由播放器执行。
class PlaybackSessionBridge {
  PlaybackSessionBridge._();

  static const MethodChannel _channel = MethodChannel('livepool/playback_session');

  static Future<void> Function(String command)? _commandHandler;

  /// 注册系统播控按键回调（play / pause / stop / next / previous）。
  static void bindCommandHandler(Future<void> Function(String command) handler) {
    _commandHandler = handler;
    _channel.setMethodCallHandler((MethodCall call) async {
      if (call.method == 'onCommand') {
        final String command = (call.arguments as String?) ?? '';
        if (command.isNotEmpty) {
          await _commandHandler?.call(command);
        }
      }
      return null;
    });
  }

  static Future<bool> setKeepAlive(bool enabled) async {
    if (!PlatformUtils.isOhos) return false;
    try {
      final bool? ok = await _channel.invokeMethod<bool>('setKeepAlive', <String, dynamic>{'enabled': enabled});
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> updateMetadata({required String title, required String artist}) async {
    if (!PlatformUtils.isOhos) return;
    try {
      await _channel.invokeMethod<void>('updateMetadata', <String, dynamic>{'title': title, 'artist': artist});
    } catch (_) {
      // 通道不可用时不影响播放本身。
    }
  }

  static Future<void> updateState({required bool playing, required int positionMs}) async {
    if (!PlatformUtils.isOhos) return;
    try {
      await _channel.invokeMethod<void>('updateState', <String, dynamic>{'playing': playing, 'position': positionMs});
    } catch (_) {
      // 同上。
    }
  }
}
