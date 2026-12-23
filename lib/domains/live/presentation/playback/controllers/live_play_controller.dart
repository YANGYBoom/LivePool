import 'dart:io';
import 'dart:async';
import 'dart:developer' as developer;

import 'package:livepool/core/index.dart';
import 'package:livepool/core/utils/event_bus.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:livepool/shared/platforms/emoji_manager.dart';
import 'package:livepool/shared/platforms/live_site.dart' show LiveStreamFacts;
import 'package:livepool/core/models/live_play_quality.dart';
import 'package:livepool/core/platform/native_trace.dart';
import 'package:livepool/core/platform/mobile_manager.dart';
import 'package:livepool/core/platform/system_back_bridge.dart';
import 'package:livepool/core/player/core/playback_source.dart';
import 'package:livepool/core/player/core/live_audio_service.dart';
import 'package:livepool/domains/live/domain/live_player_facade.dart';
import 'package:livepool/domains/live/presentation/playback/states/ui_state.dart';
import 'package:livepool/domains/live/presentation/playback/states/player_state.dart';
import 'package:livepool/core/stream/hls_source_query_policy.dart';
import 'package:livepool/domains/live/presentation/playback/states/room_state.dart';
import 'package:livepool/domains/live/presentation/playback/states/live_play_state.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/timer_controller.dart';
import 'package:livepool/domains/live/presentation/playback/services/room_external_opener.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/player_controller.dart';
import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/danmaku_controller.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/danmaku_session_host.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/danmaku/danmaku_list_view.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/video_controller.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/danmaku_presentation_recovery.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/live_play_danmaku_mixin.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/live_play_presentation_mixin.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/live_play_recorder_mixin.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/plugins/angel/site/plugin_live_site.dart';
import 'package:livepool/domains/live/domain/global_player_service.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/data/history_controller.dart';

// live_play_controller.dart

typedef IptvPlayerStarter = Future<bool> Function(LiveRoom liveroom);

enum IptvPlaybackSwitchResult { started, superseded, failed }

@visibleForTesting
String roomStateMessage(LiveRoom room) {
  return switch (room.effectiveRestriction) {
    LiveRestriction.needsLogin => i18n('restriction_needs_login'),
    LiveRestriction.paid => i18n('restriction_paid'),
    LiveRestriction.subscribersOnly => i18n('restriction_subscribers_only'),
    LiveRestriction.private => i18n('restriction_private'),
    LiveRestriction.appOnly => i18n('restriction_app_only'),
    LiveRestriction.regionBlocked => i18n('restriction_region_blocked'),
    LiveRestriction.password => i18n('restriction_password'),
    LiveRestriction.adult => i18n('restriction_adult'),
    LiveRestriction.unplayable => i18n('restriction_unplayable'),
    LiveRestriction.none =>
      room.effectiveLiveStatus == LiveStatus.banned ? i18n('server_error_retry_later') : i18n('stream_not_live'),
  };
}

@visibleForTesting
String unknownRoomStatusMessage(LiveRoom? room) =>
    room != null && room.isRestricted ? roomStateMessage(room) : i18n('get_room_info_failed_retry');

