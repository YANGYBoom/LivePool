import 'dart:io';
import 'dart:async';

import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/logging/core_log.dart';
import 'package:livepool/core/player/presentation/pip_failure_message.dart';
import 'package:livepool/core/platform/platform_utils.dart';
import 'package:livepool/core/utils/live_quality_label.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/core/player/core/portrait_stream_support.dart';
import 'package:livepool/domains/live/domain/global_player_service.dart';
import 'package:livepool/core/player/presentation/player_ui_controller.dart';
import 'package:livepool/domains/live/presentation/playback/states/ui_state.dart';
import 'package:livepool/domains/live/presentation/playback/dialogs/play_other.dart';
import 'package:livepool/domains/live/presentation/playback/states/player_state.dart';
import 'package:livepool/core/player/presentation/danmaku/player_danmaku_actions.dart';
import 'package:livepool/core/player/presentation/danmaku/player_danmaku_surface.dart';
import 'package:livepool/core/player/presentation/danmaku/danmaku_surface_settings.dart';
import 'package:livepool/domains/live/presentation/playback/pages/danmaku_settings_page.dart';
import 'package:livepool/domains/live/presentation/playback/dialogs/known_room_link_dialog.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/live_play_controller.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/content_first_panel_layout.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/volume_control.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/layout/control_hover_region.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/video_controller.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/playback_buffering_indicator.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/playback_starting_cover.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/layout/bottom_control_surface.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/iptv_schedule_dialog.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/layout/portrait_fullscreen_interaction.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/portrait_playback_picker_dialog.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/split_region_picker.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/local_interaction/local_danmaku_style_editor.dart';

@visibleForTesting
enum TopActionLeadingSlot { back, datetime, battery }

@visibleForTesting
enum TopActionTrailingSlot { roomHistory, datetime, battery, audioOnly, cast, pip }

/// Resolves the fixed order of the fullscreen leading actions. On Android the
/// clock and battery sit beside Back; PiP moves to the opposite corner so the
/// two groups match the user's visual scanning order.
@visibleForTesting
List<TopActionLeadingSlot> resolveTopActionLeadingSlots({required bool fullscreen, required bool android}) {
  if (!fullscreen) return const <TopActionLeadingSlot>[];
  return <TopActionLeadingSlot>[
    TopActionLeadingSlot.back,
    if (android) TopActionLeadingSlot.datetime,
    if (android) TopActionLeadingSlot.battery,
  ];
}

/// Keeps the three Android playback actions identical in portrait and
/// fullscreen: headphones, casting, then picture-in-picture.
@visibleForTesting
List<TopActionTrailingSlot> resolveTopActionTrailingSlots({
  required bool fullscreen,
  required bool android,
  required bool windows,
  bool ohos = false,
}) {
  return <TopActionTrailingSlot>[
    if (fullscreen) TopActionTrailingSlot.roomHistory,
    if (fullscreen && !android) TopActionTrailingSlot.datetime,
    if (fullscreen && !android) TopActionTrailingSlot.battery,
    TopActionTrailingSlot.audioOnly,
    if (android) TopActionTrailingSlot.cast,
    if (android || windows || ohos) TopActionTrailingSlot.pip,
  ];
}

/// The full-surface gesture layer sits below the visible controller bars, but
/// platform accessibility/input bridges can still deliver a tap to that layer
/// while a control is animating. Never reinterpret a tap inside either bar as
/// an on-video danmaku interaction. This also protects the audio/cast/PiP and
/// quality/fullscreen actions from opening a danmaku action sheet instead.
@visibleForTesting
bool shouldHandleVideoSurfaceTap({
  required Offset localPosition,
  required Size surfaceSize,
  required bool controlsVisible,
  double controlBarHeight = 56,
}) {
  if (!controlsVisible || surfaceSize.height <= 0) return true;
  final guardedHeight = controlBarHeight.clamp(0.0, surfaceSize.height / 2).toDouble();
  return localPosition.dy > guardedHeight && localPosition.dy < surfaceSize.height - guardedHeight;
}

/// 控制栏锁定只在全屏展示态生效。
///
/// 锁定入口只在全屏出现；如果退出全屏后还留着 `showLocked`，顶栏底栏会一直
/// 被它压住而解锁按钮又不可见，用户看到的就是点画面永远不出控制栏。
bool effectiveControllerLocked(VideoController controller) =>
    controller.showLocked.value && GlobalPlayerService.instance.player.fullscreenUI;

/// Launcher home-gesture strip (swipe up to system desktop) at the bottom of
/// mobile screens. Android/iOS deliver the pointer to the app first and cancel
/// it once the launcher gesture is recognized, so a brightness/volume drag
/// started inside the strip always ends with a half-applied volume/brightness
/// change and no way to undo it. The strip never starts such a drag.
const double systemHomeGestureZoneHeight = 48;

/// Whether a surface-local drag start lies inside the launcher gesture strip.
@visibleForTesting
bool startsInSystemHomeGestureZone({required Offset localPosition, required Size surfaceSize}) {
  if (surfaceSize.height <= 0) return false;
  final zoneHeight = systemHomeGestureZoneHeight.clamp(0.0, surfaceSize.height / 3);
  return localPosition.dy >= surfaceSize.height - zoneHeight;
}

const double portraitFullscreenBottomBarHeight = portraitFullscreenControlsHeight;

/// The minimum a fullscreen control bar keeps clear of the top edge.
///
/// A device whose panel physically reserves the notch can report a zero top
/// inset once the status bar hides (immersive fullscreen) — the notch does not
/// go away with the status bar. This is the floor the bar falls back to in that
/// case only: the height of a phone status bar, which is what the cutout occupies
/// and what the bar cleared a moment earlier.
const double fullscreenBlindTopInset = 28;

/// The top inset a player's control bar adds, with the immersive fallback.
@visibleForTesting
double playerBarTopInset({required double viewPaddingTop, required bool portraitFullscreen}) {
  if (viewPaddingTop > 0) return viewPaddingTop;
  return portraitFullscreen ? fullscreenBlindTopInset : 0;
}

/// The system safe area a control bar adds to its own position.
///
/// The picture is full-bleed — nobody wraps it in a `SafeArea`, because that
/// would shrink the video — so every bar has to place itself. `viewPadding` is
/// the raw system inset and is deliberately used instead of `padding`: a
/// `SafeArea` anywhere above a bar *consumes* the padding, and a bar that reads
/// zero slides back under the status bar or the gesture bar. That is exactly how
/// the portrait fullscreen bar ended up under the notch.
EdgeInsets playerBarInsets(BuildContext context, {bool portraitFullscreen = false}) {
  final view = MediaQuery.viewPaddingOf(context);
  return EdgeInsets.fromLTRB(
    view.left,
    playerBarTopInset(viewPaddingTop: view.top, portraitFullscreen: portraitFullscreen),
    view.right,
    view.bottom,
  );
}

@visibleForTesting
String fullscreenActionLabelKey(bool expanded) => expanded ? 'exit_fullscreen' : 'enter_fullscreen';

@visibleForTesting
String playerWindowActionLabelKey(bool expanded) => expanded ? 'collapse_player_window' : 'expand_player_window';

@visibleForTesting
double resolveBottomActionBarHeight(VideoMode screenMode, {double regularHeight = 56}) {
  return screenMode == VideoMode.portraitFullscreen ? portraitFullscreenBottomBarHeight : regularHeight;
}

/// 控制条顶栏要不要印房间标题。
///
/// 判据只有一条：**这个模式下视频下面还有没有信息块**。普通播放页
/// （[VideoMode.normal]）的视频下面挂着 `LivePlayRoomInfo`，它已经把标题以
/// 大字印了一遍；顶栏再印一次，同一句话就在同一屏出现两遍，用户只会以为
/// 界面坏了。
///
/// 其余模式都是「视频独占屏幕」—— 窗口全屏、系统全屏、竖屏全屏都没有信息块，
/// 这时顶栏是标题的唯一落点，必须留着，否则全屏进去就不知道在看谁的房间。
@visibleForTesting
bool shouldShowRoomTitleInTopBar(VideoMode screenMode) => screenMode != VideoMode.normal;

class VideoControllerPanel extends StatefulWidget {
  final VideoController controller;

