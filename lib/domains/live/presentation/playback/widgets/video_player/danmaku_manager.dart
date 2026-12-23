import 'dart:async';

import 'package:flame_barrage/flame_barrage.dart';
import 'package:flutter/scheduler.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/danmaku/danmaku_message_actions.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/video_controller.dart';

/// Owns the room's danmaku surface state, settings sync and message actions.
///
/// Extracted from `video_controller.dart` so playback, danmaku and layout
/// concerns can be split and tested independently.
class DanmakuManager {
  final BarrageController controller;
  final BarrageController pipController;
  final List<Worker> workers = [];
  final SettingsService settingsService;
  final VideoController videoController;
  final RxInt _visualSettingsRevision = 0.obs;
  bool _configUpdateScheduled = false;
  bool _settingsDirty = false;
  bool _disposed = false;
  DateTime? _lastLongPressAction;

  DanmakuManager({
    required this.controller,
    required this.pipController,
    required this.settingsService,
    required this.videoController,
  });

  void setupWorkers() {
    final dm = settingsService.danmaku;

    videoController.hideDanmaku.value = dm.hideDanmaku.v;
    videoController.noEmojiMode.value = dm.noEmojiMode.v;
    videoController.danmakuArea.value = dm.danmakuArea.v;
    videoController.danmakuTopArea.value = dm.danmakuTopArea.v;
    videoController.danmakuBottomArea.value = dm.danmakuBottomArea.v;
    final migratedSpeed = dm.danmakuSpeed.v.clamp(20.0, 400.0).toDouble();
    videoController.danmakuSpeed.value = migratedSpeed;
    if (migratedSpeed != dm.danmakuSpeed.v) {
      dm.danmakuSpeed.v = migratedSpeed;
    }
    videoController.danmakuFontSize.value = dm.danmakuFontSize.v;
    videoController.danmakuFontWeight.value = dm.danmakuFontWeight.v;
    videoController.danmakuFontBorder.value = dm.danmakuFontBorder.v;
    videoController.danmakuMassMode.value = dm.danmakuMassMode.v;
    videoController.danmakuLetterSpacing.value = dm.danmakuLetterSpacing.v;
    videoController.danmakuOpacity.value = dm.danmakuOpacity.v;
    videoController.enableDanmakuStroke.value = dm.enableDanmakuStroke.v;
    videoController.danmakuFps.value = dm.danmakuFps.v;
    videoController.roomDanmakuFontFamily.value = dm.danmakuFontFamilyName.v;

    // 房间内"画面弹幕"开关是房间本地状态:只隐藏画面覆盖层,不写回全局
    // hideDanmaku。此前的双向同步会把一次画面隐藏放大成全局关闭——弹幕
    // 连接被拆除(侧边栏列表随之断流)、控制栏的弹幕按钮也因全局门控
    // (video_controller_panel 对 !hideDanmaku 的过滤)一起消失,房间里
    // 没有任何入口可以重新打开。全局开关只属于设置页:它仍是新房间的
    // 初始值与连接总闸(见 danmaku_controller / live_play_controller)。

    final List<Rx> visualProperties = [
      videoController.danmakuArea,
      videoController.danmakuTopArea,
      videoController.danmakuBottomArea,
      videoController.danmakuSpeed,
      videoController.danmakuFontSize,
      videoController.danmakuFontWeight,
      videoController.danmakuFontBorder,
      videoController.danmakuLetterSpacing,
      videoController.danmakuMassMode,
      videoController.danmakuOpacity,
      videoController.enableDanmakuStroke,
      videoController.danmakuFps,
      videoController.roomDanmakuFontFamily,
      videoController.noEmojiMode,
      videoController.danmakuMaxVisibleCount,
    ];

    workers.add(
      everAll(visualProperties, (_) {
        _settingsDirty = true;
        _visualSettingsRevision.value++;
        _scheduleConfigUpdate();
      }),
    );
    workers.add(
      debounce<int>(_visualSettingsRevision, (_) => _persistVisualSettings(), time: const Duration(milliseconds: 160)),
    );
    var resolvedAutoFps = dm.resolvedDanmakuFps(refreshRateMode: SettingsService.to.app.refreshRateMode);
    workers.add(
      everAll([dm.danmakuAutoFps, DisplayModeService.info, SettingsService.to.app.refreshRateModeName], (_) {
        final nextFps = dm.resolvedDanmakuFps(refreshRateMode: SettingsService.to.app.refreshRateMode);
        if (nextFps == resolvedAutoFps) return;
        resolvedAutoFps = nextFps;
        _scheduleConfigUpdate();
      }),
    );
  }

