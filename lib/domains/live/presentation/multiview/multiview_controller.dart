import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:livepool/core/index.dart';
import 'package:flame_barrage/flame_barrage.dart';
import 'package:livepool/core/models/live_play_quality.dart';
import 'package:livepool/shared/platforms/live_site.dart';
import 'package:livepool/shared/platforms/live_danmaku.dart';
import 'package:livepool/domains/live/data/stream/flv_splice_relay.dart';
import 'package:media_core/media_core.dart' as mc;
import 'package:media_core_media_kit/media_core_media_kit.dart';
import 'package:media_core_multiview/media_core_multiview.dart' as wall;
import 'package:livepool/shared/platforms/live_quality_discovery.dart';
import 'package:livepool/domains/live/domain/live_input_playback_binder.dart';
import 'package:livepool/core/player/kernel/player_kernel_service.dart';
import 'package:livepool/core/player/kernel/open_volume.dart';
import 'package:livepool/core/player/kernel/owned_input_opener.dart';
import 'package:livepool/domains/live/presentation/multiview/models/multiview_models.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/player_controller.dart';
import 'package:livepool/domains/live/presentation/multiview/danmaku/multiview_danmaku_session.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/domain/global_player_service.dart';
import 'package:livepool/domains/live/domain/playback_source_interceptor.dart';

typedef MultiviewStreamResolver = Future<MultiviewStreamSource> Function(
  LiveRoom liveroom, {
  required bool preferLowest,
});

typedef MultiviewGlobalPauseHook = Future<void> Function();

typedef MultiviewWallVideoResolver = VideoController? Function(int cellIndex, String playerId);

/// Loads and saves the per-room volume used by multiview.
typedef MultiviewRoomVolumeLoader = double Function(LiveRoom liveroom);
typedef MultiviewRoomVolumeSaver = Future<void> Function(LiveRoom liveroom, double volume);

class MultiviewController extends GetxController {
  MultiviewController({
    this._streamResolver,
    Site Function(String)? siteFor,
    MultiviewGlobalPauseHook? pauseGlobalPlayback,
    MultiviewDanmakuEngineFactory? danmakuEngineFactory,
    MultiviewRoomVolumeLoader? roomVolumeLoader,
    MultiviewRoomVolumeSaver? roomVolumeSaver,
    int? maxCellCount,
    this.frameStallTimeout = const Duration(seconds: 10),
    bool Function()? isFramePresentationVisible,
    this.frameWatchdogElapsed,
    wall.MultiviewController? wallController,
    this.cellInterceptorFactory,
    this.wallVideoResolver,
  }) : _injectedWall = wallController,
       _siteFor = siteFor ?? Sites.of,
       _pauseGlobalPlayback = pauseGlobalPlayback ?? _defaultPauseGlobalPlayback,
       _danmakuEngineFactory = danmakuEngineFactory ?? _defaultDanmakuEngineFactory,
       _roomVolumeLoader = roomVolumeLoader ?? _defaultRoomVolumeLoader,
       _roomVolumeSaver = roomVolumeSaver ?? _defaultRoomVolumeSaver,
       maxCellCount = maxCellCount ?? maxCells {
    if (this.maxCellCount < MultiviewLayout.focus.capacity || this.maxCellCount > maxCells) {
      throw ArgumentError.value(this.maxCellCount, 'maxCellCount', 'must be between 4 and $maxCells');
    }
  }

  static const int maxCells = 9;

  final int maxCellCount;
  final Duration frameStallTimeout;
  final Duration Function()? frameWatchdogElapsed;

  Future<MultiviewStreamSource> _defaultStreamResolver(
    LiveRoom liveroom, {
    required bool preferLowest,
    required LiveQualityDiscoveryScope discoveryScope,
  }) => resolveStreamForSite(
    liveroom,
    site: _siteFor(liveroom.platform!),
    preferLowest: preferLowest,
    discoveryScope: discoveryScope,
  );

  @visibleForTesting
  static Future<MultiviewStreamSource> resolveStreamForSite(
    LiveRoom liveroom, {
    required Site site,
    required bool preferLowest,
    LiveInputPlaybackBinder bindOwnedInput = bindLiveInputForPlayback,
    LiveQualityDiscoveryScope? discoveryScope,
  }) async {
    discoveryScope?.checkActive();
    final platform = liveroom.platform!;
    final liveSite = site.liveSite;
    final detail = liveSite is LiveSiteRecordRoomResolver
        ? await (liveSite as LiveSiteRecordRoomResolver).getRoomDetailForRecording(liveroom)
        : await liveSite.getRoomDetail(liveroom);
    discoveryScope?.checkActive();
    if (detail.isExplicitlyOfflineNow) {
      throw MultiviewRoomOffline(detail);
    }
    if (!detail.isPlayableNow) {
      throw StateError('multiview: room status is ${detail.effectiveLiveStatus.name} for $platform/${liveroom.roomId}');
    }
    final qualities = discoveryScope == null
        ? await liveSite.discoverPlayQualities(liveroom: detail)
        : await discoveryScope.discover(liveSite, detail);
    if (qualities.isEmpty) {
      throw StateError('multiview: no play qualities for $platform/${liveroom.roomId}');
    }

    final qualityIndex = preferLowest ? qualities.length - 1 : 0;
    Future<MultiviewStreamSource> loadQuality(LivePlayQuality quality) async {
      final resolution = await site.liveSite.resolvePlayUrls(liveroom: detail, quality: quality);
      final nextUrls = resolution.urls;
      if (!resolution.hasSources) {
        throw StateError('multiview: no play urls for $platform/${liveroom.roomId} @ ${quality.quality}');
      }
      final applied = resolveAppliedPlayQuality(qualities: qualities, requested: quality, resolution: resolution);
      final choices = List<LivePlayQuality>.unmodifiable([
        for (final choice in qualities)
          choice.selectionId == applied.selectionId ? applied : choice.withPlaybackUnconfirmed(false),
      ]);
      final appliedIndex = choices.indexWhere((choice) => choice.selectionId == applied.selectionId);
      final recipe = resolution.inputRecipe;
      if (recipe != null) {
        return MultiviewStreamSource.owned(
          source: bindOwnedInput(recipe),
          detail: detail,
          qualities: choices,
          qualityIndex: appliedIndex < 0 ? qualityIndex : appliedIndex,
        );
      }
      final headers = await PlayerController.resolvePlaybackHeaders(site: site, liveroom: detail);
      return MultiviewStreamSource(
        url: nextUrls.first,
        headers: Map.unmodifiable(headers),
        detail: detail,
        lines: List.unmodifiable(nextUrls),
        qualities: choices,
        qualityIndex: appliedIndex < 0 ? qualityIndex : appliedIndex,
        leaseFor: _leaseLookup(site, detail, applied, nextUrls),
        sourceQueryPolicies: resolution.sourceQueryPolicies,
        streamFacts: resolution.streamFacts,
      );
    }

    discoveryScope?.checkActive();
    final initial = await loadQuality(qualities[qualityIndex]);
    discoveryScope?.checkActive();
    final owned = initial.ownedSource;
    if (owned != null) {
      return MultiviewStreamSource.owned(
        source: owned,
        detail: detail,
        qualities: initial.qualities,
        qualityIndex: initial.qualityIndex,
        qualityLoader: loadQuality,
      );
    }
    return MultiviewStreamSource(
      url: initial.url,
      headers: initial.headers,
      detail: detail,
      qualities: initial.qualities,
      qualityIndex: initial.qualityIndex,
      qualityLoader: loadQuality,
      lines: initial.lines,
      lineIndex: initial.lineIndex,
      sourceQueryPolicies: initial.sourceQueryPolicies,
      streamFacts: initial.streamFacts,
      leaseFor: initial.leaseFor,
    );
  }