  const VideoControllerPanel({super.key, required this.controller});

  @override
  State<StatefulWidget> createState() => _VideoControllerPanelState();
}

class _VideoControllerPanelState extends State<VideoControllerPanel> {
  static const barHeight = 56.0;

  /// 手指/鼠标抬起时允许的最大位移，超过就按拖动（亮度/音量）处理。
  static const double _tapSlop = 12;

  int? _surfacePointer;
  Offset? _surfacePointerDown;
  int _activePointers = 0;
  bool _surfacePointerMoved = false;
  bool _longPressTriggered = false;
  double _surfaceControlBarHeight = barHeight;

  VideoController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      controller.enableController();
    });
  }

  @override
  void didUpdateWidget(covariant VideoControllerPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextController = widget.controller;
    if (!identical(oldWidget.controller, nextController)) {
      // 换清晰度/切线路/刷新会重建 VideoController。面板 State 被复用，
      // initState 不会重跑；这里要替新控制器重新亮起控制栏并起算自动隐藏，
      // 否则新控制器没有宽限期和隐藏定时器，第一次点屏幕会直接把控制栏收起。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !identical(nextController, widget.controller)) return;
        nextController.enableController();
      });
    }
  }

  void _onSurfacePointerDown(PointerDownEvent event) {
    _activePointers++;
    if (_activePointers == 1) {
      _surfacePointer = event.pointer;
      _surfacePointerDown = event.position;
      _surfacePointerMoved = false;
      _longPressTriggered = false;
    } else {
      // 多指手势（缩放/双指操作）不按点击处理。
      _surfacePointer = null;
      _surfacePointerDown = null;
    }
  }

  void _onSurfacePointerMove(PointerMoveEvent event) {
    if (event.pointer != _surfacePointer) return;
    final down = _surfacePointerDown;
    if (down != null && (event.position - down).distance > _tapSlop) {
      _surfacePointerMoved = true;
    }
  }

  void _onSurfacePointerUp(PointerUpEvent event) {
    if (_activePointers > 0) _activePointers--;
    if (event.pointer != _surfacePointer) return;
    final down = _surfacePointerDown;
    _surfacePointer = null;
    _surfacePointerDown = null;
    if (down == null || _longPressTriggered || _surfacePointerMoved) return;
    final moved = (event.position - down).distance;
    if (moved > _tapSlop) return;
    _handleSurfaceTap(event.position);
  }

  void _handleSurfaceTap(Offset globalPosition) {
    Offset? localPosition;
    final renderObject = context.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize) {
      localPosition = renderObject.globalToLocal(globalPosition);
    }
    final controlsVisible = controller.showController.value;
    if (localPosition != null &&
        !shouldHandleVideoSurfaceTap(
          localPosition: localPosition,
          surfaceSize: context.size ?? Size.zero,
          controlsVisible: controlsVisible,
          controlBarHeight: _surfaceControlBarHeight,
        )) {
      controller.enableController();
      return;
    }
    if (controller.handleDanmakuPointer(globalPosition, longPress: false)) {
      return;
    }
    if (effectiveControllerLocked(controller)) {
      controller.enableController();
      return;
    }
    final player = GlobalPlayerService.instance.player;
    if (PlatformUtils.isMobile && player.isTransportPlaying) {
      // 点击立刻切换显示/隐藏，不依赖上层 Tap 识别器（它会被双击识别
      // 延迟 300ms，也会和内层亮度/音量拖动竞争失败而收不到回调）。
      controller.toggleController();
      return;
    }
    controller.enableController();
    if (!player.isTransportPlaying) {
      player.togglePlayPause();
    }
  }

  void _onSurfacePointerCancel(PointerCancelEvent event) {
    if (_activePointers > 0) _activePointers--;
    if (event.pointer == _surfacePointer) {
      _surfacePointer = null;
      _surfacePointerDown = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: Focus(
        autofocus: true,
        child: Obx(() {
          final double currentVolume = controller.currentVolume.value;
          final int percentage = (currentVolume * 100).round();
          final screenMode = controller.livePlayController.state.value.ui.screenMode;
          final bottomBarHeight = resolveBottomActionBarHeight(screenMode, regularHeight: barHeight);
          _surfaceControlBarHeight = bottomBarHeight;

          final IconData iconData = currentVolume <= 0
              ? Icons.volume_mute
              : currentVolume < 0.5
              ? Icons.volume_down
              : Icons.volume_up;

          return MouseRegion(
            onHover: (_) => controller.onMouseHoverPlayer(),
            onExit: (_) => controller.onMouseExitPlayer(),
            cursor: !controller.showController.value ? SystemMouseCursors.none : SystemMouseCursors.basic,
            child: Stack(
              children: [
                Container(
                  color: Colors.transparent,
                  alignment: Alignment.center,
                  child: AnimatedOpacity(
                    opacity: controller.showVolume.value ? 0.8 : 0.0,
                    duration: const Duration(milliseconds: 300),
                    child: Card(
                      color: Colors.black,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(iconData, color: Colors.white),
                            Padding(
                              padding: const EdgeInsets.only(left: 8, right: 8),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: SizedBox(
                                  width: 100,
                                  height: 20,
                                  child: LinearProgressIndicator(
                                    value: currentVolume,
                                    backgroundColor: Colors.white38,
                                    valueColor: const AlwaysStoppedAnimation(Colors.white),
                                  ),
                                ),
                              ),
                            ),
                            Text(
                              "$percentage%",
                              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Obx(() {
                  final manager = GlobalPlayerService.instance.player;
                  final hideForPortrait = PortraitDanmakuPolicy.hidesDanmaku(
                    isVerticalVideo: manager.isVerticalVideo.value,
                    mode: SettingsService.to.player.portraitDanmakuMode,
                  );
                  return Offstage(
                    offstage: controller.hideDanmaku.value || hideForPortrait,
                    child: PlayerDanmakuSurface(
                      key: controller.danmuKey,
                      controller: controller.danmakuController,
                      settings: controller,
                      isVerticalVideo: manager.isVerticalVideo.value,
                    ),
                  );
                }),
                // 缓冲/起播等待时的中心转圈。放在手势层之下，点屏幕仍然
                // 能叫出控制栏；放在弹幕之上，卡住时这圈是最需要被看见的。
                if (!controller.audioOnlyState.value) const PlaybackBufferingIndicator(),
                // 起播遮挡：播放器开流后必然先欠载一次再恢复，那几秒不要
                // 让用户看到"播一下冻住"，用封面 + 转圈盖到真正播稳为止。
                if (!controller.audioOnlyState.value) PlaybackStartingCover(room: controller.room),
                Listener(
                  onPointerDown: _onSurfacePointerDown,
                  onPointerMove: _onSurfacePointerMove,
                  onPointerUp: _onSurfacePointerUp,
                  onPointerCancel: _onSurfacePointerCancel,
                  child: GestureDetector(
                    // Opaque on purpose: this detector is what keeps drag,
                    // long-press and double-tap gestures working over the
                    // video; single-tap show/hide is handled by the pointer
                    // listener above so it fires immediately instead of being
                    // held until the double-tap timeout expires.
                    behavior: HitTestBehavior.opaque,
                    onLongPressStart: (details) {
                      _longPressTriggered = true;
                      if (!shouldHandleVideoSurfaceTap(
                        localPosition: details.localPosition,
                        surfaceSize: context.size ?? Size.zero,
                        controlsVisible: controller.showController.value,
                        controlBarHeight: bottomBarHeight,
                      )) {
                        controller.enableController();
                        return;
                      }
                      // Tap-and-hold pins the barrage under the finger; the
                      // message-actions menu opens as before, and releasing
                      // (with the menu closed) resumes the held message.
                      controller.pauseDanmakuAt(details.globalPosition);
                      final handled = controller.handleDanmakuPointer(details.globalPosition, longPress: true);
                      // 长按空白处（没有点到弹幕）也要把控制栏叫出来；以前这里
                      // 什么都不做，手指按久一点就被识别成长按，点屏幕彻底没反应。
                      if (!handled) controller.enableController();
                    },
                    onLongPressEnd: (_) => controller.resumeHeldDanmaku(),
                    onLongPressCancel: () => controller.resumeHeldDanmaku(),
                    onDoubleTap: () {
                      if (!effectiveControllerLocked(controller)) {
                        GlobalPlayerService.instance.player.isWindowFullscreen.value
                            ? controller.toggleWindowFullScreen()
                            : controller.toggleFullScreenFromGesture();
                      }
                    },
                    child: PlayerGestureLayer(
                      controller: controller,
                      // The portrait-panel restore swipe owns the vertical drag
                      // while that transition is available; one drag must not
                      // mean both "restore the panel" and "change brightness".
                      enabled: screenMode != VideoMode.portraitFullscreen,
                    ),
                  ),
                ),
                LockButton(controller: controller),
                const PortraitStreamDiagnosticsBadge(),
                TopActionBar(
                  controller: controller,
                  barHeight: barHeight,
                  // A portrait fullscreen owns the whole screen, so its top bar is
                  // the one that has to clear the notch on its own.
                  portraitFullscreen: screenMode == VideoMode.portraitFullscreen,
                  // 普通播放页的视频下面已经有信息块在印标题（大字 + 简介）。
                  // 控制条顶栏再印一遍，同一句话就在同一屏上出现两次 —— 用户
                  // 只会以为界面坏了。全屏/窗口全屏/竖屏全屏时信息块不存在
                  // （视频独占屏幕），那时顶栏是唯一的标题来源，必须留着。
                  showRoomTitle: shouldShowRoomTitleInTopBar(screenMode),
                ),
                BottomActionBar(
                  controller: controller,
                  barHeight: bottomBarHeight,
                  portraitFullscreen: screenMode == VideoMode.portraitFullscreen,
                ),
              ],
            ),
          );
        }),
      ),
    );
  }
}

class ErrorWidget extends StatelessWidget {
  const ErrorWidget({super.key, required this.controller});

  final VideoController controller;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: Text(i18n("play_video_failed"), style: AppTextStyles.t14.copyWith(color: Colors.white)),
          ),
          ElevatedButton(
            onPressed: () => controller.refresh(),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.white.withValues(alpha: 0.2)),
            child: Text(i18n("retry"), style: AppTextStyles.t15.copyWith(color: Colors.white)),
          ),
        ],
      ),
    );
  }
}

