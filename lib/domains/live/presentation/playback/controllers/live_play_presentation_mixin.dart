import 'dart:async';

import 'package:livepool/core/index.dart';
import 'package:livepool/core/models/live_play_quality.dart';
import 'package:livepool/core/perf/trace_log.dart';
import 'package:livepool/core/platform/mobile_manager.dart';
import 'package:livepool/core/platform/system_back_bridge.dart';
import 'package:livepool/core/stream/hls_source_query_policy.dart';
import 'package:livepool/domains/live/domain/global_player_service.dart';
import 'package:livepool/domains/live/domain/live_player_facade.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/danmaku_controller.dart';
import 'package:livepool/domains/live/presentation/playback/states/live_play_state.dart';
import 'package:livepool/domains/live/presentation/playback/states/ui_state.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/video_controller.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/web_split_controller.dart';
import 'package:livepool/shared/platforms/live_site.dart' show LiveStreamFacts;

/// Owns page presentation state and transitions for a live room: screen modes,
/// web fullscreen, system-back/PiP handling and the in-app floating handoff.
mixin LivePlayPresentationMixin on GetxController {
  Rx<LivePlayState> get state;
  bool get hasWebPlayback;
  bool get isPlaybackOwnerClosed;
  DanmakuController get danmakuController;
  void updateUI({VideoMode? screenMode, int? refreshKey, bool? isMenuOpen, int? closeTimes, bool? closeTimeFlag});
  void releasePlaybackChildControllers();
  void closePlaybackReactiveState();

  /// 网页播放的 PK 分屏状态。
  ///
  /// 之前这份状态只活在 [WebPlaybackView] 内部、入口也只是内嵌网页底部一条
  /// 会被遮住的浮条，用户在 PK 房里找不到切换按钮。把它提到播放页级别，控制行
  /// 就能读到同一份状态、画出一个不会被网页或系统底栏盖住的入口。
  final WebSplitController webSplit = WebSplitController();

  bool _floatingResourcesReleased = false;
  bool _suppressAppFloatingOnNextPop = false;
  bool _handlingSystemBackPresentation = false;

  /// Sticky record of "this room is being handed to the small window".
  ///
  /// The facade's answer is the live truth, but it is read while the route is
  /// being torn down and GetX deletes this room's controllers in the same turn;
  /// a keep decision that flips to false for one instant stops the danmaku
  /// session for good. Prepared once, cleared when the window is closed for
  /// real, so the answer cannot be missed by ordering.
  bool _floatingHandoffPrepared = false;

  /// Restores the normal room presentation for one system-back attempt.
  ///
  /// The route-local PopScope owns whether the route can pop. Keeping teardown
  /// out of this pre-pop path prevents a failed gesture from leaving the room
  /// visible after its player listeners have already been removed.
  Future<void> exitPresentationForSystemBack() async {
    plTrace(
      '[presentation] exit requested handling=$_handlingSystemBackPresentation '
      'closed=$isClosed/$isPlaybackOwnerClosed mode=${state.value.ui.screenMode}',
    );
    if (_handlingSystemBackPresentation || isClosed || isPlaybackOwnerClosed) return;
    _handlingSystemBackPresentation = true;

    final player = GlobalPlayerService.instance.player;
    final mode = state.value.ui.screenMode;
    final wasFullscreen = player.isSystemFullscreen.value || requiresSystemFullscreenExit(mode);
    final wasWebFullscreen = player.isWebFullscreen.value;
    try {
      setNormalScreen();
      player.isWindowFullscreen.value = false;
      player.isWebFullscreen.value = false;
      // 全屏锁定状态必须跟着展示态一起清掉：窗口全屏退出不一定经过
      // VideoController.exitFullScreen（系统返回只改全局全屏标记），
      // 残留的 showLocked 会让回到普通页后顶栏底栏永远不显示。
      state.value.player.videoController?.resetControllerLock();

      if (wasFullscreen) {
        final videoController = state.value.player.videoController;
        if (videoController != null) {
          await videoController.exitFullScreen();
        } else {
          player.isSystemFullscreen.value = false;
        }
      } else {
        player.isSystemFullscreen.value = false;
      }
      if (wasWebFullscreen) await MobileManager.exitWebFullscreen();
    } finally {
      player.isSystemFullscreen.value = false;
      player.isWindowFullscreen.value = false;
      player.isWebFullscreen.value = false;
      _handlingSystemBackPresentation = false;
    }
  }

  /// 系统返回键的展示态优先处理：直播页处于全屏 / 网页全屏 / 小窗 / 竖屏全屏时
  /// 先退出展示态，而不是离开直播间。由 [SystemBackBridge] 在返回键分发时调用。
  Future<bool> handleSystemBackPresentation() async {
    final routeName = Get.currentRoute.split('?').first;
    if (routeName != RoutePath.kLivePlay || isClosed || isPlaybackOwnerClosed) return false;
    final player = GlobalPlayerService.instance.player;
    final bool presentationActive =
        player.isInPip.value ||
        player.isSystemFullscreen.value ||
        player.isWindowFullscreen.value ||
        player.isWebFullscreen.value ||
        state.value.ui.screenMode != VideoMode.normal;
    plTrace(
      '[back] fullscreen=${player.isSystemFullscreen.value} window=${player.isWindowFullscreen.value} '
      'web=${player.isWebFullscreen.value} mode=${state.value.ui.screenMode} pip=${player.isInPip.value}',
    );
    if (!presentationActive) return false;
    await exitPresentationForSystemBack();
    return true;
  }

  Future<void> enterPipPresentation() async {
    final player = GlobalPlayerService.instance.player;
    if (player.isSystemFullscreen.value ||
        player.isWindowFullscreen.value ||
        player.isWebFullscreen.value ||
        state.value.ui.screenMode != VideoMode.normal) {
      await exitPresentationForSystemBack();
    }
    await player.enablePip();
  }

  void setNormalScreen() => updateUI(screenMode: VideoMode.normal);
  void setWidescreen() => updateUI(screenMode: VideoMode.widescreen);
  void setFullScreen() => updateUI(screenMode: VideoMode.fullscreen);
  void setPortraitFullScreen() => updateUI(screenMode: VideoMode.portraitFullscreen);

  // ---------------------------------------------------------------------------
  // 网页全屏（网页播放房间的「页面内满屏」）
  //
  // 只在 `webPlaybackUrl` 非空的房间可用。它不碰播放器、不换朝向、不重载内嵌
  // 网页，只做一件事：把播放页自己的外壳让出来，让视频区撑满整屏。
  //
  // 为什么不做成 `VideoMode.widescreen`：widescreen 现在是桌面窗口全屏的载体，
  // 它同时驱动 `isWindowFullscreen`（顶栏标题、鼠标悬停、桌面标题栏配色都读
  // 这个标志）。把网页房间塞进同一条状态会让网页房间在桌面上出现两套互相
  // 矛盾的「窗口已全屏」信号。所以网页全屏是一个独立标志，`VideoMode` 保持
  // 不动 —— 布局层直接读 `isWebFullscreen` 决定外壳要不要画。
  // ---------------------------------------------------------------------------

  bool get canWebFullscreen => hasWebPlayback;

  /// 进入网页全屏：隐藏外壳 + 收起系统栏。重复调用无副作用。
  Future<void> enterWebFullscreen() async {
    if (!canWebFullscreen || GlobalPlayerService.instance.player.isWebFullscreen.value) return;
    // 从其它展示态（系统全屏 / 窗口全屏）切过来时先退干净：网页全屏不接管
    // 窗口，两个标志同时为真会让返回键和外壳判据互相打架。
    await exitPresentationForSystemBack();
    GlobalPlayerService.instance.player.isWebFullscreen.value = true;
    await MobileManager.enterWebFullscreen();
  }

  /// 退出网页全屏，恢复「视频区 + 信息块 + 控制行 + 弹幕」的常态。
  Future<void> exitWebFullscreen() async {
    if (!GlobalPlayerService.instance.player.isWebFullscreen.value) return;
    GlobalPlayerService.instance.player.isWebFullscreen.value = false;
    await MobileManager.exitWebFullscreen();
  }

  Future<void> toggleWebFullscreen() =>
      GlobalPlayerService.instance.player.isWebFullscreen.value ? exitWebFullscreen() : enterWebFullscreen();

  bool takeSuppressAppFloatingOnNextPop() {
    final suppress = _suppressAppFloatingOnNextPop;
    _suppressAppFloatingOnNextPop = false;
    return suppress;
  }

  /// Whether this room hands the video (and therefore the danmaku session) to
  /// the in-app small window. Mirrors the facade, which owns the floating
  /// window's lifetime: while it is prepared or showing, the route's pop must
  /// not tear the danmaku session down.
  bool get keepsDanmakuForFloating =>
      _floatingHandoffPrepared || GlobalPlayerService.instance.player.shouldKeepDanmakuForAppFloating;

  void prepareAppFloating({Future<void>? routeUnmounted}) {
    _floatingResourcesReleased = false;
    _floatingHandoffPrepared = true;
    final manager = GlobalPlayerService.instance.player;
    final current = state.value;
    final detail = current.room.detail;
    manager.prepareAppFloating(
      onClose: () async {
        // A popped route may remain mounted for its reverse transition. Its
        // Obx widgets must unsubscribe before this controller closes Rx state.
        if (routeUnmounted != null) await routeUnmounted;
        await disposeAppFloatingResources();
      },
      session: detail == null
          ? null
          : RoomSessionSnapshot(
              room: detail,
              qualities: List<LivePlayQuality>.unmodifiable(current.player.qualites),
              currentQuality: current.player.currentQuality,
              playUrls: List<String>.unmodifiable(current.player.playUrls),
              sourceQueryPolicies: Map<String, HlsSourceQueryPolicy>.unmodifiable(current.player.sourceQueryPolicies),
              streamFacts: Map<String, LiveStreamFacts>.unmodifiable(current.player.streamFacts),
              ownedSource: current.player.ownedSource,
              currentLineIndex: current.player.currentLineIndex,
              headers: Map<String, String>.unmodifiable(current.player.videoController?.headers ?? const {}),
              isAudioOnly: manager.desiredAudioOnlyMode,
              isLiving: current.room.isLiving,
              dataSource: current.player.playUrlSafe,
              hasUseDefaultResolution: current.player.hasUseDefaultResolution,
            ),
    );
  }

  Future<void> disposeAppFloatingResources() async {
    if (_floatingResourcesReleased) return;
    _floatingResourcesReleased = true;
    _floatingHandoffPrepared = false;

    final videoController = state.value.player.videoController;
    await _disposeAppFloatingResourcesAsync(videoController);
  }

  Future<void> _disposeAppFloatingResourcesAsync(VideoController? videoController) async {
    await danmakuController.stopDanmaku();
    videoController?.dispose();
    if (isPlaybackOwnerClosed) {
      releasePlaybackChildControllers();
      closePlaybackReactiveState();
    }
  }

  void disposePresentationState() {
    webSplit.dispose();
  }
}