  static MultiviewLeaseLookup? _leaseLookup(Site site, LiveRoom liveroom, LivePlayQuality quality, List<String> lines) {
    final liveSite = site.liveSite;
    if (liveSite is! LivePlayLeaseMetadata) return null;
    final metadata = liveSite as LivePlayLeaseMetadata;
    return (url) {
      final refreshAt = metadata.getPlayUrlRefreshAt(url);
      if (!FlvSpliceRelay.appliesTo(url, refreshAt: refreshAt)) return null;
      final lineIndex = lines.indexOf(url);
      return MultiviewSourceLease(
        refreshAt: refreshAt!,
        renew: (current) async {
          final resolution = await liveSite.resolvePlayUrls(liveroom: liveroom, quality: quality);
          final urls = resolution.urls;
          if (urls.isEmpty) throw StateError('multiview: no renewed url for ${liveroom.platform}/${liveroom.roomId}');
          final next = urls[(lineIndex < 0 ? 0 : lineIndex).clamp(0, urls.length - 1)];
          return FlvLeasedSource(Uri.parse(next), refreshAt: metadata.getPlayUrlRefreshAt(next));
        },
      );
    };
  }

  static LiveDanmaku _defaultDanmakuEngineFactory(LiveRoom liveroom) {
    return Sites.of(liveroom.platform!).liveSite.getDanmaku();
  }

  static double _defaultRoomVolumeLoader(LiveRoom liveroom) => liveroom.getSavedVolume();

  static Future<void> _defaultRoomVolumeSaver(LiveRoom liveroom, double volume) {
    return liveroom.saveCurrentVolume(volume);
  }

  static Future<void> _defaultPauseGlobalPlayback() async {
    final service = GlobalPlayerService.instance;
    if (!service.initialized) return;
    final manager = service.player;
    if (manager.isAppFloatingActive) {
      await manager.closeAppFloating();
      return;
    }
    if (manager.isPlayingNow) {
      await manager.pause();
    }
  }

  final Rx<MultiviewLayout> layout = MultiviewLayout.quad.obs;

  final RxInt focusedCellIndex = 0.obs;

  final RxList<MultiviewCellState> cells = RxList<MultiviewCellState>(
    List.generate(MultiviewLayout.quad.capacity, MultiviewCellState.empty),
  );

  final RxList<bool> playingFlags = RxList<bool>(
    List.generate(MultiviewLayout.quad.capacity, (_) => false, growable: true),
  );

  void setVisibleFocusSmallCells(Iterable<int> indices) {}

  final RxInt _audioFocusIndex = 0.obs;
  final RxBool allMuted = false.obs;

  /// 固定静音接管整面墙之前用户自己是否按了整墙静音。
  bool? _mutedBeforeForcedMute;

  /// 上一次已同步到整面墙的固定静音状态，避免重复下发。
  bool _forcedMuteApplied = false;
  final RxBool smallCellsLowQuality = false.obs;

  final RxBool danmakuEnabled = false.obs;
  final BarrageController barrageController = BarrageController();

  final MultiviewStreamResolver? _streamResolver;
  final wall.MultiviewController? _injectedWall;
  final PlaybackSourceInterceptor Function()? cellInterceptorFactory;
  final MultiviewWallVideoResolver? wallVideoResolver;
  final Map<int, PlaybackSourceInterceptor> _cellInterceptors = {};
  final Site Function(String) _siteFor;
  final Map<int, LiveQualityDiscoveryScope> _discoveryScopes = {};
  final Set<Future<void>> _retiringDiscoveries = {};
  bool _closed = false;
  Timer? _recoveryTimer;
  final Map<int, DateTime> _stuckSince = {};
  final Map<int, int> _autoRetryCount = {};

  void _retireDiscovery(LiveQualityDiscoveryScope scope) {
    late final Future<void> pending;
    pending = scope.close().whenComplete(() => _retiringDiscoveries.remove(pending));
    _retiringDiscoveries.add(pending);
  }

  void _cancelDiscovery(int cellIndex) {
    final scope = _discoveryScopes.remove(cellIndex);
    if (scope != null) _retireDiscovery(scope);
  }

  final MultiviewGlobalPauseHook _pauseGlobalPlayback;
  final MultiviewDanmakuEngineFactory _danmakuEngineFactory;
  final MultiviewRoomVolumeLoader _roomVolumeLoader;
  final MultiviewRoomVolumeSaver _roomVolumeSaver;

  late final MultiviewDanmakuSession _danmakuSession = MultiviewDanmakuSession(
    engineFactory: _danmakuEngineFactory,
    onChatMessage: _forwardChatMessage,
  );

  final List<Worker> _rxWorkers = <Worker>[];

  final Map<int, MultiviewStreamSource> _sourceContexts = {};

  final Map<String, LiveRoom> _danmakuRooms = {};

  final Map<String, Future<LiveRoom>> _danmakuRoomLoads = {};

  static const int _danmakuRoomCacheLimit = 16;

  int _danmakuSyncEpoch = 0;

  String? _danmakuRoomKey;