// Top action bar widgets
class TopActionBar extends StatelessWidget {
  const TopActionBar({
    super.key,
    required this.controller,
    required this.barHeight,
    this.portraitFullscreen = false,
    this.showRoomTitle = true,
  });

  final VideoController controller;
  final double barHeight;

  /// Whether this bar is the whole screen's top chrome, which is what makes the
  /// immersive-notch fallback apply.
  final bool portraitFullscreen;

  /// Whether to print the room title in this bar.
  ///
  /// The normal (windowed) room page already renders the title in the info
  /// block right under the video, so printing it here as well puts the same
  /// sentence on screen twice. Every other mode — window fullscreen, system
  /// fullscreen, portrait fullscreen — has no info block, and there this bar is
  /// the only place the title exists. Defaults to `true` so any caller that
  /// does not opt in keeps the old behaviour.
  final bool showRoomTitle;

  @override
  Widget build(BuildContext context) {
    // The picture fills the panel; only this bar has to stay out of the notch.
    // The inset is the raw system one, so this works whether the bar is over a
    // windowed video or a portrait fullscreen that owns the whole screen.
    final padding = playerBarInsets(context, portraitFullscreen: portraitFullscreen);
    return Obx(
      () => AnimatedPositioned(
        top: controller.showController.value && !effectiveControllerLocked(controller) ? 0 : -(barHeight + padding.top),
        left: 0,
        right: 0,
        height: barHeight + padding.top,
        duration: const Duration(milliseconds: 300),
        child: ControlHoverRegion(
          enabled: controller.showController.value && !effectiveControllerLocked(controller),
          onEnter: controller.onMouseEnterController,
          onExit: controller.onMouseExitController,
          child: Container(
            height: barHeight + padding.top,
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [Colors.transparent, Colors.black45],
              ),
            ),
            child: Padding(
              padding: EdgeInsets.only(top: padding.top, left: 8 + padding.left, right: 8 + padding.right),
              child: SizedBox(
                height: barHeight,
                child: Row(
                  children: [
                    for (final slot in resolveTopActionLeadingSlots(
                      fullscreen: GlobalPlayerService.instance.player.fullscreenUI,
                      android: PlatformUtils.isAndroid,
                    ))
                      switch (slot) {
                        TopActionLeadingSlot.back => BackButton(controller: controller),
                        TopActionLeadingSlot.datetime => const DatetimeInfo(key: ValueKey('fullscreen-leading-time')),
                        TopActionLeadingSlot.battery => BatteryInfo(
                          key: const ValueKey('fullscreen-leading-battery'),
                          controller: controller,
                        ),
                      },

                    // 标题不显示时不要留一个空 Expanded：那会把右侧的按钮
                    // 全部推到最右边，顶栏看起来像坏了。改成 Spacer，语义是
                    // 「中间的弹性空白」，宽度上和原来的 Expanded 一致。
                    if (showRoomTitle)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _liveRoomTitle(controller.room),
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyles.t16.copyWith(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                              if (_liveProgramme(controller.room) case final programme?) ...[
                                const SizedBox(height: 2),
                                Text(
                                  "${i18n('now_playing')}: $programme",
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.85),
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      )
                    else
                      const Spacer(),

                    if (Sites.supportsIptv && controller.room.platform == Sites.iptvSite)
                      IconButton(
                        icon: const Icon(Icons.assignment_outlined),
                        tooltip: i18n('view_schedule'),
                        visualDensity: VisualDensity.standard,
                        constraints: const BoxConstraints(
                          minWidth: kMinInteractiveDimension,
                          minHeight: kMinInteractiveDimension,
                        ),
                        color: Colors.white,
                        onPressed: () => _showSchedule(context),
                      ),

                    for (final slot in resolveTopActionTrailingSlots(
                      fullscreen: GlobalPlayerService.instance.player.fullscreenUI,
                      android: PlatformUtils.isAndroid,
                      windows: PlatformUtils.isWindows,
                      ohos: PlatformUtils.isOhos,
                    ))
                      switch (slot) {
                        TopActionTrailingSlot.roomHistory => IconButton(
                          key: const ValueKey('fullscreen-room-history'),
                          icon: const Icon(Icons.swap_horiz_outlined),
                          tooltip: i18n('switch_live_room'),
                          visualDensity: VisualDensity.standard,
                          constraints: const BoxConstraints(
                            minWidth: kMinInteractiveDimension,
                            minHeight: kMinInteractiveDimension,
                          ),
                          color: Colors.white,
                          onPressed: () {
                            unawaited(
                              showDialog<void>(
                                context: context,
                                builder: (_) => PlayOther(controller: controller.livePlayController),
                              ),
                            );
                          },
                          style: IconButton.styleFrom(backgroundColor: Colors.black26),
                        ),
                        TopActionTrailingSlot.datetime => const DatetimeInfo(),
                        TopActionTrailingSlot.battery => BatteryInfo(controller: controller),
                        TopActionTrailingSlot.audioOnly => AudioOnlyButton(
                          key: const ValueKey('playback-action-audio-only'),
                          controller: controller,
                        ),
                        TopActionTrailingSlot.cast => CastButton(
                          key: const ValueKey('playback-action-cast'),
                          controller: controller,
                        ),
                        TopActionTrailingSlot.pip => PIPButton(
                          key: GlobalPlayerService.instance.player.fullscreenUI
                              ? const ValueKey('fullscreen-pip-shortcut')
                              : const ValueKey('playback-action-pip'),
                          controller: controller,
                        ),
                      },
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showSchedule(BuildContext context) async {
    if (controller.isMenuOpen.value) return;
    controller.isMenuOpen.value = true;
    controller.stopHideController();
    try {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          contentPadding: EdgeInsets.zero,
          content: IptvScheduleDialogContent(controller: controller),
        ),
      );
    } finally {
      if (controller.status != PlayerStatus.disposed) {
        controller.isMenuOpen.value = false;
        controller.enableController();
      }
    }
  }
}

class DatetimeInfo extends StatefulWidget {
  const DatetimeInfo({super.key});

  @override
  State<DatetimeInfo> createState() => _DatetimeInfoState();
}

class _DatetimeInfoState extends State<DatetimeInfo> {
  DateTime dateTime = DateTime.now();
  Timer? refreshDateTimer;

  @override
  void initState() {
    super.initState();
    refreshDateTimer = Timer.periodic(const Duration(seconds: 10), (timer) {
      setState(() => dateTime = DateTime.now());
    });
  }

  @override
  void dispose() {
    refreshDateTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // get system time and format
    var hour = dateTime.hour.toString();
    if (hour.length < 2) hour = '0$hour';
    var minute = dateTime.minute.toString();
    if (minute.length < 2) minute = '0$minute';

    return Container(
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
      child: Text(
        '$hour:$minute',
        style: const TextStyle(color: Colors.white, decoration: TextDecoration.none),
      ),
    );
  }
}

class BatteryInfo extends StatefulWidget {
  const BatteryInfo({super.key, required this.controller});

  final VideoController controller;

  @override
  State<BatteryInfo> createState() => _BatteryInfoState();
}

class _BatteryInfoState extends State<BatteryInfo> {
  @override
  void initState() {
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: Alignment.center,
      padding: const EdgeInsets.all(12),
      child: Container(
        width: 35,
        height: 15,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.4),
          border: Border.all(color: Colors.white),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Center(
          child: Obx(
            () => Text(
              '${widget.controller.batteryLevel.value}',
              style: const TextStyle(color: Colors.white, fontSize: 9, decoration: TextDecoration.none),
            ),
          ),
        ),
      ),
    );
  }
}

class BackButton extends StatelessWidget {
  const BackButton({super.key, required this.controller});

  final VideoController controller;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: i18n('exit_fullscreen'),
      onPressed: () => GlobalPlayerService.instance.player.isWindowFullscreen.value
          ? controller.toggleWindowFullScreen()
          : controller.toggleFullScreen(),
      constraints: const BoxConstraints(minWidth: kMinInteractiveDimension, minHeight: kMinInteractiveDimension),
      icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
    );
  }
}

class PIPButton extends StatelessWidget {
  const PIPButton({super.key, required this.controller});

  final VideoController controller;

  @override
  Widget build(BuildContext context) {
    final service = GlobalPlayerService.instance;
    if (!service.initialized) {
      return IconButton(
        tooltip: i18n('float_window_play'),
        visualDensity: VisualDensity.standard,
        constraints: const BoxConstraints(minWidth: kMinInteractiveDimension, minHeight: kMinInteractiveDimension),
        color: Colors.white,
        onPressed: null,
        icon: const Icon(CustomIcons.float_window),
      );
    }
    final manager = service.player;
    return Obx(() {
      return IconButton(
        tooltip: i18n('float_window_play'),
        visualDensity: VisualDensity.standard,
        constraints: const BoxConstraints(minWidth: kMinInteractiveDimension, minHeight: kMinInteractiveDimension),
        color: Colors.white,
        onPressed: manager.isPipPreparing.value
            ? null
            : () async {
                try {
                  await controller.livePlayController.enterPipPresentation();
                } catch (error, stackTrace) {
                  CoreLog.e('pip: live room enter failed: $error', stackTrace);
                  ToastUtil.show(i18n(pipFailureMessageKey(error)));
                }
              },
        icon: const Icon(CustomIcons.float_window),
      );
    });
  }
}

class PortraitOrientationButton extends StatelessWidget {
  const PortraitOrientationButton({super.key, required this.controller});

  final VideoController controller;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final settings = SettingsService.to.player;
      // 必须读一个 Rx：`portraitOverrideForRoom` 是普通方法，内部碰的都不是
      // Rx，闭包会因此空读并抛 "improper use of a GetX"，整页变红。
      // 读覆盖表的长度而不是随便挑个无关 Rx —— 订阅要和显示内容对齐。
      settings.portraitRoomOverrides.length;
      final selected = settings.portraitOverrideForRoom(controller.room);
      final icon = switch (selected) {
        PortraitOrientationOverride.automatic => Icons.screen_rotation_alt_rounded,
        PortraitOrientationOverride.portrait => Icons.stay_current_portrait_rounded,
        PortraitOrientationOverride.landscape => Icons.stay_current_landscape_rounded,
      };
      return IconButton(
        key: const ValueKey('portrait-orientation-override'),
        tooltip: i18n('portrait_room_override'),
        visualDensity: VisualDensity.standard,
        constraints: const BoxConstraints(minWidth: kMinInteractiveDimension, minHeight: kMinInteractiveDimension),
        color: selected == PortraitOrientationOverride.automatic ? Colors.white : const Color(0xFFFFD166),
        onPressed: () => _showPicker(context, selected),
        icon: Icon(icon, size: 21),
      );
    });
  }

  Future<void> _showPicker(BuildContext context, PortraitOrientationOverride selected) async {
    controller.isMenuOpen.value = true;
    controller.stopHideController();
    try {
      final settings = SettingsService.to.player;
      final result = await showDialog<PortraitOrientationPickerResult>(
        context: context,
        builder: (dialogContext) =>
            PortraitOrientationPickerDialog(selected: selected, remember: settings.rememberPortraitRoomOverride.v),
      );
      if (result != null) {
        settings.rememberPortraitRoomOverride.v = result.remember;
        settings.setPortraitOverrideForRoom(controller.room, result.orientation, remember: result.remember);
        GlobalPlayerService.instance.player.refreshPortraitPresentationPolicy();
      }
    } finally {
      if (controller.status != PlayerStatus.disposed) {
        controller.isMenuOpen.value = false;
        controller.enableController();
      }
    }
  }
}