  void _openMessageActions(LiveMessage message, {required bool fromLongPress}) {
    final now = DateTime.now();
    if (fromLongPress) {
      _lastLongPressAction = now;
    } else if (_lastLongPressAction != null && now.difference(_lastLongPressAction!) < const Duration(seconds: 1)) {
      return;
    }
    final context = Get.context;
    if (context == null) return;
    controller.pause();
    unawaited(
      DanmakuMessageActions.show(
        context,
        message,
        controller: videoController.livePlayController,
      ).whenComplete(controller.resume),
    );
  }

  void _scheduleConfigUpdate() {
    if (_disposed || _configUpdateScheduled) return;
    _configUpdateScheduled = true;
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _configUpdateScheduled = false;
      if (!_disposed) videoController.updateDanmaku();
    });
    SchedulerBinding.instance.scheduleFrame();
  }

  void _persistVisualSettings() {
    if (!_settingsDirty) return;
    final dm = settingsService.danmaku;
    dm.danmakuArea.v = videoController.danmakuArea.value;
    dm.danmakuTopArea.v = videoController.danmakuTopArea.value;
    dm.danmakuBottomArea.v = videoController.danmakuBottomArea.value;
    dm.danmakuSpeed.v = videoController.danmakuSpeed.value;
    dm.danmakuFontSize.v = videoController.danmakuFontSize.value;
    dm.danmakuFontWeight.v = videoController.danmakuFontWeight.value;
    dm.danmakuFontBorder.v = videoController.danmakuFontBorder.value.toDouble();
    dm.danmakuLetterSpacing.v = videoController.danmakuLetterSpacing.value;
    dm.danmakuMassMode.v = videoController.danmakuMassMode.value;
    dm.danmakuOpacity.v = videoController.danmakuOpacity.value;
    dm.enableDanmakuStroke.v = videoController.enableDanmakuStroke.value;
    dm.danmakuFps.v = videoController.danmakuFps.value;
    dm.danmakuFontFamilyName.v = videoController.roomDanmakuFontFamily.value;
    dm.noEmojiMode.v = videoController.noEmojiMode.value;
    _settingsDirty = false;
  }

  void sendDanmaku(LiveMessage msg, bool isPlaying, bool isCompactMode) {
    // A locally composed message is a UI interaction rather than a packet from
    // the live transport. Do not silently discard it while playback is still
    // starting or briefly buffering.
    if (!isPlaying && !msg.isLocal) return;

    final originalColor = Color.fromARGB(255, msg.color.r, msg.color.g, msg.color.b);
    final localStyle = msg.isLocal ? msg.style : null;
    final settings = settingsService.danmaku;
    if (!videoController.hideDanmaku.value) {
      controller.send(
        BarrageItem(
          content: msg.message,
          type: switch (localStyle?.placement) {
            LiveMessagePlacement.top => BarrageType.topFixed,
            LiveMessagePlacement.bottom => BarrageType.bottomFixed,
            _ => BarrageType.scroll,
          },
          userId: msg.userId,
          userName: msg.userName,
          id: msg.messageId,
          textColor: originalColor,
          fontSize: localStyle?.fontSize,
          fontWeight: localStyle == null ? null : FontWeight(localStyle.fontWeight),
          fontStyle: localStyle?.italic == true ? FontStyle.italic : null,
          fontFamily: localStyle?.fontFamily,
          letterSpacing: localStyle?.letterSpacing,
          opacity: localStyle?.opacity,
          showStroke: localStyle?.showStroke,
          strokeColor: localStyle == null ? null : Color(localStyle.strokeColor),
          strokeWidth: localStyle?.strokeWidth,
          showShadow: localStyle?.showShadow,
          shadowColor: localStyle == null ? null : Color(localStyle.shadowColor),
          shadowBlur: localStyle?.shadowBlur,
          shadowOffset: localStyle == null ? null : Offset(localStyle.shadowOffset, localStyle.shadowOffset),
          fixedDuration: localStyle == null ? null : Duration(milliseconds: localStyle.fixedDurationMs),
          // A single px/s value keeps portrait, landscape and desktop motion
          // consistent. Lane collision avoidance is handled by the engine.
          baseSpeed: localStyle?.baseSpeed ?? videoController.danmakuSpeed.value,
          onTapUp: settings.enableDanmakuTapInteraction.v ? () => _openMessageActions(msg, fromLongPress: false) : null,
          onLongTapDown: settings.enableDanmakuLongPressInteraction.v
              ? () => _openMessageActions(msg, fromLongPress: true)
              : null,
        ),
      );
    }

    if (isCompactMode) {
      // The compact surface renders with the main danmaku config; messages
      // keep their original color (the old per-pip recolor setting is gone).
      pipController.send(
        BarrageItem(
          content: msg.message,
          type: switch (localStyle?.placement) {
            LiveMessagePlacement.top => BarrageType.topFixed,
            LiveMessagePlacement.bottom => BarrageType.bottomFixed,
            _ => BarrageType.scroll,
          },
          textColor: originalColor,
          fontSize: localStyle?.fontSize,
          fontWeight: localStyle == null ? null : FontWeight(localStyle.fontWeight),
          fontStyle: localStyle?.italic == true ? FontStyle.italic : null,
          fontFamily: localStyle?.fontFamily,
          letterSpacing: localStyle?.letterSpacing,
          opacity: localStyle?.opacity,
          showStroke: localStyle?.showStroke,
          strokeColor: localStyle == null ? null : Color(localStyle.strokeColor),
          strokeWidth: localStyle?.strokeWidth,
          showShadow: localStyle?.showShadow,
          shadowColor: localStyle == null ? null : Color(localStyle.shadowColor),
          shadowBlur: localStyle?.shadowBlur,
          shadowOffset: localStyle == null ? null : Offset(localStyle.shadowOffset, localStyle.shadowOffset),
          fixedDuration: localStyle == null ? null : Duration(milliseconds: localStyle.fixedDurationMs),
          baseSpeed: localStyle?.baseSpeed,
        ),
      );
    }
  }

  bool handlePointer(Offset position, {required bool longPress}) {
    final settings = settingsService.danmaku;
    final enabled = longPress ? settings.enableDanmakuLongPressInteraction.v : settings.enableDanmakuTapInteraction.v;
    if (!enabled) return false;
    return controller.triggerItemAt(position.dx, position.dy, longPress: longPress);
  }

  /// Tap-and-hold: pins the message under the pointer — it neither scrolls
  /// nor expires until [resumeHeldDanmaku]. Returns the held item, or null
  /// when nothing was hit (or tap interaction is off).
  Object? pauseDanmakuAt(Offset position) {
    final settings = settingsService.danmaku;
    if (!settings.enableDanmakuTapInteraction.v) return null;
    return controller.pauseItemAt(position.dx, position.dy);
  }

  /// Releases every message held by [pauseDanmakuAt]; they continue from
  /// where they stopped. Safe to call with nothing held.
  void resumeHeldDanmaku() {
    controller.resumeAllPaused();
    pipController.resumeAllPaused();
  }

  int get heldDanmakuCount => controller.pausedCount + pipController.pausedCount;

  void dispose() {
    _persistVisualSettings();
    _disposed = true;
    for (final worker in workers) {
      worker.dispose();
    }
    workers.clear();
    controller.clear();
    pipController.clear();
  }
}
