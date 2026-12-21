import 'dart:async';
import 'dart:developer';

import 'package:flutter/scheduler.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/platform_utils.dart';
import 'package:livepool/core/platform/mobile_manager.dart';
import 'package:livepool/domains/live/domain/live_player_facade.dart';
import 'package:livepool/core/player/kernel/floating_handle_keeper.dart';
import 'package:livepool/core/player/kernel/player_kernel_service.dart';
import 'package:livepool/core/perf/trace_log.dart';
import 'package:livepool/core/player/presentation/fullscreen_window.dart' show WindowService;
import 'package:livepool/domains/live/presentation/playback/controllers/live_play_controller.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/layout/live_play_video.dart'
    show shouldFloatAfterLivePlayExit;
import 'package:livepool/domains/live/domain/global_player_service.dart';

class LiveRouteObserver extends RouteObserver<PageRoute<dynamic>> {
  /// 首页根路由上方是否还有二级页面。
  ///
  /// 鸿蒙原生底栏是画在 Flutter 画面之上的一层 ArkTS，它看不到 Flutter 的路由，
  /// 必须由这里告诉它。底栏只属于首页的一级栏目；压入二级页面时收起，回到首页时恢复。
  /// 存储放在 core 的 [HomeRouteCoverage]，features 层读取时无需依赖 app 层。
  static ValueNotifier<bool> get homeCovered => HomeRouteCoverage.covered;

  /// Navigator 的 PageRoute 栈。首页是第一项；其上存在页面时原生底栏需要隐藏。
  static final List<PageRoute<dynamic>> _pageRouteStack = <PageRoute<dynamic>>[];

  static void _syncHomeCovered() {
    final bool covered = _pageRouteStack.length > 1;
    if (homeCovered.value != covered) {
      plTrace('[nav] homeCovered=$covered depth=${_pageRouteStack.length}');
      homeCovered.value = covered;
    }
  }

  static void _trackPush(Route<dynamic> route) {
    if (route is! PageRoute<dynamic>) return;
    _pageRouteStack.remove(route);
    _pageRouteStack.add(route);
    _syncHomeCovered();
  }