/// A portrait-fullscreen-only display selector. Keeping it beside the existing
/// orientation override makes the distinction explicit: one decides what the
/// source is, while this control decides how a confirmed portrait source uses
/// the remaining phone surface.
class PortraitFullscreenDisplayModeButton extends StatelessWidget {
  const PortraitFullscreenDisplayModeButton({super.key, required this.controller});

  final VideoController controller;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final manager = GlobalPlayerService.instance.player;
      final screenMode = controller.livePlayController.state.value.ui.screenMode;
      if (screenMode != VideoMode.portraitFullscreen || !manager.isVerticalVideo.value) {
        return const SizedBox.shrink();
      }
      final selected = SettingsService.to.player.portraitFullscreenDisplayMode;
      return IconButton(
        key: const ValueKey('portrait-fullscreen-display-mode'),
        tooltip: i18n('portrait_fullscreen_display_mode'),
        visualDensity: VisualDensity.standard,
        constraints: const BoxConstraints(minWidth: kMinInteractiveDimension, minHeight: kMinInteractiveDimension),
        color: selected == PortraitFullscreenDisplayMode.ambient ? Colors.white : const Color(0xFFFFD166),
        onPressed: () => _showPicker(context, selected),
        icon: Icon(portraitFullscreenDisplayModeIcon(selected), size: 21),
      );
    });
  }

  Future<void> _showPicker(BuildContext context, PortraitFullscreenDisplayMode selected) async {
    controller.isMenuOpen.value = true;
    controller.stopHideController();
    try {
      final value = await showDialog<PortraitFullscreenDisplayMode>(
        context: context,
        builder: (dialogContext) => PortraitFullscreenDisplayModePickerDialog(selected: selected),
      );
      if (value != null) {
        SettingsService.to.player.portraitFullscreenDisplayModeName.v = value.name;
      }
    } finally {
      if (controller.status != PlayerStatus.disposed) {
        controller.isMenuOpen.value = false;
        controller.enableController();
      }
    }
  }
}