  final Map<int, double> _volumes = {};

  wall.MultiviewController? _wall;
  StreamSubscription<wall.MultiviewSnapshot>? _wallSub;

  wall.MultiviewController get _wallController {
    final existing = _wall;
    if (existing != null) return existing;
    final forcedMute = SettingsService.to.vol.forceMute;
    final controller =
        _injectedWall ??
        wall.MultiviewController(
          players: mc.KernelPoolPlayerHost(PlayerKernelService.instance.kernel),
          config: wall.MultiviewConfig.defaults.copyWith(
            layout: _wallLayout(layout.value),
            maxCells: maxCellCount,
            // 固定静音期间整面墙以静音模式起步：否则音频焦点那一格会在
            // 开播后被音频模式重新推到 1.0，把刚刚声明的 0 冲掉。
            audioMode: forcedMute ? wall.MultiviewAudioMode.muted : wall.MultiviewAudioMode.exclusive,
          ),
        );
    _wall = controller;
    _wallSub = controller.onChanged.listen((_) => _syncFromWall());
    return controller;
  }

  static wall.MultiviewLayout _wallLayout(MultiviewLayout value) => switch (value) {
    MultiviewLayout.single => wall.MultiviewLayout.single,
    MultiviewLayout.dual => wall.MultiviewLayout.dual,
    MultiviewLayout.quad => wall.MultiviewLayout.quad,
    MultiviewLayout.nine => wall.MultiviewLayout.nine,
    MultiviewLayout.focus => wall.MultiviewLayout.nine,
  };

  int get _selectedCellIndex {
    if (cells.isEmpty) return 0;
    final selected = layout.value == MultiviewLayout.focus ? focusedCellIndex.value : _audioFocusIndex.value;
    return selected.clamp(0, cells.length - 1);
  }

  int get audioFocusIndex => _audioFocusIndex.value;

  RxInt get audioFocusIndexState => _audioFocusIndex;

  wall.MultiviewCell? wallCellAt(int index) {
    final controller = _wall;
    if (controller == null || index >= controller.cells.length) return null;
    return controller.cells[index];
  }

  bool get canAddCell => layout.value == MultiviewLayout.focus && cells.length < maxCellCount;

  @override
  void onInit() {
    super.onInit();
    unawaited(
      _pauseGlobalPlayback().catchError((Object error, StackTrace stackTrace) {
        developer.log(
          'MultiviewController: pause global playback failed',
          name: 'MultiviewController',
          error: error,
          stackTrace: stackTrace,
        );
      }),
    );
    _rxWorkers.add(
      everAll([danmakuEnabled, layout, focusedCellIndex, _audioFocusIndex], (_) => unawaited(_syncDanmakuSession())),
    );
    _rxWorkers.add(debounce(cells, (_) => unawaited(_syncDanmakuSession()), time: const Duration(milliseconds: 250)));
    _rxWorkers.add(ever(smallCellsLowQuality, (_) => unawaited(_reconcileSmallCellQualities())));
    // 固定静音是应用级开关：分屏里的每一格都必须跟着静音，
    // 也不能让人用整墙静音键把它解开。
    _forcedMuteApplied = SettingsService.to.vol.forceMute;
    if (_forcedMuteApplied) allMuted.value = true;
    _rxWorkers.add(ever(SettingsService.to.vol.globalVolumeMute, (_) => unawaited(_syncForcedMute())));
    danmakuEnabled.value = !SettingsService.to.danmaku.hideDanmaku.v;
    _rxWorkers.add(ever(danmakuEnabled, (enabled) => SettingsService.to.danmaku.hideDanmaku.value = !enabled));
    _rxWorkers.add(
      ever(SettingsService.to.danmaku.hideDanmaku, (hidden) {
        if (danmakuEnabled.value == hidden) danmakuEnabled.value = !hidden;
      }),
    );
  }

  Future<void> _reconcileSmallCellQualities() async {
    final nine = layout.value == MultiviewLayout.nine;
    if (!nine && layout.value != MultiviewLayout.focus) return;
    for (var i = 0; i < cells.length; i++) {
      if (!nine && i == focusedCellIndex.value) continue;
      final cell = cells[i];
      if (cell.status != MultiviewCellStatus.playing || cell.qualities.isEmpty) continue;
      // 九宫格每格都很小且同时解码 9 路，统一降到最低清晰度控制内存与码率。
      final targetIndex = nine || smallCellsLowQuality.value ? cell.qualities.length - 1 : 0;
      if (cell.qualityIndex == targetIndex) continue;
      await setCellQuality(i, targetIndex);
    }
  }