  static void _trackRemoval(Route<dynamic> route) {
    if (route is! PageRoute<dynamic>) return;
    _pageRouteStack.remove(route);
    _syncHomeCovered();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    plTrace('[nav] push ${route.settings.name} (prev=${previousRoute?.settings.name})');
    _trackPush(route);
    switch (route.settings.name) {
      case RoutePath.kLivePlay:
        _onLivePlayEnter();
        break;
      case RoutePath.kMultiview:
        _onMultiviewEnter();
      case RoutePath.kLocalVideoPlayer:
        _onLocalVideoPlayerEnter();
      case RoutePath.kRecordPage:
        _setVideoLayerVisible(false);
        break;
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    plTrace('[nav] pop ${route.settings.name} (prev=${previousRoute?.settings.name})');
    _trackRemoval(route);
    switch (route.settings.name) {
      case RoutePath.kLivePlay:
        _onLivePlayExit(route);
        break;
      case RoutePath.kRecordPage:
        _restoreVideoLayerAfterRouteExit(route);
        break;
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    plTrace('[nav] remove ${route.settings.name} (prev=${previousRoute?.settings.name})');
    _trackRemoval(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    plTrace('[nav] replace ${oldRoute?.settings.name} -> ${newRoute?.settings.name}');

    final PageRoute<dynamic>? oldPage = oldRoute is PageRoute<dynamic> ? oldRoute : null;
    final PageRoute<dynamic>? newPage = newRoute is PageRoute<dynamic> ? newRoute : null;
    if (oldPage != null) {
      final int oldIndex = _pageRouteStack.indexOf(oldPage);
      if (oldIndex >= 0) {
        if (newPage == null) {
          _pageRouteStack.removeAt(oldIndex);
        } else {
          _pageRouteStack[oldIndex] = newPage;
        }
      } else if (newPage != null) {
        _pageRouteStack.add(newPage);
      }
    } else if (newPage != null) {
      _pageRouteStack.add(newPage);
    }
    _syncHomeCovered();
  }

  void _onLivePlayEnter() {
    final playerManager = GlobalPlayerService.instance.player;
    playerManager.setVideoPresentationVisible(true);
    unawaited(playerManager.closeAppFloating());
    // A recording handed to the small window is taken back: two videos cannot
    // share the surface (or the audio). Reclaiming also closes the window
    // itself, not just the player behind it.
    unawaited(FloatingHandleKeeper.reclaimCurrent(PlayerKernelService.instance.kernel));
  }

  /// Watching a recording on its own page.
  ///
  /// The live small window would otherwise keep playing over it while both hold
  /// audio, and a recording that was floating is taken back by the page that
  /// owns it — the window included, so the new page is not covered by a window
  /// whose player was just disposed.
  void _onLocalVideoPlayerEnter() {
    unawaited(GlobalPlayerService.instance.player.closeAppFloating());
    unawaited(FloatingHandleKeeper.reclaimCurrent(PlayerKernelService.instance.kernel));
  }

  void _onMultiviewEnter() {
    final playerManager = GlobalPlayerService.instance.player;
    unawaited(playerManager.closeAppFloating());
    unawaited(playerManager.close());
    final controller = _findLivePlayController();
    if (controller == null) return;
    final state = controller.state.value;
    state.player.videoController?.clearListener();
  }

  void _onLivePlayExit(Route<dynamic> route) {
    final controller = _findLivePlayController();
    if (controller == null) return;

    final state = controller.state.value;
    final preventFloating = controller.takeSuppressAppFloatingOnNextPop();

    controller.updateRoom(success: false);

    final playerManager = GlobalPlayerService.instance.player;
    final canFloat = shouldFloatAfterLivePlayExit(state.room, hasVideo: state.player.videoController != null);
    if (canFloat && _shouldShowFloating(preventFloating)) {
      _showFloatingAfterExit(route: route, controller: controller, playerManager: playerManager);
    } else {
      state.player.videoController?.clearListener();
      unawaited(playerManager.close());
    }

    if (PlatformUtils.isMobile) {
      WindowService().doExitFullScreen();
    }
    // 网页全屏不归 WindowService 管（那是系统全屏），离开直播间时必须单独
    // 复位：否则全局标志留成 true，下一次进网页房间直接是「外壳全没了」的
    // 状态，系统栏也还停在沉浸模式。
    if (playerManager.isWebFullscreen.value) {
      playerManager.isWebFullscreen.value = false;
      unawaited(MobileManager.exitWebFullscreen());
    }
  }

  void _setVideoLayerVisible(bool visible) {
    final controller = _findLivePlayController();
    if (controller == null) return;
    // Windows removes the Texture subtree while this opaque route is visible.
    // Stop presentation-only stall supervision before that intentional
    // teardown so a long stay in recorder centre does not reopen a healthy
    // Huya transport in the background.
    GlobalPlayerService.instance.player.setVideoPresentationVisible(visible);
  }

  /// A popped route remains in the overlay during its reverse transition.
  /// Reattaching media_kit's Windows texture in didPop used to overlap that
  /// transition and produced a reproducible flutter_windows.dll access
  /// violation when returning from the recorder centre.  Wait for the route
  /// to be fully removed, then cross one more frame boundary before restoring
  /// the live surface.
  void _restoreVideoLayerAfterRouteExit(Route<dynamic> route) {
    unawaited(
      _waitForRouteExit(route).then((_) async {
        await SchedulerBinding.instance.endOfFrame;
        final controller = _findLivePlayController();
        if (controller != null && !controller.isClosed) {
          // Let the rebuilt Texture publish its viewport before presentation
          // supervision resumes. The first mounted layout force-reasserts the
          // Windows native size even when it equals the previous viewport.
          await SchedulerBinding.instance.endOfFrame;
          GlobalPlayerService.instance.player.setVideoPresentationVisible(true);
        }
      }),
    );
  }

  bool _shouldShowFloating(bool preventFloating) {
    return SettingsService.to.player.floatPlay.v && !preventFloating;
  }

  void _showFloatingAfterExit({
    required Route<dynamic> route,
    required LivePlayController controller,
    required LivePlayerFacade playerManager,
  }) {
    final routeExitCompleted = _waitForRouteExit(route);
    controller.prepareAppFloating(routeUnmounted: routeExitCompleted);
    unawaited(
      routeExitCompleted.then((_) {
        // Race guard: opening another live room or the multiview grid right
        // after leaving this one closes the floating window synchronously in
        // their enter hooks — but this delayed callback then runs afterwards
        // and pops the window back up over the new page. If we are already
        // back in a player surface, the user moved on; stay closed.
        final current = Get.currentRoute;
        if (current == RoutePath.kLivePlay || current == RoutePath.kMultiview) return;
        // The recording player is the same statement for the other player: a
        // room that returned to the small window after the viewer already
        // opened a recording would run its audio over the recording's.
        if (current == RoutePath.kLocalVideoPlayer) return;

        // The small window's danmaku is the facade's business: it resolves the
        // controller that still owns playback when the overlay builds, while a
        // controller read here is gone as soon as the room's route is disposed.
        playerManager.showAppFloating();
      }),
    );
  }

  Future<void> _waitForRouteExit(Route<dynamic> route) {
    if (route is TransitionRoute<dynamic>) {
      return route.completed;
    }
    return SchedulerBinding.instance.endOfFrame;
  }

  LivePlayController? _findLivePlayController() {
    try {
      if (!Get.isRegistered<LivePlayController>()) return null;
      return Get.find<LivePlayController>();
    } catch (e, stackTrace) {
      log('Failed to find LivePlayController', error: e, stackTrace: stackTrace);
      return null;
    }
  }
}