class LivePlayController extends GetxController
    with
        GetSingleTickerProviderStateMixin,
        WidgetsBindingObserver,
        LivePlayDanmakuMixin,
        LivePlayPresentationMixin,
        LivePlayRecorderMixin
    implements DanmakuSessionHost, PlayerSessionHost {
  LivePlayController({required this.room, required this.site}) : _iptvPlayerStarter = null;

  @visibleForTesting
  LivePlayController.withIptvPlayerStarter(this._iptvPlayerStarter, {required this.room, required this.site});

  final String site;
  final LiveRoom room;
  final IptvPlayerStarter? _iptvPlayerStarter;

  late final TimerController timerController;
  @override
  late final DanmakuController danmakuController;
  late final PlayerController playerController;

  @override
  final Rx<LivePlayState> state = const LivePlayState().obs;
  @override
  late Site currentSite;
  late TabController tabController;

  final List<String> tabs = [i18n('danmaku_list'), i18n('super_chat'), i18n('danmaku_settings'), i18n('block_list')];

  /// 本房间是否只能用内嵌网页播放（小心心等自建 RTC 播放器的平台）。
  ///
  /// 页面结构由它决定：网页播放也要「视频区 + 信息块 + 控制行 + 弹幕列表」，
  /// 不能整屏铺网页。
  @override
  bool get hasWebPlayback => state.value.room.webPlaybackUrl.isNotEmpty;

  bool _ownerClosed = false;
  bool _externalOpenInFlight = false;
  bool _childControllersReleased = false;
  bool _reactiveStateClosed = false;
  int _roomLoadEpoch = 0;
  int _iptvPlaybackEpoch = 0;
  bool _asmrSessionActive = false;
  Worker? _pipStateWorker;
  Worker? _screenKeepOnWorker;
  late final DanmakuPresentationRecovery _danmakuPresentationRecovery;
  bool _wasInSystemPip = false;
  bool _wasBackgrounded = false;
  late final String _controllerTag;
  RoomSessionSnapshot? _reentrySession;

  /// Delay before a local interaction reaches the danmaku feed. Kept on the
  /// controller for callers that mirror the room's local-echo timing.
  static const Duration localChatDeliveryDelay = Duration(seconds: 2);

  @override
  bool get isPlaybackOwnerClosed => _ownerClosed;

  @override
  void releasePlaybackChildControllers() => _releaseChildControllers();

  @override
  void closePlaybackReactiveState() => _closeReactiveState();

  @override
  void onInit() {
    super.onInit();
    SystemBackBridge.addPresentationHandler(handleSystemBackPresentation);
    _controllerTag = '${identityHashCode(this)}';
    currentSite = Sites.of(site);
    initDanmakuFeed();

    final manager = GlobalPlayerService.instance.player;
    _reentrySession = manager.consumeRoomSessionReentry(room);
    final resumesCurrentSession = _reentrySession != null;
    final autoStartAsmr = Platform.isAndroid && SettingsService.to.app.enableAsmrSleepMode.v;
    final initialAudioOnly = resumesCurrentSession ? manager.desiredAudioOnlyMode : autoStartAsmr;
    _asmrSessionActive = resumesCurrentSession ? LiveAudioService.isSleepSessionActive : autoStartAsmr;
    final restored = _reentrySession;
    state.value = LivePlayState(
      room: RoomState(
        detail: restored?.room ?? room,
        isLiving: restored?.isLiving ?? true,
        success: resumesCurrentSession,
      ),
      // ASMR is the only automatic audio-only entry point. Manual headphone
      // switching is scoped to the current room and is never persisted.
      player: PlayerState(
        qualites: restored?.qualities ?? const <LivePlayQuality>[],
        currentQuality: restored?.currentQuality ?? 0,
        playUrls: restored?.playUrls ?? const <String>[],
        sourceQueryPolicies: restored?.sourceQueryPolicies ?? const {},
        streamFacts: restored?.streamFacts ?? const {},
        ownedSource: restored?.ownedSource as OwnedPlaybackSource?,
        currentLineIndex: restored?.currentLineIndex ?? 0,
        isCurrentRoomAudioOnly: initialAudioOnly,
        hasUseDefaultResolution: restored?.hasUseDefaultResolution ?? false,
      ),
      ui: UIState(closeTimes: 60, closeTimeFlag: false),
    );
    // Re-entering from the app floating window continues the same room session.
    // Resetting the timer here extended an existing sleep session and also
    // forced a second audio-mode transition during route construction.
    if (!resumesCurrentSession) {
      unawaited(
        LiveAudioService.configureSleepTimer(
          enabled: autoStartAsmr,
          minutes: SettingsService.to.app.asmrSleepMinutes.v,
        ),
      );
    }

    _initControllers();
    _danmakuPresentationRecovery = DanmakuPresentationRecovery(
      isBlocked: () => GlobalPlayerService.instance.player.isCompactModeActive,
      canRecover: () {
        if (isClosed || _ownerClosed) return false;
        return state.value.room.success && state.value.room.detail != null;
      },
      recover: _recoverDanmakuAfterPresentation,
    );
    WidgetsBinding.instance.addObserver(this);
    _wasInSystemPip = manager.isInPip.value;
    _pipStateWorker = ever<bool>(manager.isInPip, (isInPip) {
      final returnedFromPip = _wasInSystemPip && !isInPip;
      _wasInSystemPip = isInPip;
      if (returnedFromPip) _restoreDanmakuPresentation();
    });
    _initTab();

    // This observable is owned by the application-wide SettingsService. Keep
    // and dispose its Worker explicitly; otherwise every closed room remains
    // reachable through the global Rx callback together with its 500-message
    // history, player controller and render caches.
    _screenKeepOnWorker = ever(SettingsService.to.app.enableScreenKeepOn, (_) => _updateWakelock());

    _updateWakelock();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden || state == AppLifecycleState.detached) {
      _wasBackgrounded = true;
      return;
    }
    if (state != AppLifecycleState.resumed || !_wasBackgrounded) return;
    _wasBackgrounded = false;
    if (!GlobalPlayerService.instance.player.isInPip.value) {
      _restoreDanmakuPresentation();
    }
  }

  void _restoreDanmakuPresentation() {
    if (isClosed || _ownerClosed) return;
    // The portrait list is removed from the tree while LivePlayContent renders
    // the native PiP surface, so a list-local PiP worker never observes the
    // complete true -> false transition. Publish the restore from this
    // persistent controller and flush any batch that was waiting when the
    // Activity changed presentation.
    flushDanmakuMessages();
    danmakuPresentationRevision.value++;
    _danmakuPresentationRecovery.request();
  }

  Future<void> _recoverDanmakuAfterPresentation() async {
    final detail = state.value.room.detail;
    if (detail == null || !state.value.room.success || isClosed || _ownerClosed) return;
    try {
      await danmakuController.recoverRoomConnection(detail);
    } catch (error, stackTrace) {
      developer.log(
        'Danmaku recovery after PiP/foreground failed',
        name: 'LivePlayController',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  void _initControllers() {
    timerController = Get.put(TimerController(onEnded: _onRoomPlaybackTimerEnded), tag: 'timer-$_controllerTag');
    danmakuController = Get.put(DanmakuController(this), tag: 'danmaku-$_controllerTag');
    playerController = Get.put(PlayerController(this), tag: 'player-$_controllerTag');

    playerController.initSite(currentSite);

    danmakuController.initDanmaku(currentSite.liveSite.getDanmaku());
  }

  void _initTab() {
    tabController = TabController(length: tabs.length, vsync: this, animationDuration: livePoolTabTransitionDuration);
  }

  bool _initialLoadStarted = false;

  /// 页面推入转场结束后再开始取房间数据和取流。
  ///
  /// 房间初始化会触发插件调用、状态写入和整页布局切换；这些和转场动画抢
  /// UI 线程时页面切进来会掉帧。由 [LivePlayPage] 在转场结束后调用一次。
  void startInitialLoad() {
    if (_initialLoadStarted || isClosed || _ownerClosed) return;
    _initialLoadStarted = true;
    Future.microtask(_initCore);
  }

  Future<void> _initCore() async {
    final restored = _reentrySession;
    if (restored != null) {
      _reentrySession = null;
      await _resumeCurrentRoomSession(restored);
      _preloadEmojiInBackground();
      return;
    }

    // Emoji resources are presentation data. Keeping their disk/network work
    // off the playback critical path makes a cold room start as soon as its
    // detail and play URL are available.
    _preloadEmojiInBackground();
    await onInitPlayerState();
  }

  Future<void> _updateWakelock() async {
    final shouldKeepOn = SettingsService.to.app.enableScreenKeepOn.v;

    WakelockPlus.enabled.then((isEnabled) {
      if (isEnabled != shouldKeepOn) {
        WakelockPlus.toggle(enable: shouldKeepOn);
      }
    });
  }

  void _preloadEmojiInBackground() {
    unawaited(
      _preloadEmoji().catchError((Object error, StackTrace stackTrace) {
        developer.log('Emoji preload failed', name: 'LivePlayController', error: error, stackTrace: stackTrace);
      }),
    );
  }

  Future<void> _preloadEmoji() async {
    emojiCache.clear();
    await EmojiManager().preload(site, Sites.danmakuCapability(site)?.parseDanmakuEmoji);
  }

  Future<void> _resumeCurrentRoomSession(RoomSessionSnapshot session) async {
    final controller = await playerController.attachCurrentSession(session);
    if (controller == null || isClosed) {
      // The native player disappeared between the floating-window tap and route
      // construction. Fall back to the normal bounded room initialization.
      await onInitPlayerState();
      return;
    }

    updateRoom(liveroom: session.room, isLiving: session.isLiving, success: true, isLoading: false, loadError: null);
    await _syncDanmakuConnection(session.room);
    unawaited(_refreshResumedRoomMetadata(session.room));
  }

  Future<void> _refreshResumedRoomMetadata(LiveRoom previous) async {
    final roomId = previous.roomId;
    final platform = previous.platform;
    if (roomId == null || platform == null) return;
    try {
      final fetched = await currentSite.liveSite.getRoomDetail(previous);
      if (isClosed) return;
      final current = state.value.room.detail;
      if (current?.roomId != roomId || current?.platform != platform) return;
      // A request-error fallback is pending, not a newer broadcast state.
      // Keep the attached player and its last known room while it plays.
      if (fetched.isLiveStatusPending) return;
      final refreshed = fetched.withAudienceFallbackFrom(current!);
      final isLiving = refreshed.isPlayableNow;
      updateRoom(liveroom: refreshed, isLiving: isLiving, success: true, isLoading: false);
    } catch (error, stackTrace) {
      // The already-playing session stays usable when a metadata refresh fails.
      developer.log(
        'Re-entered room metadata refresh failed',
        name: 'LivePlayController',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// A metadata retry on the same room is not a new paid-message session.
  /// Keep already delivered messages until they expire or the room changes.
  @visibleForTesting
  void beginRoomMetadataLoad() => updateRoom(isLoading: true, loadError: null);

  @override
  void updateRoom({
    LiveRoom? liveroom,
    bool? isLiving,
    bool? success,
    bool? isLoading,
    String? loadError,
    String? webPlaybackUrl,
  }) {
    final RoomState current = state.value.room;
    final bool roomChanged = liveroom != null && !(current.detail?.hasSameIdentity(liveroom) ?? false);
    state.value = state.value.copyWith(
      room: current.copyWith(
        detail: liveroom,
        isLiving: isLiving,
        success: success,
        isLoading: isLoading,
        loadError: loadError,
        // 换房间时上一间房的网页地址必须清掉，否则新房间会继续放旧房间的内容。
        webPlaybackUrl: webPlaybackUrl ?? (roomChanged ? '' : current.webPlaybackUrl),
      ),
    );
  }

  @override
  void updatePlayer({
    VideoController? videoController,
    bool clearVideoController = false,
    List<LivePlayQuality>? qualites,
    int? currentQuality,
    List<String>? playUrls,
    Map<String, HlsSourceQueryPolicy>? sourceQueryPolicies,
    Map<String, LiveStreamFacts>? streamFacts,
    OwnedPlaybackSource? ownedSource,
    bool clearOwnedSource = false,
    int? currentLineIndex,
    bool? isCurrentRoomAudioOnly,
    bool? hasUseDefaultResolution,
  }) {
    state.value = state.value.copyWith(
      player: state.value.player.copyWith(
        // Nullable optional parameters cannot distinguish "not supplied" from
        // "clear this field". Passing the default null on every unrelated
        // player-state update used to remove the live VideoController; toggling
        // audio mode therefore replaced the room with a permanent loading page.
        videoController: resolveVideoControllerUpdate(
          current: state.value.player.videoController,
          next: videoController,
          clear: clearVideoController,
        ),
        qualites: qualites,
        currentQuality: currentQuality,
        playUrls: playUrls,
        sourceQueryPolicies: sourceQueryPolicies,
        streamFacts: streamFacts,
        ownedSource: ownedSource,
        clearOwnedSource: clearOwnedSource,
        currentLineIndex: currentLineIndex,
        isCurrentRoomAudioOnly: isCurrentRoomAudioOnly,
        hasUseDefaultResolution: hasUseDefaultResolution,
      ),
    );
  }

  @override
  void updateUI({VideoMode? screenMode, int? refreshKey, bool? isMenuOpen, int? closeTimes, bool? closeTimeFlag}) {
    state.value = state.value.copyWith(
      ui: state.value.ui.copyWith(
        screenMode: screenMode,
        refreshKey: refreshKey,
        isMenuOpen: isMenuOpen,
        closeTimes: closeTimes,
        closeTimeFlag: closeTimeFlag,
      ),
    );
  }

  Future<void> _onRoomPlaybackTimerEnded() async {
    updateUI(closeTimeFlag: false);
    await GlobalPlayerService.instance.player.pause();
    await LiveAudioService.stop();
    ToastUtil.show(i18n('room_playback_timer_finished'));
  }

  /// Applies the headphone action to this room only. Restoring video also
  /// ends an automatically started ASMR timer, while manually entering audio
  /// mode does not implicitly create a sleep session.
  @override
  Future<void> setCurrentRoomAudioOnlyFromUser(bool value) async {
    if (!value && _asmrSessionActive) {
      _asmrSessionActive = false;
      // Stopping the sleep timer updates its in-memory state synchronously, but
      // the Android keep-alive channel may answer slowly on a busy vendor ROM.
      // Keep that platform cleanup out of the native video-track transition so
      // restoring video never waits behind the foreground service.
      unawaited(
        LiveAudioService.configureSleepTimer(
          enabled: false,
          minutes: SettingsService.to.app.asmrSleepMinutes.v,
        ).catchError((Object error, StackTrace stackTrace) {
          developer.log(
            'Sleep timer cleanup failed during video restore',
            name: 'LivePlayController',
            error: error,
            stackTrace: stackTrace,
          );
        }),
      );
    }
    await playerController.changeCurrentRoomAudioOnly(value);
  }

  void updateTimerFlag(bool flag) {
    updateUI(closeTimeFlag: flag);
    timerController.toggleTimer(flag, state.value.ui.closeTimes);
  }

  void updateTimerTimes(int times) {
    updateUI(closeTimes: times);
    if (state.value.ui.closeTimeFlag) {
      timerController.toggleTimer(true, times);
    }
  }

  /// Commits the timer editor draft as one state/timer transaction.
  ///
  /// Applying duration and enabled state through the two legacy setters can
  /// restart an existing timer twice, while changing the switch inside a
  /// dialog used to mutate the live session even when the user cancelled.
  void applyRoomPlaybackTimer({required bool enabled, required int minutes}) {
    final normalizedMinutes = minutes.clamp(1, AppSettingsController.maxSleepMinutes).toInt();
    updateUI(closeTimes: normalizedMinutes, closeTimeFlag: enabled);
    timerController.toggleTimer(enabled, normalizedMinutes);
  }

  Future<LiveRoom> onInitPlayerState({
    ReloadDataType reloadDataType = ReloadDataType.refresh,
    int line = 0,
    bool isReCalculate = true,
  }) async {
    // Keep one immutable request snapshot. Reading state again after the
    // platform request completes can merge an old response with a newly opened
    // room before the epoch fence has a chance to reject it.
    final requestedRoom = state.value.room.detail;
    final roomId = requestedRoom?.roomId;
    final requestedPlatform = requestedRoom?.platform;
    if (requestedRoom == null || roomId == null || requestedPlatform == null) return LiveRoom();
    final loadEpoch = ++_roomLoadEpoch;

    beginRoomMetadataLoad();
    nativeTrace('[room] init start $requestedPlatform/$roomId reload=${reloadDataType.name}');

    // 只有网页播放器能播的插件房间（例如小心心）：直接拿网页地址起播，
    // 跳过房间详情、播放信息、弹幕这些前置请求——它们对这类房间只会多绕几趟，
    // 最后还是给不出可播地址。
    final Object liveSite = currentSite.liveSite;
    if (liveSite is AngelPluginLiveSite) {
      final String? webUrl = await liveSite.externalPlaybackUrl(requestedRoom);
      if (isClosed) return LiveRoom();
      if (webUrl != null && webUrl.isNotEmpty) {
        nativeTrace('[room] web playback direct');
        updateRoom(liveroom: requestedRoom, success: true, isLoading: false, webPlaybackUrl: webUrl);
        return requestedRoom;
      }
    }

    try {
      final fetchedRoom = await currentSite.liveSite.getRoomDetail(requestedRoom);
      nativeTrace('[room] detail ok live=${fetchedRoom.isPlayableNow} pending=${fetchedRoom.isLiveStatusPending}');

      var liveRoom = fetchedRoom.withAudienceFallbackFrom(requestedRoom);
      liveRoom = liveRoom.fillFromDetail(requestedRoom);
      if (!isRoomLoadCurrent(loadEpoch, liveRoom)) return liveRoom;
      updateRoom(liveroom: liveRoom);

      if (currentSite.id == Sites.iptvSite) {
        await _initIptvPlayer(liveRoom, loadEpoch: loadEpoch);
        return liveRoom;
      }

      _handleCurrentLineAndQuality(reloadDataType, line, isReCalculate);

      if (liveRoom.isLiveStatusPending) {
        _handleUnknownStatus();
        return liveRoom;
      }

      final liveStatus = liveRoom.isPlayableNow;

      if (liveStatus) {
        unawaited(getSuperChatMessage(liveRoom, loadEpoch: loadEpoch));
        await _handleLiveRoom(liveRoom, loadEpoch: loadEpoch);
      } else {
        await _handleNotLiveRoom(liveRoom);
      }

      updateRoom(isLoading: false);
      return liveRoom;
    } catch (e) {
      nativeTrace('[room] load FAILED ${e.runtimeType}: $e');
      if (!isRoomLoadCurrent(loadEpoch, requestedRoom)) return LiveRoom();
      developer.log('Room load failed: $e', name: 'LivePlayController');
      updateRoom(isLoading: false, loadError: e.toString());
      ToastUtil.show(i18n('get_room_info_failed_retry'));
      return LiveRoom();
    }
  }

  @override
  bool isRoomLoadCurrent(int epoch, LiveRoom liveroom) {
    final roomId = liveroom.roomId ?? '';
    final platform = liveroom.platform ?? '';
    final current = state.value.room.detail;
    return epoch == _roomLoadEpoch && current?.roomId == roomId && current?.platform == platform;
  }

  void invalidateRoomLoad() => _roomLoadEpoch++;

  Future<void> _handleLiveRoom(LiveRoom liveRoom, {required int loadEpoch}) async {
    updateRoom(isLiving: true, success: false);

    try {
      nativeTrace('[room] getPlayQualites start');
      await playerController.getPlayQualites();
      nativeTrace('[room] getPlayQualites done');
      if (loadEpoch != _roomLoadEpoch) return;

      if (liveRoom.platform != Sites.iptvSite) {
        await _addRoomToHistory(liveRoom);
        await _updateFavoriteRoomSnapshot(liveRoom);
      }

      nativeTrace('[room] danmaku connect start');
      await _syncDanmakuConnection(liveRoom);
      nativeTrace('[room] danmaku connect done');
    } catch (error, stackTrace) {
      nativeTrace('[room] init FAILED ${error.runtimeType}: $error');
      developer.log(
        'Live room initialization failed (${error.runtimeType})',
        name: 'LivePlayController',
        stackTrace: stackTrace,
      );
      if (liveRoom.isRestricted) {
        ToastUtil.show(roomStateMessage(liveRoom));
      }
      updateRoom(success: false);
    }
  }

  Future<void> _syncDanmakuConnection(LiveRoom liveRoom) async {
    const except = [Sites.iptvSite, Sites.ccSite];
    final danmakuSettings = SettingsService.to.danmaku;
    final shouldConnectDanmaku = !danmakuSettings.hideDanmaku.v;
    if (!except.contains(liveRoom.platform) && shouldConnectDanmaku) {
      await danmakuController.connectRoom(liveRoom);
    } else {
      await danmakuController.stopDanmaku();
    }
  }

  Future<void> _handleNotLiveRoom(LiveRoom liveRoom) async {
    unawaited(danmakuController.stopDanmaku());
    clearSuperChats();
    updateRoom(success: false, isLiving: false);
    setNormalScreen();
    GlobalPlayerService.instance.player.isSystemFullscreen.value = false;
    GlobalPlayerService.instance.player.isWindowFullscreen.value = false;
    GlobalPlayerService.instance.player.isWebFullscreen.value = false;
    if (liveRoom.platform != Sites.iptvSite) {
      await _updateFavoriteRoomSnapshot(liveRoom);
    }
    ToastUtil.show(roomStateMessage(liveRoom));
    _restoreQualityAndLines();
  }

  Future<void> _updateFavoriteRoomSnapshot(LiveRoom liveroom) async {
    try {
      if (await FavoriteRoomController.to.updateRoomDurably(liveroom)) {
        EventBus.instance.emit('refresh_room_changed', true);
      }
    } catch (error, stackTrace) {
      developer.log(
        'Persist favorite room refresh failed',
        name: 'LivePlayController',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _addRoomToHistory(LiveRoom liveroom) async {
    try {
      await HistoryController.to.addRoomToHistoryDurably(liveroom);
    } catch (error, stackTrace) {
      developer.log('Persist room history failed', name: 'LivePlayController', error: error, stackTrace: stackTrace);
    }
  }

  void _handleUnknownStatus() {
    settleUnknownRoomMetadata();
    final message = unknownRoomStatusMessage(state.value.room.detail);
    if (state.value.player.hasPlaybackSource) {
      if (Get.currentRoute == '/live_play') ToastUtil.show(message);
      return;
    }
    unawaited(danmakuController.stopDanmaku());
    if (Get.currentRoute == '/live_play') {
      ToastUtil.show(message);
      setNormalScreen();
      GlobalPlayerService.instance.player.isSystemFullscreen.value = false;
      GlobalPlayerService.instance.player.isWindowFullscreen.value = false;
      GlobalPlayerService.instance.player.isWebFullscreen.value = false;
      unawaited(MobileManager.exitWebFullscreen());
    }
  }

  @visibleForTesting
  void settleUnknownRoomMetadata() {
    final hasPlaybackSource = state.value.player.hasPlaybackSource;
    updateRoom(
      isLiving: hasPlaybackSource,
      success: hasPlaybackSource,
      isLoading: false,
      loadError: unknownRoomStatusMessage(state.value.room.detail),
    );
  }

  void _handleCurrentLineAndQuality(ReloadDataType reloadDataType, int line, bool isReCalculate) {
    if (reloadDataType == ReloadDataType.changeLine && isReCalculate && state.value.player.hasPlaybackSource) {
      final newLineIndex = (state.value.player.currentLineIndex + 1) % state.value.player.lineCount;
      updatePlayer(currentLineIndex: newLineIndex);
    }
  }

  Future<IptvPlaybackSwitchResult> _initIptvPlayer(LiveRoom liveRoom, {required int loadEpoch}) async {
    final link = liveRoom.link?.trim() ?? '';
    if (link.isEmpty || liveRoom.normalizedRoomId.isEmpty) {
      if (isRoomLoadCurrent(loadEpoch, liveRoom)) {
        updateRoom(success: false, isLoading: false, loadError: i18n('invalid_play_url'));
        ToastUtil.show(i18n('invalid_play_url'));
      }
      return IptvPlaybackSwitchResult.failed;
    }

    updatePlayer(qualites: [LivePlayQuality(quality: '原画')], currentQuality: 0, currentLineIndex: 0);

    final started = await _switchToUrl(link, expectedRoom: liveRoom);
    if (!isRoomLoadCurrent(loadEpoch, liveRoom)) {
      return IptvPlaybackSwitchResult.superseded;
    }

    try {
      await danmakuController.stopDanmaku();
    } catch (error, stackTrace) {
      developer.log('IPTV danmaku cleanup failed', name: 'LivePlayController', error: error, stackTrace: stackTrace);
    }
    return started;
  }

  void _restoreQualityAndLines() {
    updatePlayer(playUrls: [], currentLineIndex: 0, qualites: [], currentQuality: 0);
  }

  /// Closing the old native player also ends ownership of its selected media.
  /// A failed detail lookup for the next room must not reuse that old source.
  @visibleForTesting
  void clearClosedPlaybackSource() => _restoreQualityAndLines();

  Future<void> switchRoom(LiveRoom newRoom) async {
    // Fence any room-detail/play-quality request that was started before this
    // switch. Its late result must not restore the previous room or socket.
    invalidateRoomLoad();
    _iptvPlaybackEpoch++;
    playerController.invalidateLoad();
    cancelPendingLocalMessages();
    final sameRoom =
        state.value.room.detail?.roomId == newRoom.roomId && state.value.room.detail?.platform == newRoom.platform;

    if (!sameRoom) {
      clearDanmakuMessages();
      await danmakuController.stopDanmaku();
    }

    final manager = GlobalPlayerService.instance.player;
    await manager.close();

    updateRoom(success: false, isLiving: true);
    await playerController.destroyPlayer();
    clearClosedPlaybackSource();
    clearSuperChats();

    updatePlayer(hasUseDefaultResolution: false);
    updateUI(refreshKey: 0);

    final autoStartAsmr = Platform.isAndroid && SettingsService.to.app.enableAsmrSleepMode.v;
    _asmrSessionActive = autoStartAsmr;
    await LiveAudioService.configureSleepTimer(
      enabled: autoStartAsmr,
      minutes: SettingsService.to.app.asmrSleepMinutes.v,
    );
    updatePlayer(isCurrentRoomAudioOnly: autoStartAsmr);

    updateRoom(liveroom: newRoom);
    currentSite = Sites.of(newRoom.platform!);
    playerController.initSite(currentSite);

    if (!sameRoom) {
      await danmakuController.replaceDanmaku(currentSite.liveSite.getDanmaku());
    }

    await EmojiManager.instance.preload(
      newRoom.platform!,
      Sites.danmakuCapability(newRoom.platform)?.parseDanmakuEmoji,
    );

    await onInitPlayerState(
      reloadDataType: newRoom.platform == Sites.bilibiliSite ? ReloadDataType.changeLine : ReloadDataType.refresh,
    );
  }

  Future<void> setResolution(ReloadDataType reloadDataType, int qualityIndex, int lineIndex) async {
    await playerController.switchStreamSelection(
      type: reloadDataType,
      qualityIndex: qualityIndex,
      lineIndex: lineIndex,
    );
  }

  Future<void> openNaviteAPP() async {
    if (_ownerClosed || _externalOpenInFlight) return;
    final detail = state.value.room.detail;
    if (detail == null) return;
    final roomId = detail.roomId;
    bool isCurrent() => !_ownerClosed && identical(state.value.room.detail, detail) && detail.roomId == roomId;
    _externalOpenInFlight = true;
    try {
      final result = await RoomExternalOpener.open(
        site: site,
        liveroom: detail,
        android: Platform.isAndroid,
        isCurrent: isCurrent,
        onBrowserFallback: () => ToastUtil.show(i18n('open_app_failed_fallback_browser')),
      );
      if (!isCurrent()) return;
      if (result == RoomExternalOpenResult.unavailable) {
        ToastUtil.show(i18n('open_room_external_unavailable'));
      } else if (result == RoomExternalOpenResult.failed) {
        ToastUtil.show(i18n('open_room_external_failed'));
      }
    } finally {
      _externalOpenInFlight = false;
    }
  }

  Future<IptvPlaybackSwitchResult> startCatchUp({required String catchUpUrl, int? startTime, int? endTime}) async {
    final currentRoom = state.value.room.detail;
    final normalizedUrl = catchUpUrl.trim();
    if (currentRoom == null || currentRoom.normalizedRoomId.isEmpty || normalizedUrl.isEmpty) {
      return IptvPlaybackSwitchResult.failed;
    }

    final updatedRoom = currentRoom.copyWith(
      catchUpUrl: normalizedUrl,
      isCatchUp: true,
      catchUpStart: startTime,
      catchUpEnd: endTime,
    );

    updateRoom(liveroom: updatedRoom);
    return _switchToUrl(normalizedUrl, expectedRoom: updatedRoom);
  }

  Future<IptvPlaybackSwitchResult> returnToLive() async {
    final currentRoom = state.value.room.detail;
    final liveUrl = currentRoom?.link?.trim() ?? '';
    if (currentRoom == null || currentRoom.normalizedRoomId.isEmpty || liveUrl.isEmpty) {
      return IptvPlaybackSwitchResult.failed;
    }
    if (!currentRoom.isCatchUpActive) {
      return IptvPlaybackSwitchResult.started;
    }

    final liveRoom = currentRoom.withoutCatchUp();
    updateRoom(liveroom: liveRoom);
    return _switchToUrl(liveUrl, expectedRoom: liveRoom);
  }

  Future<IptvPlaybackSwitchResult> _switchToUrl(String url, {required LiveRoom expectedRoom}) async {
    final playbackEpoch = ++_iptvPlaybackEpoch;
    updateRoom(success: false, isLoading: true, loadError: null);
    updatePlayer(playUrls: [url], currentLineIndex: 0);
    try {
      final injectedStarter = _iptvPlayerStarter;
      final started = injectedStarter != null
          ? await injectedStarter(expectedRoom)
          : await playerController.setDirectPlayer(liveroom: expectedRoom, site: currentSite) != null;
      if (!_isIptvPlaybackCurrent(playbackEpoch, expectedRoom)) {
        return IptvPlaybackSwitchResult.superseded;
      }
      if (!started) {
        updateRoom(success: false, isLoading: false, loadError: i18n('play_video_failed'));
        return IptvPlaybackSwitchResult.failed;
      }
      updateRoom(success: true, isLoading: false, loadError: null);
      return IptvPlaybackSwitchResult.started;
    } catch (error, stackTrace) {
      developer.log(
        'IPTV direct player start failed',
        name: 'LivePlayController',
        error: error,
        stackTrace: stackTrace,
      );
      if (!_isIptvPlaybackCurrent(playbackEpoch, expectedRoom)) {
        return IptvPlaybackSwitchResult.superseded;
      }
      updateRoom(success: false, isLoading: false, loadError: i18n('play_video_failed'));
      rethrow;
    }
  }

  bool _isIptvPlaybackCurrent(int playbackEpoch, LiveRoom expectedRoom) {
    final currentRoom = state.value.room.detail;
    return !_ownerClosed &&
        !isClosed &&
        playbackEpoch == _iptvPlaybackEpoch &&
        currentRoom?.normalizedRoomId == expectedRoom.normalizedRoomId &&
        currentRoom?.normalizedPlatformId == expectedRoom.normalizedPlatformId &&
        currentRoom?.catchUpUrl == expectedRoom.catchUpUrl;
  }

  Future<void> _disposeNormalRouteResources() async {
    try {
      // A normal route pop is not a floating-player handoff. Explicitly stop
      // the global source so decoder/network workers do not survive on the
      // home page. LivePlayerFacade keeps a short reopen grace window and then
      // releases the native player completely.
      await GlobalPlayerService.instance.player.close();
    } finally {
      try {
        await disposeAppFloatingResources();
      } finally {
        _releaseChildControllers();
        _closeReactiveState();
      }
    }
  }

  void _releaseChildControllers() {
    if (_childControllersReleased) return;
    _childControllersReleased = true;
    Get.delete<TimerController>(tag: 'timer-$_controllerTag', force: true);
    Get.delete<DanmakuController>(tag: 'danmaku-$_controllerTag', force: true);
    Get.delete<PlayerController>(tag: 'player-$_controllerTag', force: true);
  }

  void _closeReactiveState() {
    if (_reactiveStateClosed) return;
    _reactiveStateClosed = true;
    state.close();
  }

  @override
  void onClose() {
    SystemBackBridge.removePresentationHandler(handleSystemBackPresentation);
    _ownerClosed = true;
    _roomLoadEpoch++;
    _iptvPlaybackEpoch++;
    WidgetsBinding.instance.removeObserver(this);
    _pipStateWorker?.dispose();
    _screenKeepOnWorker?.dispose();
    _danmakuPresentationRecovery.dispose();
    playerController.invalidateLoad();
    disposeDanmakuFeed();
    tabController.dispose();
    disposePresentationState();

    final keepForAppFloating = GlobalPlayerService.instance.player.shouldKeepDanmakuForAppFloating;
    if (!keepForAppFloating) {
      unawaited(_disposeNormalRouteResources());
    }
    super.onClose();
  }
}