  Future<void> _restoreNineCellQualities() async {
    for (var i = 0; i < cells.length; i++) {
      final cell = cells[i];
      if (cell.status != MultiviewCellStatus.playing || cell.qualities.isEmpty || cell.qualityIndex == 0) continue;
      try {
        await setCellQuality(i, 0);
      } catch (error, stackTrace) {
        developer.log(
          'MultiviewController: restore quality failed for cell $i',
          name: 'MultiviewController',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
  }

  void _forwardChatMessage(LiveMessage message) {
    barrageController.send(
      BarrageItem(
        content: message.message,
        userId: message.userId,
        userName: message.userName,
        textColor: Color.fromARGB(255, message.color.r, message.color.g, message.color.b),
      ),
    );
  }

  Future<void> _syncDanmakuSession() async {
    final token = ++_danmakuSyncEpoch;
    try {
      final room = danmakuEnabled.value && cells.isNotEmpty ? cells[_selectedCellIndex].room : null;
      final platform = room?.platform;
      if (room == null || platform == null || !MultiviewDanmakuSession.isSupportedPlatform(platform)) {
        _retargetDanmakuLayer(null);
        await _danmakuSession.disconnect();
        _danmakuResyncAttempts = 0;
        return;
      }
      final ready = await _danmakuReadyRoom(room);
      if (token != _danmakuSyncEpoch) return;
      if (!MultiviewDanmakuSession.supportsRoom(ready)) {
        _retargetDanmakuLayer(null);
        await _danmakuSession.disconnect();
        _scheduleDanmakuResync(token);
        return;
      }
      _retargetDanmakuLayer(ready.identityKey);
      await _danmakuSession.connect(ready);
      if (token == _danmakuSyncEpoch && !_danmakuSession.isConnected) {
        _scheduleDanmakuResync(token);
        return;
      }
      _danmakuResyncAttempts = 0;
    } catch (error, stackTrace) {
      developer.log(
        'MultiviewController: danmaku session sync failed',
        name: 'MultiviewController',
        error: error,
        stackTrace: stackTrace,
      );
      _scheduleDanmakuResync(token);
    }
  }

  int _danmakuResyncAttempts = 0;

  void _scheduleDanmakuResync(int token) {
    if (_closed || isClosed) return;
    if (_danmakuResyncAttempts >= 3) return;
    _danmakuResyncAttempts++;
    Future<void>.delayed(const Duration(seconds: 3), () {
      if (_closed || isClosed) return;
      if (token != _danmakuSyncEpoch) return;
      unawaited(_syncDanmakuSession());
    });
  }

  void _retargetDanmakuLayer(String? key) {
    if (_danmakuRoomKey == key) return;
    _danmakuRoomKey = key;
    barrageController.clear();
  }

  Future<LiveRoom> _danmakuReadyRoom(LiveRoom room) {
    if (MultiviewDanmakuSession.supportsRoom(room)) return Future<LiveRoom>.value(room);
    final platform = room.platform;
    if (platform == null || !MultiviewDanmakuSession.isSupportedPlatform(platform)) {
      return Future<LiveRoom>.value(room);
    }
    final key = room.identityKey;
    final cached = _danmakuRooms[key];
    if (cached != null) return Future<LiveRoom>.value(cached);
    final pending = _danmakuRoomLoads[key];
    if (pending != null) return pending;
    final future = _loadDanmakuRoom(room, platform, key);
    _danmakuRoomLoads[key] = future;
    return future;
  }

  Future<LiveRoom> _loadDanmakuRoom(LiveRoom room, String platform, String key) async {
    try {
      final detail = await _siteFor(platform).liveSite.getRoomDetail(room);
      if (MultiviewDanmakuSession.supportsRoom(detail)) {
        if (_danmakuRooms.length >= _danmakuRoomCacheLimit) _danmakuRooms.clear();
        _danmakuRooms[key] = detail;
        return detail;
      }
      return room;
    } catch (error, stackTrace) {
      developer.log(
        'MultiviewController: danmaku room detail failed for $key',
        name: 'MultiviewController',
        error: error,
        stackTrace: stackTrace,
      );
      return room;
    } finally {
      _danmakuRoomLoads.remove(key);
    }
  }

  // ---------------------------------------------------------------------------
  // ---------------------------------------------------------------------------

  void _syncFromWall() {
    final controller = _wall;
    if (controller == null || _closed) return;
    final snapshot = controller.snapshot;
    for (final wallCell in snapshot.cells) {
      final index = wallCell.index;
      if (index >= cells.length) continue;
      final status = _pureStatus(wallCell);
      var playing = wallCell.isPlaying;
      switch (status) {
        case MultiviewCellStatus.playing:
          _updateCell(
            index,
            cells[index].copyWith(
              status: status,
              clearError: true,
              videoController: _wallVideo(index),
              playerHandle: _wallHandle(index),
            ),
          );
        case MultiviewCellStatus.resolving:
          if (cells[index].status == MultiviewCellStatus.empty) continue;
          _updateCell(index, cells[index].copyWith(status: status));
        case MultiviewCellStatus.error:
          final failure = wallCell.failure;
          if (failure?.message != null && cells[index].errorDetail != failure!.message) {
            developer.log(
              'MultiviewController: cell $index error (${failure.kind.name}): ${failure.message}',
              name: 'MultiviewController',
            );
          }
          _updateCell(
            index,
            cells[index].copyWith(
              status: status,
              errorKind: failure == null || failure.kind == wall.MultiviewCellFailureKind.resolveFailure
                  ? MultiviewCellErrorKind.resolveFailure
                  : MultiviewCellErrorKind.startFailure,
              errorDetail: failure?.message,
            ),
          );
        case MultiviewCellStatus.offline:
          _updateCell(index, cells[index].copyWith(status: status));
        case MultiviewCellStatus.empty:
          if (cells[index].status == MultiviewCellStatus.empty) continue;
          _updateCell(index, MultiviewCellState.empty(index)..copyWith(room: cells[index].room));
      }
      if (index < playingFlags.length && playingFlags[index] != playing) {
        playingFlags[index] = playing;
      }
    }
  }

  static MultiviewCellStatus _pureStatus(wall.MultiviewCell wallCell) => switch (wallCell.status) {
    wall.MultiviewCellStatus.empty => MultiviewCellStatus.empty,
    wall.MultiviewCellStatus.starting => MultiviewCellStatus.resolving,
    wall.MultiviewCellStatus.playing => MultiviewCellStatus.playing,
    wall.MultiviewCellStatus.paused => MultiviewCellStatus.playing,
    wall.MultiviewCellStatus.offline => MultiviewCellStatus.offline,
    wall.MultiviewCellStatus.recovering => MultiviewCellStatus.resolving,
    wall.MultiviewCellStatus.failed => MultiviewCellStatus.error,
  };

  /// Returns the kernel handle for the wall cell, used by backends whose video
  /// surface is rendered through MediaPlayerView (HarmonyOS AVPlayer).
  mc.PlayerHandle? _wallHandle(int index) {
    final controller = _wall;
    if (controller == null || index >= controller.cells.length) return null;
    final playerId = controller.cells[index].playerId;
    if (playerId == null) return null;
    if (wallVideoResolver != null) return null;
    final handle = PlayerKernelService.instance.kernel.get(mc.PlayerId(playerId));
    if (handle == null || handle.disposed) return null;
    return handle;
  }

  VideoController? _wallVideo(int index) {
    final controller = _wall;
    if (controller == null) return null;
    if (index >= controller.cells.length) return null;
    final playerId = controller.cells[index].playerId;
    if (playerId == null) return null;
    final customResolver = wallVideoResolver;
    if (customResolver != null) return customResolver(index, playerId);
    final handle = PlayerKernelService.instance.kernel.get(mc.PlayerId(playerId));
    if (handle == null || handle.disposed) return null;
    final adapter = handle.adapter;
    return adapter is MediaKitPlayerAdapter ? adapter.videoController : null;
  }

  // ---------------------------------------------------------------------------
  // ---------------------------------------------------------------------------

  Future<void> setLayout(MultiviewLayout newLayout) async {
    if (newLayout == layout.value) return;
    final capacity = newLayout.capacity;
    final controller = _wall;

    for (var i = capacity; i < cells.length; i++) {
      _cancelDiscovery(i);
      _sourceContexts.remove(i);
      _volumes.remove(i);
      await _disposeCellInterceptor(i);
      await controller?.clear(i);
    }

    while (cells.length > capacity) {
      playingFlags.removeLast();
      cells.removeLast();
    }
    while (cells.length < capacity) {
      cells.add(MultiviewCellState.empty(cells.length));
      playingFlags.add(false);
    }

    final wasNine = layout.value == MultiviewLayout.nine;
    await _visibleRelayout(controller, newLayout);
    layout.value = newLayout;
    if (newLayout == MultiviewLayout.nine) {
      unawaited(_reconcileSmallCellQualities());
    } else if (wasNine) {
      unawaited(_restoreNineCellQualities());
    }

    if (newLayout == MultiviewLayout.focus) {
      focusedCellIndex.value = _audioFocusIndex.value;
    }
    if (focusedCellIndex.value >= capacity) {
      focusedCellIndex.value = capacity - 1;
    }
    if (_audioFocusIndex.value >= capacity) {
      _refocusToFirstPlaying(fallback: 0);
    }
    unawaited(_syncDanmakuSession());
  }

  Future<void> _visibleRelayout(wall.MultiviewController? controller, MultiviewLayout newLayout) async {
    if (controller == null) return;
    final mapped = _wallLayout(newLayout);
    if (controller.config.layout == mapped) return;
    await controller.updateConfig(
      controller.config.copyWith(
        layout: mapped,
        maxCells: newLayout == MultiviewLayout.focus ? maxCellCount : mapped.capacity,
      ),
    );
  }

  Future<void> addCell() async {
    if (layout.value != MultiviewLayout.focus) {
      throw StateError('multiview: addCell is only available in focus layout');
    }
    if (!canAddCell) {
      throw StateError('multiview: cell limit reached ($maxCellCount)');
    }
    cells.add(MultiviewCellState.empty(cells.length));
    playingFlags.add(false);
  }

  Future<void> promoteCell(int cellIndex) async {
    RangeError.checkValidIndex(cellIndex, cells, 'cellIndex');
    final previousFocused = focusedCellIndex.value;
    focusedCellIndex.value = cellIndex;
    await setAudioFocus(cellIndex);
    await _wall?.setVideoFocus(cellIndex);

    if (!smallCellsLowQuality.value || layout.value != MultiviewLayout.focus) return;
    final promoted = cells[cellIndex];
    if (promoted.qualities.isNotEmpty && promoted.qualityIndex != 0) {
      await setCellQuality(cellIndex, 0);
    }
    if (previousFocused == cellIndex || previousFocused < 0 || previousFocused >= cells.length) return;
    final demoted = cells[previousFocused];
    if (demoted.qualities.isNotEmpty && demoted.qualityIndex != demoted.qualities.length - 1) {
      await setCellQuality(previousFocused, demoted.qualities.length - 1);
    }
  }

  void removeCell(int cellIndex) {
    RangeError.checkValidIndex(cellIndex, cells, 'cellIndex');
    _cancelDiscovery(cellIndex);
    _sourceContexts.remove(cellIndex);
    _volumes.remove(cellIndex);
    unawaited(_disposeCellInterceptor(cellIndex));
    if (_audioFocusIndex.value == cellIndex) {
      _refocusToFirstPlaying(fallback: cellIndex);
    }
    if (focusedCellIndex.value == cellIndex) {
      focusedCellIndex.value = _findPlayingCell() ?? 0;
    }
    _updateCell(cellIndex, MultiviewCellState.empty(cellIndex));
    unawaited(_wall?.clear(cellIndex));
    unawaited(_syncDanmakuSession());
  }

  int? _findPlayingCell() {
    for (var i = 0; i < cells.length; i++) {
      if (cells[i].status == MultiviewCellStatus.playing) return i;
    }
    return null;
  }

  Future<void> disposeAll() async {
    if (_closed || isClosed) return;
    _recoveryTimer?.cancel();
    _recoveryTimer = null;
    _stuckSince.clear();
    _autoRetryCount.clear();
    for (var i = 0; i < cells.length; i++) {
      _cancelDiscovery(i);
      _sourceContexts.remove(i);
      _volumes.remove(i);
      await _disposeCellInterceptor(i);
      if (i < playingFlags.length) playingFlags[i] = false;
      _updateCell(i, MultiviewCellState.empty(i));
    }
    await _wall?.clearAll();
    _audioFocusIndex.value = 0;
    focusedCellIndex.value = 0;
    unawaited(_syncDanmakuSession());
  }

  void _refocusToFirstPlaying({required int fallback}) {
    final playing = _findPlayingCell();
    if (playing != null) {
      _audioFocusIndex.value = playing;
      unawaited(_wallController.setAudioFocus(playing));
    } else if (_audioFocusIndex.value >= cells.length) {
      _audioFocusIndex.value = fallback.clamp(0, cells.isEmpty ? 0 : cells.length - 1);
    }
  }

  // ---------------------------------------------------------------------------
  // ---------------------------------------------------------------------------

  void _ensureRecoveryTimer() {
    if (_closed || isClosed) return;
    _recoveryTimer ??= Timer.periodic(const Duration(seconds: 5), (_) => _retryStuckCells());
  }

  /// 断网恢复或本地中继失效后，格子可能长期停在加载/错误状态。
  /// 每个格子每小时最多自动重新选台 3 次，正常出画后计数清零。
  void _retryStuckCells() {
    if (_closed || isClosed) return;
    final now = DateTime.now();
    for (var i = 0; i < cells.length; i++) {
      final state = cells[i];
      final room = state.room;
      if (room == null) {
        _stuckSince.remove(i);
        _autoRetryCount.remove(i);
        continue;
      }
      if (state.status == MultiviewCellStatus.playing ||
          state.status == MultiviewCellStatus.offline ||
          state.status == MultiviewCellStatus.empty) {
        _stuckSince.remove(i);
        _autoRetryCount.remove(i);
        continue;
      }
      if (room.isExplicitlyOfflineNow) continue;
      final since = _stuckSince.putIfAbsent(i, () => now);
      if (now.difference(since) < const Duration(seconds: 25)) continue;
      final attempts = _autoRetryCount[i] ?? 0;
      if (attempts >= 3) continue;
      _autoRetryCount[i] = attempts + 1;
      _stuckSince[i] = now;
      unawaited(assignRoom(i, room, fromFrameRecovery: true));
    }
  }

  Future<void> assignRoom(int cellIndex, LiveRoom liveroom, {bool fromFrameRecovery = false}) async {
    if (_closed || isClosed) return;
    RangeError.checkValidIndex(cellIndex, cells, 'cellIndex');
    if (!fromFrameRecovery) {
      _stuckSince[cellIndex] = DateTime.now();
      _autoRetryCount.remove(cellIndex);
    }
    _ensureRecoveryTimer();
    final targetRoom = liveroom.normalizedIdentityCopy();
    if (targetRoom.normalizedPlatformId.isEmpty || !Sites.isSupported(targetRoom.normalizedPlatformId)) {
      throw ArgumentError.value(liveroom.platform, 'room.platform', 'Unsupported live platform');
    }
    if (targetRoom.normalizedRoomId.isEmpty) {
      throw ArgumentError.value(liveroom.roomId, 'room.roomId', 'Room id is required');
    }

    _cancelDiscovery(cellIndex);
    await _teardownSlot(cellIndex);

    _updateCell(
      cellIndex,
      cells[cellIndex].copyWith(
        room: targetRoom,
        status: MultiviewCellStatus.resolving,
        clearError: true,
        clearVideoController: true,
        clearQuality: true,
      ),
    );

    if (targetRoom.isExplicitlyOfflineNow) {
      _updateCell(cellIndex, cells[cellIndex].copyWith(status: MultiviewCellStatus.offline));
      return;
    }

    final preferLowest =
        layout.value == MultiviewLayout.nine ||
        (smallCellsLowQuality.value && layout.value == MultiviewLayout.focus && cellIndex != focusedCellIndex.value);

    final MultiviewStreamSource source;
    final scope = LiveQualityDiscoveryScope();
    _discoveryScopes[cellIndex] = scope;
    try {
      source = _streamResolver != null
          ? await _streamResolver(targetRoom, preferLowest: preferLowest)
          : await _defaultStreamResolver(targetRoom, preferLowest: preferLowest, discoveryScope: scope);
    } on MultiviewRoomOffline catch (offline) {
      _updateCell(
        cellIndex,
        cells[cellIndex].copyWith(
          room: offline.room.fillFromDetail(targetRoom),
          status: MultiviewCellStatus.offline,
          clearVideoController: true,
          clearQuality: true,
        ),
      );
      return;
    } catch (error, stackTrace) {
      developer.log(
        'MultiviewController: resolve stream failed for ${targetRoom.platform}/${targetRoom.roomId}',
        name: 'MultiviewController',
        error: error,
        stackTrace: stackTrace,
      );
      _failCell(cellIndex, MultiviewCellErrorKind.resolveFailure, error.toString());
      return;
    } finally {
      if (identical(_discoveryScopes[cellIndex], scope)) _discoveryScopes.remove(cellIndex);
      await scope.close();
    }
    if (_closed || isClosed) return;

    await _assignWallCell(cellIndex, targetRoom, source);
  }

  Future<void> _assignWallCell(int cellIndex, LiveRoom targetRoom, MultiviewStreamSource source) async {
    _sourceContexts[cellIndex] = source;
    final detail = source.detail;
    if (detail != null) {
      _updateCell(cellIndex, cells[cellIndex].copyWith(room: detail.fillFromDetail(targetRoom)));
    }
    final roomVolume = _roomVolumeLoader(targetRoom).clamp(0.0, 1.0);
    _volumes[cellIndex] = roomVolume;
    try {
      await _wallController.assign(cellIndex, await _wallSource(cellIndex, source));
      _updateCell(
        cellIndex,
        cells[cellIndex].copyWith(
          qualities: source.qualities.isEmpty ? null : source.qualities,
          qualityIndex: source.qualities.isEmpty ? 0 : source.qualityIndex,
          qualityLoader: source.qualityLoader,
          headers: source.headers,
          lines: source.lines,
          lineIndex: source.lineIndex,
          sourceQueryPolicies: source.sourceQueryPolicies,
          ownedSource: source.ownedSource,
        ),
      );
    } catch (error, stackTrace) {
      developer.log(
        'MultiviewController: start playback failed for ${targetRoom.platform}/${targetRoom.roomId}',
        name: 'MultiviewController',
        error: error,
        stackTrace: stackTrace,
      );
      _sourceContexts.remove(cellIndex);
      _failCell(cellIndex, MultiviewCellErrorKind.startFailure, error.toString());
      return;
    }
    if (_closed || isClosed) return;

    try {
      // 固定静音期间把这一格显式压到 0：音频模式随后会重新计算焦点格的
      // 音量，只有格子自己的音量覆盖能压住它。房间记忆音量留在 _volumes。
      await _wallController.setCellVolume(cellIndex, SettingsService.to.vol.forceMute ? 0.0 : roomVolume);
    } catch (error, stackTrace) {
      developer.log(
        'MultiviewController: restore room volume failed',
        name: 'MultiviewController',
        error: error,
        stackTrace: stackTrace,
      );
    }

    final shouldTakeAudioFocus = layout.value != MultiviewLayout.focus || cellIndex == focusedCellIndex.value;
    if (shouldTakeAudioFocus) {
      await setAudioFocus(cellIndex);
    }
    unawaited(_syncDanmakuSession());
  }

  Future<wall.MultiviewCellSource> _wallSource(int cellIndex, MultiviewStreamSource source) async {
    final owned = source.ownedSource;
    final lease = owned == null ? source.leaseFor?.call(source.url) : null;
    final room = cells[cellIndex].room;
    final uri = owned == null ? Uri.parse(source.url) : Uri(scheme: 'owned', path: owned.identity);
    // The wall applies its audio mode only after a cell opens, so a fresh
    // engine otherwise starts at 100% and pops before the room's own volume
    // (or the wall mute) lands. Declare the start level on the source.
    final roomVolume = _volumes[cellIndex] ?? (room == null ? 1.0 : _roomVolumeLoader(room).clamp(0.0, 1.0));
    final holdsAudio =
        !SettingsService.to.vol.forceMute &&
        !allMuted.value &&
        (layout.value != MultiviewLayout.focus || cellIndex == focusedCellIndex.value);
    final metadata = <String, Object?>{
      // 手机端滑杆控制的是系统音量,音频格增益恒定 1.0(与单房间一致,
      // 否则房间记忆音量会静默减半实际响度);桌面端保留各格记忆音量。
      // 固定静音期间所有格一律按 0 开播：播放器自己的输出就是静音源，
      // 不用去改系统媒体音量。
      OpenVolume.metadataKey: holdsAudio ? (Platform.isAndroid || Platform.isIOS ? 1.0 : roomVolume) : 0.0,
      if (owned != null) kMediaKitCustomInputKey: customInputMetadataOf(owned),
    };
    final baseSource = mc.PlayerSource(
      id: mc.SourceId('multiview-$cellIndex-${owned?.identity ?? source.url.hashCode}'),
      uri: uri,
      type: mc.SourceType.live,
      protocol: owned == null ? mc.SourceProtocol.unknown : mc.SourceProtocol.custom,
      headers: mc.SourceHeaders(source.headers),
      title: room?.title,
      metadata: metadata,
    );
    final effective = await _interceptCellSource(cellIndex, baseSource, source);
    final relayed = effective.uri != baseSource.uri;
    return wall.MultiviewCellSource(
      source: mc.PlayerSource(
        id: baseSource.id,
        uri: effective.uri,
        type: baseSource.type,
        protocol: effective.protocol,
        headers: effective.headers,
        title: baseSource.title,
        metadata: baseSource.metadata,
      ),
      roomId: room?.identityKey,
      qualityLabel: source.qualities.isEmpty ? null : source.qualities[source.qualityIndex].quality,
      // 本地中继地址绑定一次拦截事务：播放卡顿重开时必须重新解析并创建新的中继，
      // 否则会复用已失效的 loopback 端口导致断网恢复后一直停在加载态。
      expiresAt: lease?.refreshAt ?? (relayed ? DateTime.now().toUtc().add(const Duration(seconds: 5)) : null),
      renew: owned == null ? _renewWallSource(cellIndex) : null,
    );
  }

  wall.MultiviewSourceRenew _renewWallSource(int cellIndex) {
    return (current) async {
      final context = _sourceContexts[cellIndex];
      if (context == null) return null;
      final loader = context.qualityLoader;
      if (loader == null) return null;
      final quality = context.qualities.isEmpty ? null : context.qualities[context.qualityIndex];
      if (quality == null) return null;
      final next = await loader(quality).timeout(const Duration(seconds: 8));
      if (next.ownedSource != null) return null;
      _sourceContexts[cellIndex] = next;
      final fresh = await _wallSource(cellIndex, next);
      _updateCell(
        cellIndex,
        cells[cellIndex].copyWith(
          qualities: next.qualities.isEmpty ? null : next.qualities,
          qualityIndex: next.qualityIndex,
          headers: next.headers,
          lines: next.lines,
          sourceQueryPolicies: next.sourceQueryPolicies,
        ),
      );
      return fresh;
    };
  }

  // ---------------------------------------------------------------------------
  // ---------------------------------------------------------------------------

  Future<void> setCellQuality(int cellIndex, int qualityIndex) async {
    RangeError.checkValidIndex(cellIndex, cells, 'cellIndex');
    final state = cells[cellIndex];
    if (state.qualities.isEmpty) {
      throw StateError('multiview: cell $cellIndex has no quality list');
    }
    if (qualityIndex < 0 || qualityIndex >= state.qualities.length) {
      throw RangeError.range(qualityIndex, 0, state.qualities.length - 1, 'qualityIndex');
    }
    if (qualityIndex == state.qualityIndex) return;

    final context = _sourceContexts[cellIndex];
    final loader = context?.qualityLoader ?? state.qualityLoader;
    if (loader == null) {
      throw StateError('multiview: cell $cellIndex has no quality loader');
    }
    final next = await loader(state.qualities[qualityIndex]);
    _sourceContexts[cellIndex] = next;
    await _wallController.assign(cellIndex, await _wallSource(cellIndex, next));
    _updateCell(
      cellIndex,
      cells[cellIndex].copyWith(
        qualities: next.qualities.isEmpty ? null : next.qualities,
        qualityIndex: next.qualities.isEmpty ? qualityIndex : next.qualityIndex,
        headers: next.headers,
        sourceQueryPolicies: next.sourceQueryPolicies,
        lines: next.lines,
        lineIndex: 0,
      ),
    );
  }

  Future<void> setCellLine(int cellIndex, int lineIndex) async {
    RangeError.checkValidIndex(cellIndex, cells, 'cellIndex');
    final state = cells[cellIndex];
    if (state.lines.isEmpty) {
      throw StateError('multiview: cell $cellIndex has no line list');
    }
    if (lineIndex < 0 || lineIndex >= state.lines.length) {
      throw RangeError.range(lineIndex, 0, state.lines.length - 1, 'lineIndex');
    }
    if (lineIndex == state.lineIndex) return;

    final context = _sourceContexts[cellIndex];
    if (context == null) {
      throw StateError('multiview: cell $cellIndex is not playing');
    }
    final switched = MultiviewStreamSource(
      url: state.lines[lineIndex],
      headers: state.headers,
      detail: context.detail,
      qualities: state.qualities,
      qualityIndex: state.qualityIndex,
      qualityLoader: context.qualityLoader,
      lines: state.lines,
      lineIndex: lineIndex,
      sourceQueryPolicies: state.sourceQueryPolicies,
      streamFacts: context.streamFacts,
      leaseFor: context.leaseFor,
    );
    _sourceContexts[cellIndex] = switched;
    await _wallController.assign(cellIndex, await _wallSource(cellIndex, switched));
    _updateCell(cellIndex, cells[cellIndex].copyWith(lineIndex: lineIndex));
  }

  Future<void> toggleCellPlayPause(int cellIndex) async {
    RangeError.checkValidIndex(cellIndex, cells, 'cellIndex');
    final controller = _wall;
    if (controller == null || cellIndex >= controller.cells.length) {
      throw StateError('multiview: cell $cellIndex is not playing');
    }
    final status = controller.cells[cellIndex].status;
    if (status == wall.MultiviewCellStatus.playing) {
      await controller.pauseCell(cellIndex);
      playingFlags[cellIndex] = false;
    } else if (status == wall.MultiviewCellStatus.paused) {
      await controller.resumeCell(cellIndex);
      playingFlags[cellIndex] = true;
    } else {
      throw StateError('multiview: cell $cellIndex is not playing');
    }
  }

  Future<void> setCellVolume(int cellIndex, double volume) async {
    RangeError.checkValidIndex(cellIndex, cells, 'cellIndex');
    final resolved = volume.clamp(0.0, 1.0).toDouble();
    _volumes[cellIndex] = resolved;
    // 记住用户的选择，但固定静音期间输出仍要压在 0。
    await _wallController.setCellVolume(cellIndex, SettingsService.to.vol.forceMute ? 0.0 : resolved);
    final room = cells[cellIndex].room;
    if (room == null) return;
    try {
      await _roomVolumeSaver(room, resolved);
    } catch (error, stackTrace) {
      developer.log(
        'MultiviewController: persist room volume failed',
        name: 'MultiviewController',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  double cellVolume(int cellIndex) {
    RangeError.checkValidIndex(cellIndex, cells, 'cellIndex');
    if (SettingsService.to.vol.forceMute) return 0.0;
    final room = cells[cellIndex].room;
    return _volumes[cellIndex] ?? (room == null ? 1.0 : _roomVolumeLoader(room).clamp(0.0, 1.0));
  }

  // ---------------------------------------------------------------------------
  // ---------------------------------------------------------------------------

  Future<void> setAudioFocus(int cellIndex) {
    RangeError.checkValidIndex(cellIndex, cells, 'cellIndex');
    _audioFocusIndex.value = cellIndex;
    return _wallController.setAudioFocus(cellIndex);
  }

  Future<void> toggleMuteAll() {
    if (SettingsService.to.vol.forceMute) {
      // 固定静音期间整面墙必须保持静音，按钮不会把人放出声。
      allMuted.value = true;
      return _wallController.muteAll(muted: true);
    }
    allMuted.toggle();
    return _wallController.muteAll(muted: allMuted.value);
  }

  /// 固定静音开关翻转时同步整面墙。
  ///
  /// 关掉时按各格自己的记忆音量回填，而不是让 muteAll 留下的 0 继续生效。
  Future<void> _syncForcedMute() async {
    if (_closed || isClosed) return;
    final forced = SettingsService.to.vol.forceMute;
    if (forced == _forcedMuteApplied) return;
    _forcedMuteApplied = forced;
    try {
      if (forced) {
        _mutedBeforeForcedMute = allMuted.value;
        allMuted.value = true;
        await _wallController.muteAll(muted: true);
        return;
      }
      allMuted.value = _mutedBeforeForcedMute ?? false;
      _mutedBeforeForcedMute = null;
      await _wallController.muteAll(muted: allMuted.value);
      if (allMuted.value) return;
      for (var i = 0; i < cells.length; i++) {
        final room = cells[i].room;
        if (room == null || cells[i].status == MultiviewCellStatus.empty) continue;
        final preferred = (_volumes[i] ?? _roomVolumeLoader(room)).clamp(0.0, 1.0).toDouble();
        await _wallController.setCellVolume(i, preferred);
      }
    } catch (error, stackTrace) {
      developer.log(
        'MultiviewController: sync forced mute failed',
        name: 'MultiviewController',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  // ---------------------------------------------------------------------------
  // ---------------------------------------------------------------------------

  Future<void> _teardownSlot(int cellIndex) async {
    await _disposeCellInterceptor(cellIndex);
    await _wall?.clear(cellIndex);
  }

  PlaybackSourceInterceptor? _cellInterceptor(int cellIndex) {
    final existing = _cellInterceptors[cellIndex];
    if (existing != null) return existing;
    final factory = cellInterceptorFactory ?? GlobalPlayerService.sourceInterceptorFactory;
    if (factory == null) return null;
    try {
      final created = factory();
      _cellInterceptors[cellIndex] = created;
      return created;
    } catch (error, stackTrace) {
      developer.log(
        'MultiviewController: create source interceptor failed for cell $cellIndex',
        name: 'MultiviewController',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  Future<void> _disposeCellInterceptor(int cellIndex) async {
    final interceptor = _cellInterceptors.remove(cellIndex);
    if (interceptor == null) return;
    try {
      await interceptor.release();
      await interceptor.close();
    } catch (error, stackTrace) {
      developer.log(
        'MultiviewController: dispose source interceptor failed for cell $cellIndex',
        name: 'MultiviewController',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<mc.PlayerSource> _interceptCellSource(
    int cellIndex,
    mc.PlayerSource source,
    MultiviewStreamSource context,
  ) async {
    if (context.ownedSource != null) return source;
    final interceptor = _cellInterceptor(cellIndex);
    if (interceptor == null) return source;
    try {
      final intercepted = await interceptor.intercept(
        PlaybackSourceInterception(
          sources: <mc.PlayerSource>[source],
          streamFacts: context.streamFacts,
          sourceQueryPolicies: context.sourceQueryPolicies,
        ),
      );
      return intercepted.isEmpty ? source : intercepted.first;
    } catch (error, stackTrace) {
      developer.log(
        'MultiviewController: source interception failed for cell $cellIndex, playing directly',
        name: 'MultiviewController',
        error: error,
        stackTrace: stackTrace,
      );
      return source;
    }
  }

  void _failCell(int cellIndex, MultiviewCellErrorKind kind, String detail) {
    if (_closed || isClosed) return;
    if (cellIndex >= cells.length) return;
    developer.log(
      'MultiviewController: cell $cellIndex failed (${kind.name}): $detail',
      name: 'MultiviewController',
    );
    _updateCell(
      cellIndex,
      cells[cellIndex].copyWith(
        status: MultiviewCellStatus.error,
        errorKind: kind,
        errorDetail: detail,
        clearVideoController: true,
      ),
    );
    if (cellIndex < playingFlags.length) {
      playingFlags[cellIndex] = false;
    }
  }

  void _updateCell(int cellIndex, MultiviewCellState state) {
    if (_closed || isClosed) return;
    if (cellIndex >= cells.length) return;
    cells[cellIndex] = state;
  }

  @override
  void onClose() {
    _recoveryTimer?.cancel();
    _recoveryTimer = null;
    _closed = true;
    for (final worker in _rxWorkers) {
      worker.dispose();
    }
    _rxWorkers.clear();
    _wallSub?.cancel();
    _wallSub = null;
    unawaited(_wall?.dispose());
    _wall = null;
    for (final scope in _discoveryScopes.values) {
      _retireDiscovery(scope);
    }
    _discoveryScopes.clear();
    for (final index in _cellInterceptors.keys.toList()) {
      unawaited(_disposeCellInterceptor(index));
    }
    unawaited(_danmakuSession.disconnect());
    super.onClose();
  }
}