class PortraitStreamDiagnosticsBadge extends StatelessWidget {
  const PortraitStreamDiagnosticsBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final settings = SettingsService.to.player;
      if (!settings.showPortraitDiagnostics.v) return const SizedBox.shrink();
      final manager = GlobalPlayerService.instance.player;
      final geometry = manager.videoGeometry;
      final roomOverride = settings.portraitOverrideForRoom(manager.currentFloatRoom);
      final orientation = manager.effectiveVideoOrientation;
      final pending = geometry.candidateOrientation != geometry.orientation;
      final ratio = geometry.hasValidDimensions ? geometry.aspectRatio.toStringAsFixed(3) : '--';
      final effectiveRatio = geometry.hasValidDimensions ? geometry.effectiveAspectRatio.toStringAsFixed(3) : '--';
      final evidence = geometry.evidence.name;
      final state = pending ? '${_orientationLabel(geometry.candidateOrientation)}…' : _orientationLabel(orientation);
      final observedAt = geometry.observedAt;
      final observedTime = observedAt == null
          ? '--:--:--'
          : '${observedAt.hour.toString().padLeft(2, '0')}:'
                '${observedAt.minute.toString().padLeft(2, '0')}:'
                '${observedAt.second.toString().padLeft(2, '0')}';
      return Positioned(
        key: const ValueKey('portrait-stream-diagnostics'),
        top: 62,
        left: 12,
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              child: Text(
                '${geometry.width > 0 ? geometry.width : '--'}×${geometry.height > 0 ? geometry.height : '--'}  '
                '$ratio→$effectiveRatio  $state  ${_overrideLabel(roomOverride)}\n'
                '$evidence  C${(geometry.confidence * 100).round()}%  S${geometry.stableSampleCount}  $observedTime',
                style: const TextStyle(color: Colors.white, fontSize: 11, decoration: TextDecoration.none),
              ),
            ),
          ),
        ),
      );
    });
  }
}

String _orientationLabel(VideoSourceOrientation value) => switch (value) {
  VideoSourceOrientation.portrait => i18n('portrait_orientation_portrait'),
  VideoSourceOrientation.landscape => i18n('portrait_orientation_landscape'),
  VideoSourceOrientation.square => i18n('portrait_orientation_square'),
  VideoSourceOrientation.unknown => i18n('portrait_orientation_unknown'),
};

String _overrideLabel(PortraitOrientationOverride value) => switch (value) {
  PortraitOrientationOverride.automatic => i18n('portrait_override_auto'),
  PortraitOrientationOverride.portrait => i18n('portrait_override_portrait'),
  PortraitOrientationOverride.landscape => i18n('portrait_override_landscape'),
};

class LockButton extends StatelessWidget {
  const LockButton({super.key, required this.controller});

  final VideoController controller;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final fullscreen = GlobalPlayerService.instance.player.fullscreenUI;
      return AnimatedOpacity(
        opacity: (fullscreen && controller.showController.value) ? 0.9 : 0.0,
        duration: const Duration(milliseconds: 300),
        child: Align(
          alignment: Alignment.centerRight,
          child: AbsorbPointer(
            absorbing: !controller.showController.value || !fullscreen,
            child: Container(
              margin: const EdgeInsets.only(right: 20.0),
              child: IconButton(
                tooltip: i18n(controller.showLocked.value ? 'unlock_player_controls' : 'lock_player_controls'),
                onPressed: controller.showLocked.toggle,
                icon: Icon(controller.showLocked.value ? Icons.lock_rounded : Icons.lock_open_rounded, size: 28),
                color: Colors.white,
                style: IconButton.styleFrom(
                  backgroundColor: Colors.black38,
                  shape: const StadiumBorder(),
                  minimumSize: const Size(50, 50),
                ),
              ),
            ),
          ),
        ),
      );
    });
  }
}

/// Compact fullscreen entry for quality and CDN-line selection. Both controls
/// live in one landscape panel, avoiding two narrow menus competing for the
/// bottom-right safe area.
class FullscreenStreamSelectorButton extends StatelessWidget {
  const FullscreenStreamSelectorButton({super.key, required this.controller, this.compact = false});

  final VideoController controller;
  final bool compact;

  Future<void> _showSelector(BuildContext context) async {
    final layout = resolveContentFirstPanelLayout(MediaQuery.sizeOf(context), ContentFirstPanelKind.streamSelector);
    controller.isMenuOpen.value = true;
    controller.stopHideController();
    try {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => Obx(() {
          final live = controller.livePlayController;
          final state = live.state.value.player;
          final switching = live.playerController.isStreamSwitching.value;
          final textTheme = Theme.of(dialogContext).textTheme;
          final textMetrics = resolveStreamSelectorTextMetrics(
            textScaler: MediaQuery.textScalerOf(dialogContext),
            dialogTitleFontSize: textTheme.titleSmall?.fontSize ?? 14,
            dialogTitleLineHeight: textTheme.titleSmall?.height ?? 1.25,
            paneTitleFontSize: textTheme.labelLarge?.fontSize ?? 14,
            paneTitleLineHeight: textTheme.labelLarge?.height ?? 1.25,
            itemFontSize: textTheme.bodyMedium?.fontSize ?? 14,
            itemLineHeight: textTheme.bodyMedium?.height ?? 1.25,
          );
          final panelLayout = resolveStreamSelectorPanelLayout(
            maximumDialogSize: layout.size,
            qualityCount: state.qualites.length,
            lineCount: state.lineCount,
            splitContent: layout.splitContent,
            textMetrics: textMetrics,
          );
          final qualityPane = StreamChoicePane(
            key: const ValueKey('stream-quality-pane'),
            icon: Icons.high_quality_rounded,
            title: i18n('select_quality'),
            itemCount: state.qualites.length,
            selectedIndex: state.currentQuality,
            labelBuilder: (index) => state.qualites[index].quality,
            textMetrics: textMetrics,
            onSelected: switching
                ? null
                : (index) async {
                    await live.setResolution(ReloadDataType.changeQuality, index, state.currentLineIndex);
                  },
          );
          final linePane = StreamChoicePane(
            key: const ValueKey('stream-line-pane'),
            icon: Icons.alt_route_rounded,
            title: i18n('select_line'),
            itemCount: state.lineCount,
            selectedIndex: state.currentLineIndex,
            labelBuilder: (index) => i18n('toolbox_line', args: {'index': (index + 1).toString()}),
            textMetrics: textMetrics,
            onSelected: switching
                ? null
                : (index) async {
                    await live.setResolution(ReloadDataType.changeLine, state.currentQuality, index);
                  },
          );

          return Dialog(
            key: const ValueKey('fullscreen-stream-selector-panel'),
            alignment: Alignment.centerRight,
            insetPadding: layout.insetPadding,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              width: layout.size.width,
              height: panelLayout.dialogHeight,
              child: Column(
                children: [
                  SizedBox(
                    height: textMetrics.dialogTitleRowHeight,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 9, right: 1),
                      child: Row(
                        children: [
                          Icon(Icons.tune_rounded, size: 17, color: Theme.of(dialogContext).colorScheme.primary),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              i18n('fullscreen_stream_settings'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(dialogContext).textTheme.titleSmall,
                            ),
                          ),
                          IconButton(
                            key: const ValueKey('fullscreen-stream-selector-close'),
                            tooltip: i18n('close'),
                            visualDensity: VisualDensity.standard,
                            constraints: const BoxConstraints.tightFor(
                              width: contentFirstPanelHeaderActionExtent,
                              height: contentFirstPanelHeaderActionExtent,
                            ),
                            padding: EdgeInsets.zero,
                            onPressed: () => Navigator.pop(dialogContext),
                            icon: const Icon(Icons.close_rounded, size: 19),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: Stack(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(6),
                          child: panelLayout.splitContent
                              ? Row(
                                  children: [
                                    Expanded(
                                      child: SizedBox(height: panelLayout.qualityHeight, child: qualityPane),
                                    ),
                                    SizedBox(width: panelLayout.gap),
                                    Expanded(
                                      child: SizedBox(height: panelLayout.lineHeight, child: linePane),
                                    ),
                                  ],
                                )
                              : Column(
                                  children: [
                                    SizedBox(
                                      key: const ValueKey('stream-quality-content-sized-slot'),
                                      height: panelLayout.qualityHeight,
                                      child: qualityPane,
                                    ),
                                    SizedBox(height: panelLayout.gap),
                                    SizedBox(height: panelLayout.lineHeight, child: linePane),
                                  ],
                                ),
                        ),
                        if (switching)
                          const Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            child: LinearProgressIndicator(
                              key: ValueKey('fullscreen-stream-switch-progress'),
                              minHeight: 3,
                              backgroundColor: Colors.transparent,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
      );
    } finally {
      if (controller.status != PlayerStatus.disposed) {
        controller.isMenuOpen.value = false;
        controller.enableController();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final live = controller.livePlayController;
      final state = live.state.value.player;
      if (!live.state.value.room.success || state.qualites.isEmpty || !state.hasPlaybackSource) {
        return const SizedBox.shrink();
      }
      final switching = live.playerController.isStreamSwitching.value;
      final label =
          '${state.qualitySafe.playbackLabel} · ${i18n('toolbox_line', args: {'index': '${state.currentLineIndex + 1}'})}';
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Material(
          key: const ValueKey('fullscreen-stream-selector'),
          color: Colors.white.withValues(alpha: .13),
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: switching ? null : () => unawaited(_showSelector(context)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 11),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    switching
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.tune_rounded, size: 17, color: Colors.white),
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: compact ? 90 : 150),
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.t13.copyWith(color: Colors.white, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    });
  }
}

class StreamChoicePane extends StatelessWidget {
  const StreamChoicePane({
    super.key,
    required this.icon,
    required this.title,
    required this.itemCount,
    required this.selectedIndex,
    required this.labelBuilder,
    required this.textMetrics,
    required this.onSelected,
  });

  final IconData icon;
  final String title;
  final int itemCount;
  final int selectedIndex;
  final String Function(int index) labelBuilder;
  final StreamSelectorTextMetrics textMetrics;
  final Future<void> Function(int index)? onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: .55)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
        child: Column(
          children: [
            SizedBox(
              height: textMetrics.paneHeaderHeight,
              child: Row(
                children: [
                  Icon(icon, size: 16, color: colors.primary),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 4),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final columns = resolveStreamChoiceColumns(constraints.maxWidth, itemCount: itemCount);
                  return GridView.builder(
                    primary: false,
                    padding: EdgeInsets.zero,
                    physics: const LivePoolScrollPhysics(),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisExtent: textMetrics.itemHeight,
                      mainAxisSpacing: 5,
                      crossAxisSpacing: 5,
                    ),
                    itemCount: itemCount,
                    itemBuilder: (context, index) {
                      final selected = selectedIndex == index;
                      return Material(
                        key: ValueKey('stream-choice-$index'),
                        color: selected
                            ? colors.primaryContainer.withValues(alpha: .78)
                            : colors.surfaceContainerHighest,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                          side: BorderSide(
                            color: selected
                                ? colors.primary.withValues(alpha: .62)
                                : colors.outlineVariant.withValues(alpha: .2),
                            width: selected ? 1.2 : 1,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: onSelected == null || selected ? null : () => unawaited(onSelected!(index)),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 5),
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                Padding(
                                  padding: EdgeInsets.symmetric(horizontal: selected ? 18 : 2),
                                  child: Text(
                                    labelBuilder(index),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: Theme.of(context).textTheme.bodyMedium
                                        ?.copyWith(fontWeight: selected ? FontWeight.w800 : FontWeight.w600),
                                  ),
                                ),
                                if (selected)
                                  Positioned(
                                    right: 1,
                                    child: Icon(Icons.check_circle_rounded, size: 16, color: colors.primary),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// Bottom action bar widgets
class BottomActionBar extends StatelessWidget {
  const BottomActionBar({
    super.key,
    required this.controller,
    required this.barHeight,
    required this.portraitFullscreen,
  });

  final VideoController controller;
  final double barHeight;
  // Keep the layout and its height from the same parent mode snapshot.
  final bool portraitFullscreen;

  @override
  Widget build(BuildContext context) {
    // Same rule as the top bar, at the other edge: the picture stays full-bleed
    // and this bar adds the raw system inset itself so it clears the gesture bar
    // (and a sideways cutout) instead of sitting under them.
    final padding = playerBarInsets(context);
    return Obx(() {
      bool shouldShow =
          (controller.showController.value || controller.isMenuOpen.value) && !effectiveControllerLocked(controller);
      return BottomControlSurface(
        visible: shouldShow,
        height: barHeight,
        child: ControlHoverRegion(
          enabled: shouldShow,
          onEnter: controller.onMouseEnterController,
          onExit: controller.onMouseExitController,
          child: PortraitFullscreenRestoreGestureRegion(
            enabled: portraitFullscreen,
            onRestore: () => unawaited(controller.exitPortraitFullScreen()),
            child: Container(
              height: barHeight,
              alignment: Alignment.bottomLeft,
              padding: EdgeInsets.fromLTRB(8 + padding.left, 0, 8 + padding.right, padding.bottom),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Colors.black45],
                ),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final fullscreen = GlobalPlayerService.instance.player.fullscreenUI;
                  if (portraitFullscreen) {
                    return _buildPortraitFullscreenLayout();
                  }
                  final compact = constraints.maxWidth < 760;
                  // 画幅按钮只对横屏有意义。这里的宽高是控制条自己的盒子，
                  // 和内联页面的方向一致；竖屏时它收起来，右侧其余按钮往左靠。
                  final showVideoFit = shouldShowVideoFitAction(
                    constraints.maxWidth,
                    MediaQuery.sizeOf(context).height,
                  );
                  final left = _buildLeftActions(compact: fullscreen && compact);
                  final right = _buildRightActions(
                    compact: compact,
                    showVideoFit: showVideoFit,
                    denseFit: shouldUseCompactVideoFitLabel(constraints.maxWidth),
                    // 全屏才有控制条分屏入口；普通模式交给信息行的 chip。
                    showSplitRegion: fullscreen,
                  );

                  if (fullscreen) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        children: [
                          left,
                          const SizedBox(width: 8),
                          Expanded(
                            child: Align(
                              alignment: Alignment.center,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 420),
                                child: FullscreenLocalDanmakuComposer(controller: controller),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          right,
                        ],
                      ),
                    );
                  }

                  // The inline bar scrolls when a phone is too narrow for
                  // every action. Fullscreen stays pinned outside the scroll
                  // view: as the last item it used to be clipped off-screen.
                  final pinExpand = !GlobalPlayerService.instance.player.isWindowFullscreen.value;
                  // compact 同时决定「要不要藏掉刷新/多看几路」，所以 inline
                  // 路径一直传 false。但画幅按钮的标签要不要缩成图标是另一件
                  // 事：它只看这一行的实际宽度够不够放四个汉字。
                  final inlineRight = _buildRightActions(
                    compact: false,
                    includeExpand: !pinExpand,
                    showVideoFit: showVideoFit,
                    denseFit: shouldUseCompactVideoFitLabel(constraints.maxWidth),
                    // inline 就是普通模式（视频下面有信息行），分屏入口在那边。
                    showSplitRegion: false,
                  );
                  return Row(
                    children: [
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, scrollConstraints) => SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            physics: const LivePoolBoundedScrollPhysics(),
                            clipBehavior: Clip.hardEdge,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(minWidth: scrollConstraints.maxWidth),
                              child: Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [left, inlineRight],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (pinExpand)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ExpandButton(controller: controller),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );
    });
  }

  Widget _buildPortraitFullscreenLayout() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Column(
        children: [
          SizedBox(
            height: portraitFullscreenComposerHeight,
            child: Row(
              children: [
                Expanded(child: FullscreenLocalDanmakuComposer(controller: controller)),
                const SizedBox(width: 6),
                Flexible(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FullscreenStreamSelectorButton(controller: controller, compact: true),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 2),
          SizedBox(
            height: 48,
            child: Row(
              children: [
                _buildLeftActions(compact: true),
                const Spacer(),
                if (PlatformUtils.isMobile) PortraitFullscreenDisplayModeButton(controller: controller),
                if (PlatformUtils.isMobile) PortraitOrientationButton(controller: controller),
                // 竖屏全屏同样要能切单人：PK 房竖屏比横屏常见。这一行本来就挤，
                // 按钮用紧凑密度，宽度不够时宁可缩图标也不整个掉出屏幕。
                SplitRegionButton(controller: controller, density: VisualDensity.compact),
                if (!GlobalPlayerService.instance.player.isWindowFullscreen.value) ExpandButton(controller: controller),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLeftActions({required bool compact}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PlayPauseButton(controller: controller),
        if (!compact) RefreshButton(controller: controller),
        if (!SettingsService.to.danmaku.hideDanmaku.value) ...[
          PlayerDanmakuButton(controller: controller),
          PlayerDanmakuSettingsButton(
            controller: controller,
            // The room keeps its bar up while the panel is open, exactly as the
            // private button did; the pinning is the caller's policy, not the
            // shared button's.
            onOpenChanged: (open) {
              controller.isMenuOpen.value = open;
              if (!open) controller.enableController();
            },
          ),
        ],
      ],
    );
  }

  Widget _buildRightActions({
    required bool compact,
    bool includeExpand = true,
    bool? denseFit,
    bool? showVideoFit,
    bool showSplitRegion = true,
  }) {
    final portraitPinned =
        GlobalPlayerService.instance.player.isSystemFullscreen.value &&
        GlobalPlayerService.instance.player.isVerticalVideo.value;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (GlobalPlayerService.instance.player.isWindowFullscreen.value && !compact ||
            GlobalPlayerService.instance.player.isSystemFullscreen.value && !compact) ...[
          FullscreenStreamSelectorButton(controller: controller),
        ],
        // These two belong to the PORTRAIT fullscreen bar. Rendering them in
        // a landscape room's inline bar is what pushed the fullscreen button
        // off-screen after the video-fit option landed (v3.15 report).
        if (PlatformUtils.isMobile && portraitPinned) PortraitFullscreenDisplayModeButton(controller: controller),
        if (PlatformUtils.isMobile && portraitPinned) PortraitOrientationButton(controller: controller),
        // PK / 连麦房的分屏里只留一个主播。放在适配按钮左边，因为它和「画面怎么放」
        // 是同一类动作，用户找画面相关操作时会扫这一片。
        //
        // 普通模式（`normal`）不画：那里的视频下面挂着信息行，分屏入口已经在
        // 「PK 分屏」chip 上，控制条再放一个同样的事就成了两个入口。全屏才需要
        // 它 —— 全屏没有信息行，这是唯一能进单人视角的地方。
        if (showSplitRegion) SplitRegionButton(controller: controller),
        // 画幅比例只在横屏出现：竖屏画面本身就是一条竖长条，六档切过去肉眼看不出
        // 差别，却一直占着控制条最宝贵的一格。隐藏后右侧其余按钮自然往左收，
        // 不留空位。
        if (showVideoFit ?? true)
          // 窄窗口只画图标：文字标签 72dp 会把这一行撑爆，右端被 hardEdge 裁掉
          // 就是「默认比亻」那种半截字。宽窗口空间足够，仍显示文字更好认。
          PlayerVideoFitButton(compact: denseFit ?? compact),
        if (Platform.isWindows) OverlayVolumeControl(controller: controller),
        if (Platform.isWindows &&
            controller.supportWindowFull &&
            !GlobalPlayerService.instance.player.isSystemFullscreen.value)
          ExpandWindowButton(controller: controller),
        if (includeExpand && !GlobalPlayerService.instance.player.isWindowFullscreen.value)
          ExpandButton(controller: controller),
      ],
    );
  }
}

/// Room-local composer placed between the two fullscreen control groups.
/// LivePool does not impersonate a platform account here: the submitted line
/// enters the local list and video barrage through the same ordered delivery
/// queue used by portrait mode.
class FullscreenLocalDanmakuComposer extends StatefulWidget {
  const FullscreenLocalDanmakuComposer({super.key, required this.controller});

  final VideoController controller;

  @override
  State<FullscreenLocalDanmakuComposer> createState() => _FullscreenLocalDanmakuComposerState();
}

/// The fullscreen composer is a presentation of the room-local interaction
/// feature, not an entry point that silently changes the user's global setting.
/// Keeping this decision pure also prevents portrait and landscape fullscreen
/// layouts from drifting apart when the setting is disabled.
bool shouldShowFullscreenLocalDanmakuComposer(bool localInteractionEnabled) => localInteractionEnabled;

class _FullscreenLocalDanmakuComposerState extends State<FullscreenLocalDanmakuComposer> {
  final TextEditingController _textController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  bool _pinsControllerBar = false;

  VideoController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_handleFocusChanged);
  }

  void _handleFocusChanged() {
    if (_focusNode.hasFocus) {
      _pinsControllerBar = true;
      // `showController` is allowed to time out while the IME is animating.
      // Keep the bar mounted through `isMenuOpen` as well, otherwise the
      // TextField is disposed together with the typed draft before Send can be
      // pressed on slower Android keyboards.
      controller.isMenuOpen.value = true;
      controller.stopHideController();
      return;
    }
    if (_pinsControllerBar) {
      _pinsControllerBar = false;
      controller.isMenuOpen.value = false;
    }
    controller.enableController();
  }

  @override
  void dispose() {
    _focusNode.removeListener(_handleFocusChanged);
    if (_pinsControllerBar && controller.status != PlayerStatus.disposed) {
      _pinsControllerBar = false;
      controller.isMenuOpen.value = false;
      controller.enableController();
    }
    _focusNode.dispose();
    _textController.dispose();
    super.dispose();
  }

  void _send() {
    final text = _textController.text.trim();
    final live = controller.livePlayController;
    final local = live.localInteractionController;
    if (!local.enabled.v || text.isEmpty) return;
    live.emitLocalMessage(
      local.createChat(text, platform: live.site),
      showAsDanmaku: local.showAsDanmaku.v,
      delay: LivePlayController.localChatDeliveryDelay,
    );
    _textController.clear();
    ToastUtil.show(i18n('local_message_queued'));
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final local = controller.livePlayController.localInteractionController;
      if (!shouldShowFullscreenLocalDanmakuComposer(local.enabled.v)) return const SizedBox.shrink();

      final localStyle = local.currentDanmakuStyle;
      return SizedBox(
        key: const ValueKey('fullscreen-local-danmaku-composer'),
        height: portraitFullscreenComposerHeight,
        child: TextField(
          controller: _textController,
          focusNode: _focusNode,
          style: TextStyle(
            color: Color(local.danmakuColor.v).withValues(alpha: localStyle.opacity),
            fontSize: 13,
            fontWeight: FontWeight(localStyle.fontWeight),
            fontFamily: localStyle.fontFamily,
            fontStyle: localStyle.italic ? FontStyle.italic : FontStyle.normal,
            letterSpacing: localStyle.letterSpacing,
            shadows: localStyle.showShadow
                ? [
                    Shadow(
                      color: Color(localStyle.shadowColor).withValues(alpha: localStyle.opacity),
                      blurRadius: localStyle.shadowBlur,
                      offset: Offset(localStyle.shadowOffset, localStyle.shadowOffset),
                    ),
                  ]
                : null,
          ),
          textInputAction: TextInputAction.send,
          onSubmitted: (_) => _send(),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: Colors.black54,
            hintText: i18n('local_message_hint'),
            hintStyle: const TextStyle(color: Colors.white60, fontSize: 13),
            prefixIcon: IconButton(
              key: const ValueKey('fullscreen-local-danmaku-style'),
              tooltip: i18n('local_danmaku_style'),
              visualDensity: VisualDensity.standard,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(
                width: portraitFullscreenComposerHeight,
                height: portraitFullscreenComposerHeight,
              ),
              onPressed: () async {
                controller.isMenuOpen.value = true;
                controller.stopHideController();
                try {
                  await showLocalDanmakuStyleEditor(
                    context,
                    controller: controller.livePlayController.localInteractionController,
                  );
                } finally {
                  if (controller.status != PlayerStatus.disposed) {
                    controller.isMenuOpen.value = false;
                    controller.enableController();
                  }
                }
              },
              icon: Icon(Icons.auto_awesome_rounded, color: Color(local.danmakuColor.v), size: 18),
            ),
            prefixIconConstraints: const BoxConstraints(
              minWidth: portraitFullscreenComposerHeight,
              minHeight: portraitFullscreenComposerHeight,
            ),
            suffixIcon: IconButton(
              key: const ValueKey('fullscreen-local-danmaku-send'),
              tooltip: i18n('local_send_message'),
              visualDensity: VisualDensity.standard,
              onPressed: _send,
              icon: const Icon(Icons.send_rounded, color: Colors.white, size: 18),
            ),
            suffixIconConstraints: const BoxConstraints(
              minWidth: portraitFullscreenComposerHeight,
              minHeight: portraitFullscreenComposerHeight,
            ),
            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(20),
              borderSide: const BorderSide(color: Colors.white24),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(20),
              borderSide: BorderSide(color: Theme.of(context).colorScheme.primary, width: 1.3),
            ),
          ),
        ),
      );
    });
  }
}

class PlayPauseButton extends StatelessWidget {
  const PlayPauseButton({super.key, required this.controller});

  final VideoController controller;

  @override
  Widget build(BuildContext context) {
    final playerManager = GlobalPlayerService.instance.player;

    return StreamBuilder<bool>(
      // 缓冲中仍按"在播放"显示：此时画面暂时卡住，但流没有被暂停，
      // 按钮显示成"播放"会诱导用户真的把流停掉。
      stream: playerManager.onTransportPlaying.distinct(),
      initialData: playerManager.isTransportPlaying,
      builder: (context, snapshot) {
        final isPlaying = snapshot.data ?? playerManager.isTransportPlaying;
        return IconButton(
          key: const ValueKey('player-play-pause-action'),
          tooltip: i18n(isPlaying ? 'multiview_pause' : 'multiview_play'),
          visualDensity: VisualDensity.standard,
          constraints: const BoxConstraints(minWidth: kMinInteractiveDimension, minHeight: kMinInteractiveDimension),
          onPressed: () => playerManager.togglePlayPause(),
          icon: Icon(isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 28),
        );
      },
    );
  }
}

class RefreshButton extends StatelessWidget {
  const RefreshButton({super.key, required this.controller});

  final VideoController controller;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: const ValueKey('player-refresh-action'),
      tooltip: i18n('refresh'),
      visualDensity: VisualDensity.standard,
      constraints: const BoxConstraints(minWidth: kMinInteractiveDimension, minHeight: kMinInteractiveDimension),
      onPressed: () => controller.refresh(),
      icon: const Icon(Icons.refresh_rounded, color: Colors.white),
    );
  }
}

String _liveRoomTitle(LiveRoom liveroom) {
  for (final candidate in [liveroom.title, liveroom.nick, liveroom.roomId]) {
    final value = candidate?.trim() ?? '';
    if (value.isNotEmpty) return value;
  }
  return i18n('untitled_room');
}

String? _liveProgramme(LiveRoom liveroom) {
  if (!Sites.supportsIptv) return null;
  final programme = liveroom.currentProgramme?.trim() ?? '';
  return programme.isEmpty ? null : programme;
}

class ExpandWindowButton extends StatelessWidget {
  const ExpandWindowButton({super.key, required this.controller});

  final VideoController controller;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final expanded = GlobalPlayerService.instance.player.isWindowFullscreen.value;
      return IconButton(
        key: const ValueKey('player-window-expand-action'),
        tooltip: i18n(playerWindowActionLabelKey(expanded)),
        visualDensity: VisualDensity.standard,
        constraints: const BoxConstraints(minWidth: kMinInteractiveDimension, minHeight: kMinInteractiveDimension),
        onPressed: () => controller.toggleWindowFullScreen(),
        icon: RotatedBox(
          quarterTurns: 1,
          child: Icon(expanded ? Icons.unfold_less_rounded : Icons.unfold_more_rounded, color: Colors.white, size: 26),
        ),
      );
    });
  }
}

class ExpandButton extends StatelessWidget {
  const ExpandButton({super.key, required this.controller});

  final VideoController controller;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final expanded = GlobalPlayerService.instance.player.isSystemFullscreen.value;
      return IconButton(
        key: const ValueKey('player-fullscreen-action'),
        tooltip: i18n(fullscreenActionLabelKey(expanded)),
        visualDensity: VisualDensity.standard,
        constraints: const BoxConstraints(minWidth: kMinInteractiveDimension, minHeight: kMinInteractiveDimension),
        onPressed: () => controller.toggleFullScreen(),
        icon: Icon(expanded ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded, color: Colors.white, size: 26),
      );
    });
  }
}

class AudioOnlyButton extends StatelessWidget {
  const AudioOnlyButton({super.key, required this.controller});

  final VideoController controller;

  @override
  Widget build(BuildContext context) {
    // Child builds run outside the parent's Obx dependency collector. Keep
    // mode and in-flight state subscribed here, including failure completion.
    return Obx(() {
      final switching = controller.audioModeSwitching.value;
      final audioOnly = controller.isAudioOnly;
      return IconButton(
        tooltip: i18n(audioOnly ? 'restore_video_mode' : 'switch_audio_only_mode'),
        visualDensity: VisualDensity.standard,
        constraints: const BoxConstraints(minWidth: kMinInteractiveDimension, minHeight: kMinInteractiveDimension),
        iconSize: 21,
        color: audioOnly ? const Color(0xFFFFD166) : Colors.white,
        onPressed: switching
            ? null
            : () {
                controller.enableController();
                controller.toggleAudioOnly();
              },
        // The headphone always means room-scoped audio-only. A television icon
        // is reserved exclusively for casting so the two actions stay distinct.
        icon: Icon(audioOnly ? Remix.headphone_fill : Remix.headphone_line),
      );
    });
  }
}

class CastButton extends StatelessWidget {
  const CastButton({super.key, required this.controller});

  final VideoController controller;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: i18n('cast_screen'),
      visualDensity: VisualDensity.standard,
      constraints: const BoxConstraints(minWidth: kMinInteractiveDimension, minHeight: kMinInteractiveDimension),
      iconSize: 21,
      color: Colors.white,
      onPressed: () {
        controller.enableController();
        KnownRoomLinkDialog.castPlayUrlByRoomId(
          context: context,
          liveroom: controller.room,
          isCurrentRoom: () => controller.status != PlayerStatus.disposed,
        );
      },
      icon: const Icon(Remix.tv_2_line),
    );
  }
}

// Settings panel widgets

class SettingsPanel extends StatelessWidget {
  const SettingsPanel({super.key, required this.controller});

  final DanmakuSettingsSource controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height;
    final compactLandscape = isLandscape && size.height < 620;
    final targetWidth = isLandscape
        ? (size.width * (compactLandscape ? 0.44 : 0.38)).clamp(340.0, compactLandscape ? 460.0 : 540.0).toDouble()
        : (size.width * 0.92).clamp(300.0, 560.0).toDouble();
    final targetHeight = isLandscape ? size.height - (compactLandscape ? 12 : 24) : size.height * 0.84;
    final panelColor = colorScheme.surface;

    return Dialog(
      alignment: isLandscape ? Alignment.centerRight : Alignment.center,
      backgroundColor: Colors.transparent,
      shadowColor: theme.shadowColor.withValues(alpha: 0.45),
      elevation: 24,
      insetPadding: EdgeInsets.symmetric(horizontal: isLandscape ? 6 : 12, vertical: isLandscape ? 6 : 12),
      child: Container(
        key: const ValueKey('fullscreen-danmaku-settings-panel'),
        width: targetWidth,
        height: targetHeight,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: panelColor,
          borderRadius: isLandscape
              ? const BorderRadius.horizontal(left: Radius.circular(18), right: Radius.circular(8))
              : BorderRadius.circular(16),
          border: Border.all(color: colorScheme.outlineVariant.withValues(alpha: 0.7), width: 0.8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, compactLandscape ? 6 : 10, 6, compactLandscape ? 6 : 10),
              child: Row(
                children: [
                  Container(
                    width: 3.5,
                    height: 18,
                    decoration: BoxDecoration(color: colorScheme.primary, borderRadius: BorderRadius.circular(2)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          i18n('settings_danmaku_title'),
                          style: AppTextStyles.t16Bold.copyWith(color: colorScheme.onSurface),
                        ),
                        Text(
                          i18n('danmaku_realtime_hint'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.t12.copyWith(color: colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('fullscreen-danmaku-settings-close'),
                    tooltip: i18n('close'),
                    visualDensity: VisualDensity.standard,
                    constraints: const BoxConstraints(
                      minWidth: kMinInteractiveDimension,
                      minHeight: kMinInteractiveDimension,
                    ),
                    color: colorScheme.onSurfaceVariant,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Divider(color: colorScheme.outlineVariant.withValues(alpha: 0.7), height: 1, thickness: 0.8),
            Expanded(
              // PiP has a dedicated settings/preview page. Keeping those
              // controls out of the short landscape sheet leaves the live
              // picture visible and avoids a confusing nested long form.
              child: DanmakuSettingsContent(controller: controller, embedded: true, includePipSettings: false),
            ),
          ],
        ),
      ),
    );
  }
}
