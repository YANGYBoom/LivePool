import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:livepool/core/config/playback_network_config.dart';
import 'package:livepool/core/config/settings_service.dart';
import 'package:livepool/get/get.dart';
import 'package:media_core/media_core.dart';
import 'package:media_core_live/media_core_live.dart';
import 'package:flame_barrage/flame_barrage.dart';
import 'package:livepool/core/models/live_message.dart';
import 'package:livepool/core/utils/i18n.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/core/player/models/player_engine.dart';
import 'package:livepool/core/stream/hls_source_query_policy.dart';
import 'package:livepool/core/player/core/audio_only_mode_policy.dart';
import 'package:livepool/core/player/core/dummy_video_policy.dart';
import 'package:livepool/core/player/core/playback_source.dart';
import 'package:livepool/core/player/core/live_audio_service.dart';
import 'package:livepool/core/perf/trace_log.dart';
import 'package:livepool/core/platform/pip_bridge.dart';
import 'package:livepool/core/models/live_play_quality.dart';
import 'package:livepool/shared/platforms/live_site.dart' show LiveStreamFacts;
import 'package:livepool/domains/live/domain/playback_source_interceptor.dart';
import 'package:livepool/domains/live/domain/playback_source_refresh.dart';
import 'package:livepool/domains/live/domain/playback_recovery_policy.dart';
import 'package:livepool/domains/live/domain/playback_recovery_coordinator.dart';
import 'package:media_core_media_kit/media_core_media_kit.dart';
import 'package:livepool/core/player/kernel/floating_playback.dart';
import 'package:livepool/core/player/presentation/windows_pip_driver.dart';
import 'package:livepool/core/player/core/portrait_stream_support.dart';
import 'package:livepool/core/player/kernel/player_kernel_service.dart';
import 'package:livepool/core/player/kernel/open_volume.dart';
import 'package:livepool/core/player/presentation/fullscreen_window.dart' show fullscreenDriver;
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:livepool/domains/live/presentation/playback/widgets/danmaku/compact_danmaku_overlay.dart';
// media_kit exports its own `VideoController`, so the room's controller needs a
// prefix to be named at all here.
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/video_controller.dart' as room_surface;
import 'package:media_core_better_player/media_core_better_player.dart' show kBetterPlayerBackendId;
import 'package:media_core_ijk_player/media_core_ijk_player.dart' show kIjkPlayerBackendId;
import 'package:media_core_avplayer/media_core_avplayer.dart' show AvPlayerChannel, kAvPlayerBackendId;
import 'package:livepool/core/platform/platform_utils.dart' as pure_platform;
import 'package:livepool/domains/live/domain/ohos_pip_on_background.dart';

final class LivePlayerFacade {
  LivePlayerFacade({
    PlayerEngine defaultEngine = PlayerEngine.mediaKit,
    PlaybackSourceInterceptor? sourceInterceptor,
    this.recoveryPolicy = const PlaybackRecoveryPolicy(),
  }) : preferredEngine = defaultEngine {
    _sourceInterceptor = sourceInterceptor;
    _recovery = PlaybackRecoveryCoordinator(
      policy: recoveryPolicy,
      executeTarget: _executeRecoveryTarget,
      onStateChanged: _onRecoveryStateChanged,
      onTerminal: _onRecoveryTerminal,
    );
    // Both refresh questions — "the lines died, give me new ones" and "the
    // engine is changing, give me lines it can use" — have one answer: ask the
    // platform again. The engine id the second port passes adds nothing the
    // resolver could act on, since a refreshed plan is rebuilt from the room.
    _controller = LivePlaybackController(
      kernel,
      onRecoverySources: _refreshSources,
      onEngineFallbackSources: (nextEngine, current) => _refreshSources(current),
    );
    _bindController();
    // The fullscreen driver is the single source of truth for the fullscreen
    // presentation; the Rx mirror only makes it observable to GetX widgets.
    fullscreenDriver.onFullscreenChanged.listen((_) => _syncSystemFullscreenFromDriver());
    _syncSystemFullscreenFromDriver();
  }

  void _syncSystemFullscreenFromDriver() {
    isSystemFullscreen.value = fullscreenDriver.isSystemFullscreen;
  }

  PlaybackSourceInterceptor? _sourceInterceptor;

  PlaybackSourceResolver? _sourceResolver;

  StreamSubscription<bool>? _muteLockSub;

  final PlaybackRecoveryPolicy recoveryPolicy;
  late final PlaybackRecoveryCoordinator _recovery;
  final Rx<PlaybackRecoveryState> recoveryState = const PlaybackRecoveryState.idle().obs;
  final _recoverySubject = StreamController<PlaybackRecoveryState>.broadcast();
  PlaybackFailureInfo? _lastFailureReason;
  PlaybackFailureInfo? get lastFailureReason => _lastFailureReason;
  Stream<PlaybackRecoveryState> get onRecoveryChanged => _recoverySubject.stream;

  static PlayerKernel get kernel => PlayerKernelService.instance.kernel;

  late final LivePlaybackController _controller;

  PlayerEngine preferredEngine;
  void Function(PlayerEngine engine)? onEngineChanged;

  final _stateSubject = StreamController<PlayerCoreState>.broadcast();
  final _playingSubject = StreamController<bool>.broadcast();
  final _transportSubject = StreamController<bool>.broadcast();
  final _errorSubject = StreamController<PlayerException>.broadcast();
  final _commitSubject = StreamController<FacadeStreamCommit?>.broadcast();

  StreamSubscription<PlayerCoreState>? _stateSub;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<PlayerFailure>? _errorSub;
  bool _disposed = false;

  /// 房间已关闭（退出直播间）但 facade 是全局复用的，下一次 play() 会重新打开：
  /// 关闭后一律不再预备/接管小窗，避免关房过程中在飞的流程又挂上自动起窗。
  bool _closed = false;

  FacadeStreamCommit? commit;
  Map<String, String> _lastHeaders = const {};

  /// Kernel preference order: the line swept first, the rest behind it.
  List<String> _lastLines = const [];
  LiveRoom? _room;

  int _commitRevision = 0;

  LiveRoom? get room => _room;
  PlayerHandle? get handle => _controller.handle;

  /// Kernel-side handle lifecycle: emitted when an engine is attached and
  /// when the current one is released. Video surfaces follow this to mount
  /// as soon as the engine exists instead of waiting for an unrelated
  /// rebuild.
  Stream<PlayerHandle?> get onHandleChanged => _controller.onHandleChanged;
  bool get hasPlaybackSource => commit != null;
  bool get isPlayingNow => _playingSubject.hasListener && _lastPlaying;
  bool _lastPlaying = false;
  bool _lastTransportPlaying = false;
  int get currentLineIndex => commit?.currentLineIndex ?? 0;
  int get lineCount => _lastLines.length;
  List<String> get playUrls => _lastLines;
  List<LivePlayQuality> get qualites => commit?.qualities ?? const [];
  int get currentQuality => commit?.currentQuality ?? 0;
  Map<String, String> get sourceQueryPolicies => const {};

  Stream<PlayerCoreState> get onStateChanged => _stateSubject.stream;
  Stream<bool> get onPlaying => _playingSubject.stream;

  /// 传输控件（播放/暂停键）看到的状态。
  ///
  /// 缓冲中的直播会话并没有"被暂停"：它还在播，只是暂时没有数据。如果按
  /// [isPlayingNow] 显示，画面一卡按钮就变成"播放"，用户点一下反而真的把
  /// 流停了。这里把 buffering 并入"正在播放"。
  bool get isTransportPlaying => _lastPlaying || _lastLoading;
  Stream<bool> get onTransportPlaying => _transportSubject.stream;

  /// 是否正处于「要播但没数据」的缓冲态。
  ///
  /// 直播卡住时画面只是定格，控制栏又不会自己出现，用户看到的就是"播了
  /// 一下停了"——没有这个信号，界面无法把定格解释成"正在缓冲"。
  bool get isBuffering => _lastLoading;
  Stream<bool> get onBuffering => _loadingSubject.stream;
  Stream<PlayerException> get onError => _errorSubject.stream;
  Stream<PlayerFailure> get onKernelError => _controller.onError;
  Stream<FacadeStreamCommit?> get onCommitChanged => _commitSubject.stream;

  void _bindController() {
    _stateSub = _controller.onStateChanged.listen((state) {
      _stateSubject.add(state);
      _onStateChanged(state);
      _tryApplyPendingSeek();
      final playing = state.playback == PlayerPlaybackState.playing;
      if (playing != _lastPlaying) {
        _lastPlaying = playing;
        plTrace(
          '[play] playing=$playing playback=${state.playback} lifecycle=${state.lifecycle} audio=${state.audioEnabled} video=${state.videoEnabled} room=${_room?.roomId}',
        );
        _playingSubject.add(playing);
      }
      final transportPlaying = playing || _lastLoading;
      if (transportPlaying != _lastTransportPlaying) {
        _lastTransportPlaying = transportPlaying;
        _transportSubject.add(transportPlaying);
      }
    });
    _errorSub = _controller.onError.listen((failure) {
      // 终局 sweep 失败先交给弱网恢复策略：可重试时保持 hasError=false，
      // 只有重试耗尽或不可重试时才发布一次终局错误，失败浮层与 Toast 都只看
      // 这一条终局结果，避免自动恢复过程中闪失败页。
      final info = recoveryPolicy.classify(failure, hasSourceResolver: _sourceResolver != null);
      final current = commit;
      if (current == null) {
        _lastFailureReason = info;
        hasError.value = true;
        if (!_errorSubject.isClosed) {
          _errorSubject.add(
            PlayerException(code: info.code, message: info.message, cause: info.cause, stackTrace: info.stackTrace),
          );
        }
        return;
      }
      _recovery.handleFailure(info, context: _recoveryContextFor(current));
    });
  }

  PlaybackRecoveryRequestContext _recoveryContextFor(FacadeStreamCommit current) => PlaybackRecoveryRequestContext(
    revision: current.revision,
    urls: current.urls,
    currentUrl: current.currentUrl,
    currentLineIndex: current.currentLineIndex,
    qualities: current.qualities,
    currentQuality: current.currentQuality,
    hasSourceResolver: _sourceResolver != null,
  );

  void _onRecoveryStateChanged(PlaybackRecoveryState state) {
    recoveryState.value = state;
    if (!_recoverySubject.isClosed) _recoverySubject.add(state);
  }

  void _onRecoveryTerminal(PlaybackFailureInfo failure, PlaybackRecoveryState state) {
    _lastFailureReason = failure;
    hasError.value = true;
    if (!_errorSubject.isClosed) {
      _errorSubject.add(
        PlayerException(
          code: failure.code,
          message: failure.message,
          cause: failure.cause,
          stackTrace: failure.stackTrace,
        ),
      );
    }
  }

  Future<bool> _executeRecoveryTarget(
    PlaybackRecoveryTarget target,
    PlaybackRecoveryRequestContext context,
    int generation,
  ) async {
    if (_disposed || !_recovery.isGenerationCurrent(generation)) return false;
    final current = commit;
    final room = _room;
    if (current == null || room == null || current.revision != context.revision) return false;

    bool stale() =>
        _disposed ||
        !_recovery.isGenerationCurrent(generation) ||
        !identical(_room, room) ||
        _commitRevision != context.revision;
    final capturedRevision = current.revision;

    if (target.requiresRefresh) {
      final resolver = _sourceResolver;
      if (resolver == null) return false;
      final qIndex = current.qualities.isEmpty ? 0 : target.qualityIndex.clamp(0, current.qualities.length - 1);
      final quality = current.qualities.isEmpty ? null : current.qualities[qIndex];
      final result = await resolver(
        PlaybackSourceRefreshRequest(
          currentLineIndex: current.currentLineIndex,
          advanceLine: target.advanceLine,
          currentUrl: current.currentUrl.isEmpty ? null : current.currentUrl,
          currentSource: current.ownedSource,
          currentQuality: quality,
        ),
      );
      if (stale()) return false;
      if (result.ownedSource == null) {
        final urls = result.urls;
        if (urls.isEmpty) return false;
        // 同一条已失败 URL 只允许在新签名返回新 query 时重开；同一字符串不重试。
        if (urls.length == 1 &&
            urls.first == current.currentUrl &&
            target.kind != PlaybackRecoveryTargetKind.lowerQuality) {
          return false;
        }
      }
      if (!canAdoptSourceRefresh(
        disposed: _disposed,
        sameRoom: identical(_room, room),
        revisionMoved: _commitRevision != capturedRevision,
        result: result,
      )) {
        return false;
      }
      final refreshed = await refreshedPlaybackCommit(
        result,
        committed: current,
        room: room,
        intercept: (sources) => _intercept(
          sources,
          streamFacts: result.selection?.streamFacts ?? const {},
          sourceQueryPolicies: result.selection?.sourceQueryPolicies ?? const {},
        ),
      );
      if (stale()) return false;
      if (refreshed.sources.isEmpty) return false;

      _lastLines = refreshed.lines;
      _publishCommit(
        refreshed.currentUrl,
        refreshed.urls,
        refreshed.qualities,
        refreshed.currentQuality,
        streamFacts: refreshed.streamFacts,
        source: refreshed.ownedSource,
      );
      return _startRecoveryPlay(refreshed.sources, room);
    }

    if (target.kind == PlaybackRecoveryTargetKind.backupLine && target.lineUrl != null) {
      final url = target.lineUrl!;
      if (current.urls.isEmpty || !current.urls.contains(url)) return false;
      final lines = <String>[url, ...current.urls.where((item) => item != url)];
      final sources = await _intercept(
        livePlanSources(
          lines,
          headers: current.headers,
          streamFacts: current.streamFacts,
          title: liveSourceTitle(room),
          artUri: liveSourceArtUri(room),
        ),
        streamFacts: current.streamFacts,
        sourceQueryPolicies: current.sourceQueryPolicies,
      );
      if (stale()) return false;
      if (sources.isEmpty) return false;
      _lastLines = List<String>.unmodifiable(lines);
      _publishCommit(
        url,
        current.urls,
        current.qualities,
        current.currentQuality,
        streamFacts: current.streamFacts,
        source: current.ownedSource,
      );
      return _startRecoveryPlay(sources, room);
    }
    return false;
  }

  Future<bool> _startRecoveryPlay(List<PlayerSource> sources, LiveRoom room) async {
    if (_disposed || !identical(_room, room) || sources.isEmpty) return false;
    await _controller.play(
      LiveSourceRequest(
        sources: sources,
        title: room.title,
        requireVideoGeometry: _requiresVideoGeometry(room, _audioOnlyMode.value),
        // 恢复后的新起播同样要从声明音量开始，否则固定静音会漏一瞬。
        openVolume: _openVolumeFor(room),
      ),
      preferredBackend: backendIdOfEngine(preferredEngine),
    );
    if (_disposed || !identical(_room, room)) return false;
    // 自动恢复同样是"重新开一次流"：固定静音要在这里再落一次，
    // 不能让恢复后的新起播把声音放出来。
    await setVolume(_openVolumeFor(room));
    return true;
  }

  Future<void> play(
    String url,
    List<String> playUrls,
    Map<String, String> headers, {
    LiveRoom? liveroom,
    List<LivePlayQuality> qualities = const [],
    int currentQuality = 0,
    bool audioOnly = false,
    PlaybackSourceResolver? sourceResolver,
    DateTime? sourceRefreshAt,
    Object? sourceSelection,
  }) async {
    if (_disposed) return;
    _closed = false;
    // 新的一次打开就是一次新的尝试：先把上一次的终局失败收起，让失败浮层
    // 换回加载态，而不是在重试过程中还压着「重试」按钮；自动恢复预算与
    // 旧的等待计时器也必须一起作废。
    _recovery.cancelForUserAction();
    _lastFailureReason = null;
    hasError.value = false;
    _sourceResolver = sourceResolver;
    await _syncAudioOnlyForNewStream(audioOnly);
    final sourceUrl = url.trim();
    if (sourceUrl.isEmpty) throw ArgumentError('Remote playback source is empty');

    final urls = <String>[sourceUrl, ...playUrls.where((value) => value != sourceUrl)];
    _room = liveroom;
    _lastHeaders = Map<String, String>.unmodifiable(headers);
    _lastLines = List<String>.unmodifiable(urls);
    _listenForcedMute();

    // The caller's sourceSelection (the quality confirmation from the stream
    // switch) is authoritative: dropping it left the quality label pinned on the
    // first entry after every switch. It also carries the platform's per-line
    // stream facts, which is what the ingest wiring decides from.
    final committed = sourceSelection is PlaybackSourceQualitySelection ? sourceSelection : null;
    final streamFacts = committed?.streamFacts ?? const <String, LiveStreamFacts>{};

    // Declared before the open so libmpv starts at the room's level; a
    // post-open setVolume let one 100% frame of audio through first.
    OpenVolume.pending = _openVolumeFor(liveroom);
    AvPlayerChannel.instance.log(
      'facade.play: url=$sourceUrl lines=${urls.length} backend=${backendIdOfEngine(preferredEngine)}',
    );
    // 会话必须建在 open 之前，否则系统会在开播后重新评估音频焦点，把
    // AVPlayer 打断成 paused（听众听到的就是"播一下停几秒又播"）。
    if (liveroom != null) await _prepareNowPlaying(liveroom);
    await _controller.play(
      LiveSourceRequest(
        sources: await _intercept(
          livePlanSources(
            urls,
            headers: headers,
            streamFacts: streamFacts,
            // The rotation-room start is seeked to once, on first open only, so
            // these lines must stay force-seekable; ordinary live lines get no
            // stamp and drop force-seekable (see MediaKitLiveProperties).
            startAt: committed?.startAt ?? Duration.zero,
            // What the status-bar notification and the lock screen show: the
            // room the viewer opened, not the stream URL's file name.
            title: liveroom == null ? null : liveSourceTitle(liveroom),
            artUri: liveroom == null ? null : liveSourceArtUri(liveroom),
          ),
          streamFacts: streamFacts,
          sourceQueryPolicies: committed?.sourceQueryPolicies ?? const {},
        ),
        title: liveroom?.title,
        requireVideoGeometry: _requiresVideoGeometry(liveroom, audioOnly),
        // 新引擎在 open 之前就被钉在开播音量上：mpv 走 beforeOpen，
        // ijk/exo/AVPlayer 走这里，固定静音不必等 play() 返回才生效。
        openVolume: OpenVolume.pending,
      ),
      preferredBackend: backendIdOfEngine(preferredEngine),
    );
    // The commit carries the platform's line order — the list the line
    // selector, the label and the next-line cycling are all written against.
    // `_lastLines` above is the kernel's fallback preference (selected first)
    // and must not leak into it, or every commit would report line 1.
    _declaredAspectRatio = committed?.declaredAspectRatio;
    _pendingSeekAt = committed?.startAt;
    _publishCommit(
      sourceUrl,
      playUrls,
      committed?.qualities ?? qualities,
      committed?.currentQuality ?? currentQuality,
      streamFacts: streamFacts,
    );
    if (liveroom != null) await setVolume(_openVolumeFor(liveroom));
    if (liveroom != null) unawaited(_markNowPlaying());
  }

  Future<void> playOwned(
    OwnedPlaybackSource source,
    LiveRoom liveroom, {
    List<LivePlayQuality> qualities = const [],
    int currentQuality = 0,
    Object? sourceSelection,
    bool audioOnly = false,
    PlaybackSourceResolver? sourceResolver,
  }) async {
    if (_disposed) return;
    _recovery.cancelForUserAction();
    _lastFailureReason = null;
    hasError.value = false;
    _sourceResolver = sourceResolver;
    await _syncAudioOnlyForNewStream(audioOnly);
    _room = liveroom;
    _lastHeaders = const {};
    _lastLines = const [];
    _listenForcedMute();
    OpenVolume.pending = _openVolumeFor(liveroom);
    await _prepareNowPlaying(liveroom);
    await _controller.play(
      LiveSourceRequest(
        sources: await _intercept([ownedPlanSource(source, liveroom)]),
        requireVideoGeometry: _requiresVideoGeometry(liveroom, audioOnly),
        openVolume: OpenVolume.pending,
      ),
      preferredBackend: backendIdOfEngine(preferredEngine),
    );
    final committed = sourceSelection is PlaybackSourceQualitySelection ? sourceSelection : null;
    _publishCommit(
      'owned:${liveroom.identityKey}',
      const [],
      committed?.qualities ?? qualities,
      committed?.currentQuality ?? currentQuality,
      source: source,
    );
    await setVolume(_openVolumeFor(liveroom));
    unawaited(_markNowPlaying());
  }

  /// 把当前直播间写进系统媒体会话（鸿蒙 AVSession）。
  ///
  /// 锁屏卡片 / 播控中心 / 状态栏播放胶囊都只认 AVSession 里的
  /// 标题、主播与播放状态；缺了它们系统只知道"有个应用在放音频"，
  /// 会长时任务通知但不会出现播放胶囊。
  Future<void> _prepareNowPlaying(LiveRoom liveroom) async {
    try {
      await LiveAudioService.prepare(
        liveroom.roomId ?? '',
        liveSourceTitle(liveroom),
        liveroom.nick ?? '',
        liveroom.cover,
      );
    } catch (_) {
      // 元数据只是锦上添花，失败不能影响播放本身。
    }
  }

  Future<void> _markNowPlaying() async {
    try {
      await LiveAudioService.markPlaying();
    } catch (_) {
      // 同上。
    }
  }

  void _publishCommit(
    String url,
    List<String> uiLines,
    List<LivePlayQuality> qualities,
    int currentQuality, {
    Map<String, LiveStreamFacts> streamFacts = const {},
    Object? source,
  }) {
    // `uiLines` is the platform-ordered line list; the index is the line the
    // selector highlighted. Deriving it from `_lastLines` (kernel fallback
    // order, selected line first) would report line 1 for every commit.
    final lineIndex = uiLines.isEmpty ? 0 : uiLines.indexOf(url).clamp(0, uiLines.length - 1);
    commit = FacadeStreamCommit(
      revision: ++_commitRevision,
      room: _room ?? LiveRoom(platform: '', roomId: ''),
      urls: List<String>.unmodifiable(uiLines),
      currentUrl: url,
      currentLineIndex: lineIndex,
      headers: _lastHeaders,
      qualities: List<LivePlayQuality>.unmodifiable(qualities),
      currentQuality: currentQuality,
      streamFacts: streamFacts,
      source: source,
    );
    _commitSubject.add(commit);
  }

  Future<void> playSource(
    OwnedPlaybackSource source, {
    LiveRoom? liveroom,
    bool audioOnly = false,
    PlaybackSourceResolver? sourceResolver,
    Object? sourceSelection,
    DateTime? sourceRefreshAt,
  }) => playOwned(
    source,
    liveroom ?? _room ?? LiveRoom(platform: '', roomId: ''),
    sourceSelection: sourceSelection,
    audioOnly: audioOnly,
    sourceResolver: sourceResolver,
  );

  Future<void> switchLine(int index) {
    _recovery.cancelForUserAction();
    return _controller.switchLine(index);
  }

  Future<void> retry() {
    _recovery.cancelForUserAction();
    _lastFailureReason = null;
    return _controller.retry();
  }

  Future<void> togglePlayPause() => _controller.togglePlayPause();
  Future<void> pause() {
    plTrace('[play] pause() requested room=${_room?.roomId}');
    _recovery.cancelForUserAction();
    return _controller.pause();
  }

  Future<void> resume() {
    plTrace('[play] resume() requested room=${_room?.roomId}');
    return _controller.resume();
  }

  /// 固定静音期间把播放器输出锁在 0：系统媒体音量不动，所以其它应用和
  /// 硬件音量键都无法把本应用推回有声。
  Future<void> setVolume(double volume) {
    final target = SettingsService.to.vol.clampForcedMute(volume.clamp(0.0, 1.0));
    return _controller.setVolume(target);
  }

  /// 系统音量滑杆平台(Android/iOS)上,房间内滑杆控制的是系统音量;
  /// 播放器内部增益必须恒定 1.0 —— 开屏若应用房间记忆音量(默认 0.5),
  /// 滑杆显示 100% 而实际只有一半增益,用户既看不到也改不了这层衰减。
  /// 无系统音量控制的平台保留房间记忆音量。
  double _openVolumeFor(LiveRoom? room) {
    // 固定静音要在开播那一刻就落在播放器身上：既避免首帧漏音，也不必去
    // 改系统媒体音量（那会连带静音其它应用）。
    if (SettingsService.to.vol.forceMute) return 0.0;
    if (Platform.isAndroid || Platform.isIOS) return 1.0;
    return (room?.getSavedVolume() ?? 1.0).clamp(0.0, 1.0);
  }

  Future<void> setAudioOnly(bool audioOnly) => _controller.setAudioOnly(audioOnly);
  void setPresentationVisible(bool visible) => _controller.setPresentationVisible(visible);

  /// 开关在播放中翻转也要立刻生效：否则用户在设置页打开固定静音后，
  /// 当前这一路直播还会一直响到下次开播。
  void _listenForcedMute() {
    if (_muteLockSub != null) return;
    _muteLockSub = SettingsService.to.vol.globalVolumeMute.stream.listen((_) {
      if (_disposed) return;
      final room = _room;
      // 小窗里是另一条原生 AVPlayer：开关翻转时它也得跟着锁，否则直播间静了、
      // 桌面小窗还在响。
      if (_ohosPipActive || isInPip.value) {
        unawaited(PipBridge.setMuted(SettingsService.to.vol.forceMute));
      }
      if (room == null) return;
      unawaited(setVolume(_openVolumeFor(room)));
    });
  }

  Future<void> switchEngine(PlayerEngine engine, {bool isManual = false, bool resumeCurrentSource = true}) async {
    _recovery.cancelForUserAction();
    preferredEngine = engine;
    onEngineChanged?.call(engine);
    final current = commit;
    if (current != null && current.urls.isNotEmpty) {
      // commit.urls is the platform-ordered line list; the playing line stays
      // the kernel's first candidate across the engine rebuild.
      final lines = current.currentUrl.isEmpty
          ? current.urls
          : <String>[current.currentUrl, ...current.urls.where((url) => url != current.currentUrl)];
      await _controller.play(
        LiveSourceRequest(
          sources: await _intercept(
            livePlanSources(
              lines,
              headers: current.headers,
              streamFacts: current.streamFacts,
              title: _room == null ? null : liveSourceTitle(_room!),
              artUri: _room == null ? null : liveSourceArtUri(_room!),
            ),
            streamFacts: current.streamFacts,
            sourceQueryPolicies: current.sourceQueryPolicies,
          ),
          title: _room?.title,
          requireVideoGeometry: _requiresVideoGeometry(_room, _audioOnlyMode.value),
          // 换内核同样是一次新引擎：先钉住音量再 open，别让新内核起点即出声。
          openVolume: _openVolumeFor(_room),
        ),
        preferredBackend: backendIdOfEngine(engine),
      );
      // 换内核会重建播放器：固定静音必须在重建后再落一次，
      // 否则新引擎按默认 100% 起播，静音要等到下一次开播才回来。
      final room = _room;
      if (room != null) await setVolume(_openVolumeFor(room));
    }
  }

  // ---------------------------------------------------------------------------

  // ---------------------------------------------------------------------------

  final RxBool hasError = false.obs;
  final RxBool _audioOnlyMode = false.obs;
  final RxBool isVerticalVideo = false.obs;

  final RxBool isDummyVideo = false.obs;
  final _loadingSubject = StreamController<bool>.broadcast();
  bool _lastLoading = false;

  bool get isAudioOnlyMode => _audioOnlyMode.value;
  bool get desiredAudioOnlyMode => _audioOnlyMode.value;

  /// 音频模式的切换流。
  ///
  /// 「退到后台自动小窗」只对有画面的播放登记，必须能听见这个开关的变化，
  /// 否则进了只听声音的模式还会照旧缩出一个停帧小窗。
  Stream<bool> get onAudioOnlyChanged => _audioOnlyMode.stream;

  /// 内核实际是否关掉了视频轨。后台省电会绕过门面直接下发，开新流时必须
  /// 读这个真实值，否则门面显示普通模式、内核却还在有声无画。
  bool get isKernelAudioOnly => _controller.audioOnly;

  Stream<bool> get onLoading => _loadingSubject.stream;
  Stream<FacadeStreamCommit> get onSourceCommitted =>
      _commitSubject.stream.where((commit) => commit != null).cast<FacadeStreamCommit>();
  FacadeStreamCommit? get currentSourceCommit => commit;
  bool isSourceCommitCurrent(FacadeStreamCommit value) => identical(value, commit);

  Future<void> setAudioOnlyMode(bool audioOnly, {bool stopVideoDecoding = false}) async {
    _audioOnlyMode.value = audioOnly;
    if (audioOnlyStopsVideoDecoding(entering: audioOnly, stopVideoDecoding: stopVideoDecoding)) {
      await setAudioOnly(audioOnly);
    }
  }

  /// 每次开流前按本次房间的意图对齐纯音频状态。
  ///
  /// 新房间默认是有画面的，上一次助眠/后台省电留下的关视频解码状态不能带过来；
  /// 反过来，本次明确要纯音频时必须真的关掉视频轨，而不是只盖一层封面。
  Future<void> _syncAudioOnlyForNewStream(bool audioOnly) async {
    if (!audioOnlyNeedsCommitForNewStream(
      requestedAudioOnly: audioOnly,
      facadeAudioOnly: _audioOnlyMode.value,
      kernelAudioOnly: isKernelAudioOnly,
    )) {
      return;
    }
    await setAudioOnlyMode(audioOnly, stopVideoDecoding: audioOnly);
  }

  /// 普通直播间必须拿到视频几何，否则「音频在走、画面没出」会被起播验证
  /// 当成成功。音频房本身没有画面，不能套这个判据。
  bool _requiresVideoGeometry(LiveRoom? room, bool audioOnly) => !audioOnly && !isAudioOnlyPlatform(room?.platform);

  Widget getVideoWidget(BoxFit fit) {
    // The room UI mounts before the kernel finishes creating its engine, so
    // the first call usually sees no handle yet. The widget has to follow the
    // kernel's handle stream: a widget built once at mount would stay black
    // forever — nothing else re-reads the attached handle — until a full
    // subtree remount (fullscreen toggle, PiP) forced a rebuild.
    return StreamBuilder<PlayerHandle?>(
      stream: _controller.onHandleChanged.distinct(),
      initialData: _controller.handle,
      builder: (context, snapshot) {
        // Read the getter, not the snapshot: a released engine replays its
        // old handle on the stream, and the getter is the only source of truth.
        final handle = _controller.handle;
        if (handle == null) return const SizedBox.expand();
        return MediaPlayerView(handle: handle, fit: fit);
      },
    );
  }

  void changeVideoFit(Object fitOrIndex, {List<BoxFit>? fitList}) {
    final fit = fitOrIndex is int
        ? (fitList == null || fitList.isEmpty ? BoxFit.contain : fitList[fitOrIndex.clamp(0, fitList.length - 1)])
        : fitOrIndex as BoxFit;
    (_controller.handle?.adapter as PlayerVideo?)?.setVideoFit(fit);
  }

  dynamic get currentPlayer => _controller.handle;

  /// The live room's [VideoController], when one is attached. Used by the
  /// floating-window and picture-in-picture overlays to mount the compact
  /// danmaku surface.
  dynamic get activeVideoController => _activeVideoController;
  LiveRoom? get currentFloatRoom => _room;
  bool hasActivePlaybackSession(LiveRoom liveroom) => _room == liveroom && isPlayingNow;

  /// True while the video surface is presented compactly — the system/desktop
  /// picture-in-picture or the in-app small window. The danmaku layer reads
  /// this per message to decide whether the compact barrage surface is fed;
  /// a hardcoded false starves both overlays of danmaku entirely.
  bool get isCompactModeActive => isInPip.value || floating.isAppFloatingActive;
  void refreshPortraitPresentationPolicy() {}

  /// The video controller that currently owns playback (volume, status
  /// arbitration). Attached when a room's controller is constructed and
  /// detached on dispose; `ownsVideoController` gates the controller's
  /// init path — a false answer makes it return before opening the media.
  dynamic _activeVideoController;

  void attachVideoController(dynamic controller) {
    _activeVideoController = controller;
  }

  void detachVideoController(dynamic controller) {
    if (identical(_activeVideoController, controller)) {
      _activeVideoController = null;
    }
  }

  bool ownsVideoController(dynamic controller) => identical(_activeVideoController, controller);

  void _onStateChanged(PlayerCoreState state) {
    // 恢复出画面就等于上一次终局失败已经翻篇：不清掉这个标志，失败浮层会一直
    // 盖在正在播放的画面上（重试成功、或别的恢复路径救回来时都会遇到）。
    if (state.playback == PlayerPlaybackState.playing) {
      if (hasError.value) hasError.value = false;
      _recovery.markPlaying();
    }
    final loading = state.playback == PlayerPlaybackState.buffering;
    if (loading != _lastLoading) {
      _lastLoading = loading;
      _loadingSubject.add(loading);
    }
    final handle = _controller.handle;
    final size = handle?.combinedSnapshot.geometry.videoSize;
    final hasValidSize = size != null && size.width > 0 && size.height > 0;
    // 重开流（回前台 retry / 切线路）期间新引擎的 videoSize 会短暂为空。
    // 这时不能把方向重置成横屏：竖屏直播间会先切成 16:9 铺满、画面被拉伸，
    // 连后续 PiP 预备也会拿到横屏比例。只有拿到正尺寸才更新方向。
    if (hasValidSize) {
      final next = size.height > size.width;
      if (next != isVerticalVideo.value) {
        AvPlayerChannel.instance.log('[pip] videoSize=${size.width}x${size.height} vertical=$next');
        isVerticalVideo.value = next;
      }
    }
    final dummy =
        (size != null && isDummyVideoSize(width: size.width, height: size.height)) ||
        isAudioOnlyPlatform(_room?.platform);
    if (dummy != isDummyVideo.value) isDummyVideo.value = dummy;
    // The compact window is shaped from the aspect it was fed when PiP began.
    // A live stream often reports its real size only after the first frame, and
    // a room can switch between landscape and portrait, so keep feeding it:
    // otherwise the window keeps the old shape and the picture arrives with
    // black bars that the shape snap then locks in.
    if (hasValidSize) {
      final double ratio = size.width / size.height;
      windowsPipDriver.onVideoSize((ratio * 1000).round(), 1000);
      // 鸿蒙小窗的窗口比例是建 PiPController 时定死的：首帧后才拿到真实尺寸时
      // 如果和预备时用的兜底比例不同，要重新下发一次 prepare 让原生按新比例重建。
      final double? prepared = _ohosPipPreparedAspect;
      if (pure_platform.PlatformUtils.isOhos &&
          prepared != null &&
          !isInPip.value &&
          !_closed &&
          !_disposed &&
          isTransportPlaying &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          (ratio - prepared).abs() / prepared > 0.02) {
        unawaited(prepareOhosPip());
      }
    }
    videoGeometryState.value = _computeVideoGeometry();
  }

  Future<List<PlayerSource>> _intercept(
    List<PlayerSource> sources, {
    Map<String, LiveStreamFacts> streamFacts = const {},
    Map<String, HlsSourceQueryPolicy> sourceQueryPolicies = const {},
  }) async {
    final interceptor = _sourceInterceptor;
    if (interceptor == null) return sources;
    final intercepted = await interceptor.intercept(
      PlaybackSourceInterception(sources: sources, streamFacts: streamFacts, sourceQueryPolicies: sourceQueryPolicies),
    );
    return intercepted.isEmpty ? sources : intercepted;
  }

  Future<List<PlayerSource>> _refreshSources(List<PlayerSource> current) async {
    final resolver = _sourceResolver;
    final committed = commit;
    final room = _room;
    if (resolver == null || committed == null || room == null || _disposed) return const [];

    final fenceRevision = _commitRevision;
    final result = await resolver(sourceRefreshRequestFor(committed));
    if (!canAdoptSourceRefresh(
      disposed: _disposed,
      sameRoom: identical(_room, room),
      revisionMoved: _commitRevision != fenceRevision,
      result: result,
    )) {
      return const [];
    }

    final refreshed = await refreshedPlaybackCommit(
      result,
      committed: committed,
      room: room,
      intercept: (sources) => _intercept(
        sources,
        streamFacts: result.selection?.streamFacts ?? const {},
        sourceQueryPolicies: result.selection?.sourceQueryPolicies ?? const {},
      ),
    );
    if (refreshed.sources.isEmpty) return const [];

    _lastLines = refreshed.lines;
    _publishCommit(
      refreshed.currentUrl,
      refreshed.urls,
      refreshed.qualities,
      refreshed.currentQuality,
      streamFacts: refreshed.streamFacts,
      source: refreshed.ownedSource,
    );
    return refreshed.sources;
  }

  final RxBool isInPip = false.obs;

  /// 鸿蒙系统小窗是否由本端拉起。小窗自己出声音，Flutter 播放器期间是暂停的。
  bool _ohosPipActive = false;

  /// Flutter 播放器是否是因为让小窗出声才停的。用来区分「用户自己按了暂停」
  /// 和「小窗接管」：后者在回前台时该自动接上，前者不能替用户改主意。
  bool _ohosPipPaused = false;

  /// 主播放器因为小窗接管而暂停的时刻。
  ///
  /// 小窗出画的是另一条原生 AVPlayer，一直跟在直播边缘；主播放器停在这一拍。
  /// 回到前台时按离开时长决定原地恢复还是重新开流回到直播边缘（见
  /// [_resumeAfterPip]），否则前台会永久落后小窗一个「待在小窗里多久」的差值。
  DateTime? _ohosPipPausedAt;

  /// 最近一次成功下发 PiP 预备时用的画面宽高比；首帧真实尺寸到达后据此触发重预备。
  double? _ohosPipPreparedAspect;

  bool get isOhosPipPaused => _ohosPipPaused;
  final RxBool isPipPreparing = false.obs;
  final RxInt videoPresentationRevision = 0.obs;
  StreamSubscription<bool>? _pipStateSub;

  /// 网页播放（小心心这类只有 RTC 网页的房间）当前是否有画面在播。
  ///
  /// 原生播放靠内核的 transport 事件判断「在不在播」；网页播放既没有内核
  /// 句柄也没有 commit 地址，只能由内嵌网页视图自己上报。缺了这个信号，
  /// 「退到后台自动小窗」这类按播放状态决定的能力在网页房间会永远不生效。
  final RxBool isWebPlaybackActive = false.obs;

  /// 网页播放视图的存活计数。
  ///
  /// 视图被替换时新视图的 `initState` 先于旧视图的 `dispose` 执行，用布尔量
  /// 会被后到的 `false` 抹掉（网页换房间、进出小窗都会走到这条替换路径），
  /// 计数才稳。
  int _webPlaybackViews = 0;

  void setWebPlaybackActive(bool active) {
    if (active) {
      _webPlaybackViews++;
    } else if (_webPlaybackViews > 0) {
      _webPlaybackViews--;
    }
    final bool next = _webPlaybackViews > 0;
    if (isWebPlaybackActive.value != next) isWebPlaybackActive.value = next;
  }

  /// System fullscreen — immersive + orientation lock on mobile, window
  /// fullscreen on desktop. Mirrored from the fullscreen driver, which every
  /// presentation transition routes through; the mirror replaces the deleted
  /// GlobalPlayerState hand-synced flags. Manual writes stay meaningful as
  /// timing aids (the title-bar shell must hide before the native
  /// transition), and the next driver event re-states the truth.
  final RxBool isSystemFullscreen = false.obs;

  /// Widescreen room layout. Pure UI state — the presentation drivers have no
  /// notion of it, so unlike [isSystemFullscreen] this is never mirrored.
  final RxBool isWindowFullscreen = false.obs;

  /// 网页全屏（网页播放房间专用的「页面内满屏」）。
  ///
  /// 和 [isSystemFullscreen] 的区别：系统全屏会把整个播放页交给播放器并锁
  /// 朝向；网页全屏只隐藏页面自己的外壳（顶部标题栏、信息块、清晰度行、弹幕
  /// 面板），让视频区自己撑满整屏 —— 内嵌网页仍在同一个 WebView 里，不重载、
  /// 不换朝向。它只对网页播放的房间生效（`LivePlayController.hasWebPlayback`）。
  final RxBool isWebFullscreen = false.obs;

  bool get fullscreenUI => isSystemFullscreen.value || isWindowFullscreen.value;

  late final FloatingPlayback floating;

  bool get isAppFloatingActive => floating.isAppFloatingActive;
  bool get shouldKeepDanmakuForAppFloating => floating.isAppFloatingActive;

  /// The small window's danmaku pool.
  ///
  /// The facade owns it, not the room's controller: the window outlives the
  /// room's route, and a pool that died with the page is exactly why the window
  /// used to show a picture with no danmaku.
  final BarrageController floatingDanmaku = BarrageController();

  /// Lines sent while no renderer was attached, in arrival order.
  ///
  /// `BarrageController.send` drops a message when no engine is attached (the
  /// widget attaches it on mount), and the small window's surface mounts after
  /// the first lines already arrived. Holding them here and flushing once the
  /// engine exists is the difference between "the window shows danmaku from the
  /// first message" and "the window is empty until it is reopened".
  final List<BarrageItem> _floatingDanmakuBacklog = <BarrageItem>[];
  Timer? _floatingDanmakuFlushTimer;

  /// Feeds the small window's own pool.
  ///
  /// Called for every chat line the session delivers, so the window's danmaku
  /// never depends on the room's controller still being alive: the pool and the
  /// feed are both the facade's. The room's full-size surface and PiP keep their
  /// own pools, so a line is never drawn twice.
  void sendFloatingDanmaku(LiveMessage msg) {
    if (!floating.isAppFloatingActive) return;
    if (msg.message.trim().isEmpty) return;
    final placement = msg.isLocal ? msg.style?.placement : null;
    final item = BarrageItem(
      content: msg.message,
      type: switch (placement) {
        LiveMessagePlacement.top => BarrageType.topFixed,
        LiveMessagePlacement.bottom => BarrageType.bottomFixed,
        _ => BarrageType.scroll,
      },
      userId: msg.userId,
      userName: msg.userName,
      id: msg.messageId,
      textColor: Color.fromARGB(255, msg.color.r, msg.color.g, msg.color.b),
      fixedDuration: placement == null ? null : const Duration(seconds: 4),
    );
    if (floatingDanmaku.engine == null) {
      if (_floatingDanmakuBacklog.length >= 200) _floatingDanmakuBacklog.removeAt(0);
      _floatingDanmakuBacklog.add(item);
      _floatingDanmakuFlushTimer ??= Timer.periodic(const Duration(milliseconds: 200), (_) => _flushFloatingDanmaku());
      return;
    }
    floatingDanmaku.send(item);
  }

  void _flushFloatingDanmaku() {
    if (floatingDanmaku.engine == null) {
      if (!floating.isAppFloatingActive) {
        _floatingDanmakuBacklog.clear();
        _floatingDanmakuFlushTimer?.cancel();
        _floatingDanmakuFlushTimer = null;
      }
      return;
    }
    for (final item in _floatingDanmakuBacklog) {
      floatingDanmaku.send(item);
    }
    _floatingDanmakuBacklog.clear();
    _floatingDanmakuFlushTimer?.cancel();
    _floatingDanmakuFlushTimer = null;
  }

  void clearFloatingDanmaku() {
    _floatingDanmakuBacklog.clear();
    _floatingDanmakuFlushTimer?.cancel();
    _floatingDanmakuFlushTimer = null;
    floatingDanmaku.clear();
  }

  void prepareAppFloating({Future<void> Function()? onClose, FacadeStreamCommit? session}) =>
      floating.prepare(onClose: onClose);

  /// The danmaku surface of the in-app small window.
  ///
  /// The pool is the facade's, so the surface keeps rendering whether or not the
  /// room's controller is still alive; the controller is only consulted for the
  /// room's own style.
  Widget buildFloatingDanmaku(BuildContext context) {
    final controller = activeVideoController;
    return CompactDanmakuOverlay(
      controller: controller is room_surface.VideoController ? controller : null,
      barrage: floatingDanmaku,
      // The window is sized and placed by the viewer; a portrait stream must not
      // blank it just because the room's own portrait rule hides danmaku there.
      respectPortraitPolicy: false,
    );
  }

  Future<void> showAppFloating({Widget Function(BuildContext)? danmakuBuilder}) =>
      floating.showAppFloating(danmakuBuilder: danmakuBuilder ?? buildFloatingDanmaku);
  Future<void> closeAppFloating() => floating.closeAppFloating();
  void prepareRoomSessionReentry([LiveRoom? liveroom]) => floating.prepare();
  FacadeStreamCommit? consumeRoomSessionReentry([LiveRoom? liveroom]) {
    final seed = floating.consumeRoomReentry();
    if (seed == null || liveroom == null) return seed;
    return seed.room.roomId == liveroom.roomId ? seed : null;
  }

  void cancelRoomSessionReentry() => floating.cancelRoomReentry();
  void setVideoPresentationVisible(bool visible) => setPresentationVisible(visible);

  Future<void> enablePip() async {
    if (pure_platform.PlatformUtils.isOhos) {
      await _enableOhosPip();
      return;
    }
    _pipStateSub ??= windowsPipDriver.onPipChanged.listen((pip) {
      // The pip driver is the authority on whether the presentation is
      // active; without this bridge the room UI never learns the window
      // changed and keeps rendering the full room inside the shrunk frame.
      isInPip.value = pip;
    });
    isPipPreparing.value = true;
    try {
      // The kernel chain forwards requests without lifecycle calls. The
      // mobile path only installs its system-pip implementation and starts
      // observing the platform status stream during initialize(); without it
      // every pip request throws "no system pip implementation" and the
      // Android back gesture silently falls back to leaving the room.
      await windowsPipDriver.initialize();
      // Both platforms size the small window from the video's shape. Mobile
      // refuses to enter PiP at all without a positive size.
      final ratio = currentPresentationAspectRatio;
      windowsPipDriver.onVideoSize((ratio * 1000).round(), 1000);
      final driver = kernel.presentationDriver;
      if (driver != null) {
        await driver.apply(handle?.id ?? PlayerId('livepool'), PresentationRequest.pip());
      }
    } finally {
      isPipPreparing.value = false;
    }
  }

  /// 鸿蒙小窗：原生另建一条 SURFACE + AVPlayer 的渲染道，Flutter 侧让出画面与声音。
  ///
  /// 系统 PiP 只能承载 SURFACE 型 XComponent，应用里的视频是 Flutter 纹理，
  /// 所以这里不是「把现有画面搬过去」，而是把流地址交给原生重开一窗。
  Future<void> _enableOhosPip() async {
    final String url = commit?.currentUrl ?? '';
    if (url.isEmpty) {
      throw StateError('pip: no playback source');
    }
    if (_ohosPipActive) return;
    isPipPreparing.value = true;
    // 先让主播放器让声并释放解码器/带宽，再起原生小窗：前台手动进小窗时
    // 两路 AVPlayer 同时拉同一路直播流会互相抢资源，小窗起播那几秒就卡顿。
    // 这里提前置位小窗状态，避免 pause() 触发的预备同步把正在起的窗 stop 掉。
    _ohosPipActive = true;
    _ohosPipPaused = true;
    _ohosPipPausedAt = DateTime.now();
    isInPip.value = true;
    try {
      await pause();
      final double ratio = currentPresentationAspectRatio;
      final int height = 1280;
      final String? failure = await PipBridge.start(
        url: url,
        title: _room?.title ?? '',
        width: (height * ratio).round().clamp(1, 4096),
        height: height,
        // 固定静音是小窗里最容易漏的一处：那里是另一条原生 AVPlayer。
        muted: SettingsService.to.vol.forceMute,
      );
      if (failure != null) {
        throw StateError('pip: $failure');
      }
    } catch (error) {
      _ohosPipActive = false;
      _ohosPipPaused = false;
      _ohosPipPausedAt = null;
      isInPip.value = false;
      if (!_closed && !_disposed) {
        try {
          await resume();
        } catch (_) {}
      }
      rethrow;
    } finally {
      isPipPreparing.value = false;
    }
  }

  /// 前台预备小窗（切后台由系统自动起窗）。只在真在播时才有意义。
  Future<void> prepareOhosPip() async {
    if (!pure_platform.PlatformUtils.isOhos) return;
    if (_closed || _disposed) return;
    final String url = commit?.currentUrl ?? '';
    if (url.isEmpty) return;
    if (isInPip.value || isPipPreparing.value) return;
    final double ratio = currentPresentationAspectRatio;
    const int height = 1280;
    AvPlayerChannel.instance.log('[pip] prepare ratio=${ratio.toStringAsFixed(4)} room=${_room?.roomId}');
    plTrace('[pip] prepare request room=${_room?.roomId} ratio=${ratio.toStringAsFixed(4)} url=${_tailUrl(url)}');
    final String? failure = await PipBridge.prepare(
      url: url,
      width: (height * ratio).round().clamp(1, 4096),
      height: height,
      // 切后台那一拍系统会自己起窗，这条路径没有机会再问一次静音状态。
      muted: SettingsService.to.vol.forceMute,
    );
    if (failure != null) {
      plTrace('[pip] prepare failed: $failure room=${_room?.roomId} url=${_tailUrl(url)}');
      return;
    }
    _ohosPipPreparedAspect = ratio;
    plTrace('[pip] prepared for background auto start room=${_room?.roomId} url=${_tailUrl(url)}');
  }

  /// 原生小窗状态回调：手动按钮与「切后台自动起窗」两条路共用。
  ///
  /// `active=true` 表示系统小窗已经在出画，Flutter 播放器要让出声音；
  /// `active=false` 表示小窗被用户关掉或被系统回收，回到应用内播放。
  Future<void> handleOhosPipState(bool active) async {
    plTrace(
      '[pip] native state active=$active inPip=$_ohosPipActive lifecycle=${WidgetsBinding.instance.lifecycleState}',
    );
    if (_closed || _disposed) {
      // 房间已关：原生迟到的回调不能再改全局播放器/小窗状态。
      plTrace('[pip] ignore state after close active=$active');
      return;
    }
    if (active) {
      if (_ohosPipActive) return;
      _ohosPipActive = true;
      isInPip.value = true;
      // 小窗自己出声音，主播放器让出来，否则两路声音会叠在一起。
      _ohosPipPaused = true;
      _ohosPipPausedAt = DateTime.now();
      await pause();
      return;
    }
    if (!_ohosPipActive) return;
    _ohosPipActive = false;
    isInPip.value = false;
    // 前台才恢复播放；后台只标记收窗，避免「手机锁着却突然出声」。
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      _ohosPipPaused = false;
      await _resumeAfterPip();
    } else {
      plTrace('[pip] window closed in background, keep paused');
    }
  }

  /// Leaves picture-in-picture and restores the window.
  Future<void> exitPip() async {
    if (pure_platform.PlatformUtils.isOhos) {
      await PipBridge.stop();
      if (_ohosPipActive) {
        _ohosPipActive = false;
        _ohosPipPaused = false;
        isInPip.value = false;
        await _resumeAfterPip();
      }
      return;
    }
    final driver = kernel.presentationDriver;
    if (driver != null) {
      await driver.apply(handle?.id ?? PlayerId('livepool'), PresentationRequest.normal());
    }
  }

  /// 回到前台时收拾鸿蒙小窗：还开着就收窗（收窗过程会恢复播放）；
  /// 已经在后台被关掉、当时没能恢复的，这里补一次。
  Future<void> restoreAfterOhosPip() async {
    if (!pure_platform.PlatformUtils.isOhos) return;
    plTrace('[pip] restore: isInPip=${isInPip.value} pausedForPip=$_ohosPipPaused');
    if (isInPip.value) {
      await exitPip();
      return;
    }
    if (!_ohosPipPaused) return;
    _ohosPipPaused = false;
    await _resumeAfterPip();
  }

  /// 从小窗回到前台：小窗一直在直播边缘，前台必须回到同一进度，不能停在
  /// 进小窗那一刻的暂停点。
  ///
  /// 1. 一秒内快速进出：原地 `resume()`，省掉一次重连黑窗；
  /// 2. 停得够久：重新开流是从直播边缘接上的唯一可靠方式（直播没有可 seek
  ///    的目标，mpv 只会接着旧缓冲放，永久落后小窗）。重开前先让平台重新
  ///    下发线路，避免拿过期签名地址重开直接解码失败；平台没有解析器或刷新
  ///    失败时退回 `retry()`（恢复策略会再兜一次刷新）；都不可行才原地恢复。
  Future<void> _resumeAfterPip() async {
    final DateTime? pausedAt = _ohosPipPausedAt;
    _ohosPipPausedAt = null;
    final Duration away = pausedAt == null ? Duration.zero : DateTime.now().difference(pausedAt);
    if (!shouldReopenAtLiveEdge(away)) {
      plTrace('[pip] resume from pip: quick toggle ${away.inMilliseconds}ms, plain resume');
      await resume();
      return;
    }
    plTrace('[pip] resume from pip: reopen for live edge after ${away.inMilliseconds}ms');
    if (await _reopenAtLiveEdgeAfterPip()) return;
    plTrace('[pip] resume from pip: reopen unavailable, plain resume');
    await resume();
  }

  /// 回前台重新开一路流，从直播边缘接上小窗的进度。
  ///
  /// 返回 false 表示当前状态不允许重开（房间已关、没有提交或重开失败），
  /// 调用方退回原地恢复。
  Future<bool> _reopenAtLiveEdgeAfterPip() async {
    final LiveRoom? room = _room;
    final FacadeStreamCommit? current = commit;
    if (_closed || _disposed || room == null || current == null) return false;

    // 先刷新线路：平台直播地址多带时效签名，小窗待久了旧地址可能已过期，
    // 直接重开旧地址就是之前「回前台弹解码失败」的来源。
    List<PlayerSource> sources = const <PlayerSource>[];
    if (_sourceResolver != null) {
      try {
        sources = await _refreshSources(_controller.sources);
        if (sources.isNotEmpty) plTrace('[pip] live edge sources refreshed: ${sources.length}');
      } catch (error) {
        plTrace('[pip] live edge source refresh failed: $error');
      }
      if (_closed || _disposed || !identical(_room, room)) return false;
    }

    _recovery.cancelForUserAction();
    _lastFailureReason = null;
    hasError.value = false;
    if (sources.isEmpty) {
      // 没有解析器或刷新失败：沿用当前线路重新 open，地址过期由恢复策略兜底。
      try {
        await retry();
        return true;
      } catch (error) {
        plTrace('[pip] live edge retry failed: $error');
        return false;
      }
    }
    return _startRecoveryPlay(sources, room);
  }

  Widget buildPiPOverlay({Widget? pictureCover}) => _PipOverlayView(
    facade: this,
    pictureCover: pictureCover,
    danmaku: _activeVideoController != null ? CompactDanmakuOverlay(controller: _activeVideoController) : null,
  );

  /// 日志里只留地址尾部：完整播放地址很长，还会带签名。
  String _tailUrl(String url) => url.length <= 20 ? url : '...${url.substring(url.length - 20)}';

  double get currentPresentationAspectRatio {
    final size = handle?.combinedSnapshot.geometry.videoSize;
    if (size == null || size.width <= 0 || size.height <= 0) {
      // 尺寸快照还没到时不能一律按 16:9 报：竖屏流会拿到一个横屏 PiP 窗口，
      // contain 缩放后四周全是黑边。声明的比例优先，都没有时按已观察到的
      // 方向（isVerticalVideo 由帧尺寸事件驱动）兜底。
      if (_declaredAspectRatio != null) return _declaredAspectRatio!;
      return isVerticalVideo.value ? 9 / 16 : 16 / 9;
    }
    return size.width / size.height;
  }

  double? _declaredAspectRatio;

  /// Applied once per source, so a reconnect does not seek back to the declared start.
  Duration? _pendingSeekAt;

  void _tryApplyPendingSeek() {
    final pending = _pendingSeekAt;
    if (pending == null || pending <= Duration.zero) return;
    final player = handle;
    if (player == null) return;
    if (player.playback.duration <= pending) return;
    _pendingSeekAt = null;
    unawaited(
      player.seek(pending).catchError((Object error, StackTrace stackTrace) {
        debugPrint('Seek to the declared start failed: $error');
      }),
    );
  }

  VideoSourceOrientation get effectiveVideoOrientation =>
      isVerticalVideo.value ? VideoSourceOrientation.portrait : VideoSourceOrientation.landscape;

  final Rx<VideoGeometrySnapshot> videoGeometryState = Rx<VideoGeometrySnapshot>(const VideoGeometrySnapshot.unknown());

  VideoGeometrySnapshot get videoGeometry => videoGeometryState.value;

  VideoGeometrySnapshot _computeVideoGeometry() {
    final size = handle?.combinedSnapshot.geometry.videoSize;
    if (size == null || size.width <= 0 || size.height <= 0) {
      return const VideoGeometrySnapshot.unknown();
    }
    final width = size.width.toInt();
    final height = size.height.toInt();
    final vertical = height > width;
    final orientation = vertical ? VideoOrientationKind.portrait : VideoOrientationKind.landscape;
    return VideoGeometrySnapshot(
      width: width,
      height: height,
      aspectRatio: width / height,
      orientation: orientation,
      candidateOrientation: orientation,
      stableSampleCount: 1,
      confidence: 1,
      observedAt: DateTime.now(),
    );
  }

  Duration get audioModeSwitchTimeout => PlaybackNetworkConfig.audioModeSwitchTimeout;

  Widget getVideoWidgetCompat(
    Object fit, {
    List<BoxFit>? fitList,
    Widget? controls,
    bool trackPipSource = false,
    Widget? pictureCover,
    Color? surfaceColor,
    double? videoViewportAspectRatio,
    Object? portraitFullscreenDisplayMode,
    Widget Function(Widget video)? videoWrapper,
  }) {
    final resolved = fit is int
        ? (fitList == null || fitList.isEmpty ? BoxFit.contain : fitList[fit.clamp(0, fitList.length - 1)])
        : fit as BoxFit;
    final video = getVideoWidget(resolved);
    // 裁剪只作用在视频这一层，弹幕/控制条是它的兄弟节点，必须留在外面。
    // 整块裁剪会把 overlay 一起放大切掉，那是另一回事。
    final Widget decoratedVideo = videoWrapper == null ? video : videoWrapper(video);
    final children = <Widget>[decoratedVideo, ?pictureCover, ?controls];
    if (children.length == 1) return decoratedVideo;
    // expand is load-bearing: a default (loose) Stack sizes itself to the
    // non-positioned child, and in an unbounded ancestor that hands the video
    // infinite constraints — MediaPlayerView's AspectRatio then throws
    // "BoxConstraints forces an infinite width and height" every frame and
    // the room shows nothing.
    return Stack(fit: StackFit.expand, children: children);
  }

  Future<void> close() async {
    _closed = true;
    _recovery.cancelForUserAction();
    // 鸿蒙的系统小窗是原生另一条播放道，「前台预备好的自动起窗」挂在原生侧而
    // 不是 Flutter 播放器上：这里不显式收掉，退出直播间或换房间之后切后台，
    // 系统还会照旧起窗，而这时候既没有当前房间的地址也没有让声约定，窗口就是
    // 一片空（白屏），或者停在上一个主播的流上。
    _ohosPipPreparedAspect = null;
    _ohosPipPausedAt = null;
    if (pure_platform.PlatformUtils.isOhos) {
      await PipBridge.stop();
      if (_ohosPipActive || isInPip.value) {
        _ohosPipActive = false;
        _ohosPipPaused = false;
        isInPip.value = false;
      }
    }
    await _sourceInterceptor?.release();
    await _controller.close();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _recovery.cancelForUserAction();
    _recovery.dispose();
    await _sourceInterceptor?.close();
    await _stateSub?.cancel();
    await _playingSub?.cancel();
    await _errorSub?.cancel();
    await _muteLockSub?.cancel();
    _muteLockSub = null;
    await _controller.dispose();
    await _stateSubject.close();
    await _playingSubject.close();
    await _transportSubject.close();
    await _errorSubject.close();
    await _commitSubject.close();
    await _loadingSubject.close();
    await _recoverySubject.close();
  }
}

@immutable
class FacadeStreamCommit {
  const FacadeStreamCommit({
    this.revision = 0,
    required this.room,
    List<String>? urls,
    String? currentUrl,
    this.currentLineIndex = 0,
    this.headers = const {},
    this.qualities = const [],
    this.currentQuality = 0,
    Object? source,
    Object? ownedSource,
    this.isAudioOnly = false,
    this.isLiving = true,
    this.dataSource = '',
    List<String>? playUrls,
    this.sourceQueryPolicies = const {},
    this.streamFacts = const {},
    this.hasUseDefaultResolution = true,
  }) : urls = urls ?? playUrls ?? const [],
       currentUrl = currentUrl ?? dataSource,
       ownedSource = source ?? ownedSource;

  final int revision;
  final LiveRoom room;
  final List<String> urls;
  final String currentUrl;
  final int currentLineIndex;
  final Map<String, String> headers;
  final List<LivePlayQuality> qualities;
  final int currentQuality;
  final Object? ownedSource;
  List<String> get linesOrUrls => urls;
  final bool isAudioOnly;
  final bool isLiving;
  final String dataSource;
  final Map<String, HlsSourceQueryPolicy> sourceQueryPolicies;

  final Map<String, LiveStreamFacts> streamFacts;
  final bool hasUseDefaultResolution;

  FacadeStreamCommit copyWith({
    String? dataSource,
    List<String>? playUrls,
    Object? source,
    Object? ownedSource,
    Map<String, HlsSourceQueryPolicy>? sourceQueryPolicies,
    Map<String, LiveStreamFacts>? streamFacts,
    Map<String, String>? headers,
    bool? isAudioOnly,
  }) => FacadeStreamCommit(
    revision: revision,
    room: room,
    urls: playUrls ?? urls,
    currentUrl: dataSource ?? currentUrl,
    currentLineIndex: currentLineIndex,
    headers: headers ?? this.headers,
    qualities: qualities,
    currentQuality: currentQuality,
    ownedSource: source ?? ownedSource ?? this.ownedSource,
    isAudioOnly: isAudioOnly ?? this.isAudioOnly,
    isLiving: isLiving,
    dataSource: dataSource ?? this.dataSource,
    sourceQueryPolicies: sourceQueryPolicies ?? this.sourceQueryPolicies,
    streamFacts: streamFacts ?? this.streamFacts,
    hasUseDefaultResolution: hasUseDefaultResolution,
  );
}

typedef RoomSessionSnapshot = FacadeStreamCommit;
typedef PlaybackSourceCommitSnapshot = FacadeStreamCommit;
typedef PlaybackSourceResolver = Future<PlaybackSourceRefreshResult> Function(PlaybackSourceRefreshRequest request);

extension FacadeStreamCommitLegacy on FacadeStreamCommit {
  List<String> get playUrls => urls;
  String get currentUrl_ => currentUrl;
  Map<String, HlsSourceQueryPolicy> get queryPolicies => sourceQueryPolicies;
  PlaybackSourceQualitySelection? get selection => qualities.isEmpty
      ? null
      : PlaybackSourceQualitySelection(
          qualities: qualities,
          currentQuality: currentQuality,
          sourceQueryPolicies: sourceQueryPolicies,
          streamFacts: streamFacts,
        );
}

@immutable
class PlaybackSourceRefreshRequest {
  const PlaybackSourceRefreshRequest({
    required this.currentLineIndex,
    required this.advanceLine,
    required this.currentUrl,
    this.currentSource,
    this.currentQuality,
  });
  final int currentLineIndex;
  final bool advanceLine;
  final String? currentUrl;
  final Object? currentSource;
  final LivePlayQuality? currentQuality;
}

@immutable
class PlaybackSourceRefreshResult {
  const PlaybackSourceRefreshResult({
    required this.urls,
    required this.preferredLineIndex,
    this.refreshAt,
    this.invalidAt,
    this.selection,
    this.startAt = Duration.zero,
  }) : ownedSource = null;

  const PlaybackSourceRefreshResult.owned({
    required Object? source,
    this.refreshAt,
    this.invalidAt,
    this.selection,
    this.startAt = Duration.zero,
  }) : ownedSource = source,
       urls = const [],
       preferredLineIndex = 0;

  final Object? ownedSource;
  List<String> get linesOrUrls => urls;
  bool get hasSources => ownedSource != null || urls.isNotEmpty;
  final List<String> urls;
  final int preferredLineIndex;
  final DateTime? refreshAt;
  final DateTime? invalidAt;
  final PlaybackSourceQualitySelection? selection;

  final Duration startAt;
}

@immutable
class PlaybackSourceQualitySelection {
  const PlaybackSourceQualitySelection({
    required this.qualities,
    required this.currentQuality,
    this.sourceQueryPolicies = const {},
    this.streamFacts = const {},
    this.declaredAspectRatio,
    this.startAt = Duration.zero,
  });
  final List<LivePlayQuality> qualities;
  final int currentQuality;
  final Map<String, HlsSourceQueryPolicy> sourceQueryPolicies;

  final Map<String, LiveStreamFacts> streamFacts;

  final double? declaredAspectRatio;

  final Duration startAt;
}

/// The desktop/system PiP surface: hover reveals the controls (a large
/// centered play/pause plus corner actions), the video corners are rounded,
/// and the pointer drag hands the window to the native move loop. Touch
/// platforms keep the controls always visible — there is no hover there.
class _PipOverlayView extends StatefulWidget {
  const _PipOverlayView({required this.facade, required this.danmaku, this.pictureCover});

  final LivePlayerFacade facade;
  final Widget? danmaku;

  final Widget? pictureCover;

  @override
  State<_PipOverlayView> createState() => _PipOverlayViewState();
}

class _PipOverlayViewState extends State<_PipOverlayView> {
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _reassertContain();
  }

  void _reassertContain() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.facade.changeVideoFit(BoxFit.contain);
    });
  }

  bool get _isTouchDevice {
    return defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;
  }

  // 触屏（移动端）的画中画不显示任何 UI 控件：窗口小，控件只会挡住画面，
  // 系统的 PiP 窗口本身就带播放/暂停和全屏手势。桌面保留 hover 显隐。
  bool get _showControls => !_isTouchDevice && _hovered;

  @override
  Widget build(BuildContext context) {
    final facade = widget.facade;
    // 鸿蒙的系统小窗是原生另开的窗口（PipBridge → PiPWindow + AVPlayer），画面
    // 不在 Flutter 里。这里再挂一份视频只会让应用页面里多出一块重复的静止画面，
    // 所以只说明「画面在小窗」，并给一个回应用的出口。
    if (pure_platform.PlatformUtils.isOhos) {
      return ColoredBox(
        color: Colors.black,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.picture_in_picture_alt_rounded, size: 40, color: Colors.white70),
              const SizedBox(height: 12),
              Text(
                i18n('pip_native_window_playing'),
                style: const TextStyle(color: Colors.white70, fontSize: 14),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              OutlinedButton(onPressed: () => unawaited(facade.exitPip()), child: Text(i18n('pip_back_to_app'))),
            ],
          ),
        ),
      );
    }
    // The adapter's viewport fit is shared state across every view of this
    // handle: the fullscreen page may have left it at the user's fit-height
    // preference, and fit-height in a compact window whose shape differs
    // from the video overflows and crops the picture. The compact face
    // always shows the whole picture; re-assert contain on every rebuild
    // (the adapter notifier dedupes no-op writes). Leaving PiP remounts the
    // room's own view, which re-applies the user's preference.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) facade.changeVideoFit(BoxFit.contain);
    });
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          // expand keeps MediaPlayerView off infinite constraints if this
          // Scaffold's body is ever composed inside a loose/unbounded ancestor.
          fit: StackFit.expand,
          children: [
            // Rounded video corners: the window itself is rounded by the
            // desktop backend; the clip keeps the surface corners soft even
            // where the system does not round (older Windows). 移动端的系统
            // PiP 窗口是方的且自己管理外观，别再裁圆角——圆角会切掉画面四角。
            ClipRRect(
              borderRadius: _isTouchDevice ? BorderRadius.zero : BorderRadius.circular(12),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // 触屏端（Android/iOS 系统 PiP）不挂任何手势识别器：Flutter
                  // 一旦消费了拖动，系统的 PiP 窗口就收不到事件，窗口拖不动、
                  // 单击也不会弹出系统的播放/关闭菜单。让系统全权处理。
                  // 桌面小窗没有系统手势，surface 手势是唯一的操作入口。
                  if (_isTouchDevice)
                    facade.getVideoWidget(BoxFit.contain)
                  else
                    GestureDetector(
                      // The video surface stays gesture-first: single tap
                      // toggles playback, double tap leaves PiP, and a drag
                      // hands the pointer to the native caption-drag loop —
                      // the compact window has no title bar, so a
                      // surface-initiated drag is the only way to move it.
                      onDoubleTap: () => unawaited(facade.exitPip()),
                      onTap: facade.togglePlayPause,
                      onPanStart: (_) => unawaited(windowsPipWindow.startDragging()),
                      child: facade.getVideoWidget(BoxFit.contain),
                    ),
                  ?widget.pictureCover,
                  if (widget.danmaku != null) Positioned.fill(child: widget.danmaku!),
                ],
              ),
            ),
            // Hover-revealed center play/pause: large enough to hit from a
            // small floating window without aiming.
            Center(
              child: IgnorePointer(
                ignoring: !_showControls,
                child: AnimatedOpacity(
                  opacity: _showControls ? 1 : 0,
                  duration: const Duration(milliseconds: 160),
                  child: StreamBuilder<bool>(
                    stream: facade.onPlaying,
                    initialData: facade.isPlayingNow,
                    builder: (context, snapshot) {
                      final isPlay = snapshot.data ?? true;
                      return IconButton.filledTonal(
                        iconSize: 56,
                        tooltip: isPlay ? '暂停' : '播放',
                        style: IconButton.styleFrom(backgroundColor: Colors.black45, foregroundColor: Colors.white),
                        icon: Icon(isPlay ? Icons.pause_rounded : Icons.play_arrow_rounded),
                        onPressed: facade.togglePlayPause,
                      );
                    },
                  ),
                ),
              ),
            ),
            // Corner actions share the hover reveal.
            Positioned(
              right: 8,
              top: 8,
              child: IgnorePointer(
                ignoring: !_showControls,
                child: AnimatedOpacity(
                  opacity: _showControls ? 1 : 0,
                  duration: const Duration(milliseconds: 160),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _pipControlButton(
                        icon: Icons.open_in_full_rounded,
                        semanticLabel: '回到直播间',
                        onTap: facade.exitPip,
                      ),
                      const SizedBox(width: 6),
                      _pipControlButton(
                        icon: Icons.close_rounded,
                        semanticLabel: '关闭',
                        onTap: () async {
                          // Leaving the presentation first: closing playback
                          // alone would strand the window in its shrunk
                          // frameless state.
                          await facade.exitPip();
                          await facade.close();
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pipControlButton({
    required IconData icon,
    required String semanticLabel,
    required Future<void> Function() onTap,
  }) {
    return IconButton(
      iconSize: 26,
      tooltip: semanticLabel,
      style: IconButton.styleFrom(backgroundColor: Colors.black45, foregroundColor: Colors.white),
      icon: Icon(icon),
      onPressed: () => unawaited(onTap()),
    );
  }
}

/// Backend id for an engine choice.
///
/// HarmonyOS has exactly one working engine — the platform AVPlayer — while
/// the UI keeps offering the same three names on every platform (the room's
/// engine picker is shared). Mapping 'mpv' onto the AVPlayer backend there is
/// what keeps that picker honest: asking for the default engine gets the
/// engine that can actually decode, and asking for ijk/exo (unregistered on
/// OHOS) falls back to scoring, which lands on AVPlayer as well.
String backendIdOfEngine(PlayerEngine engine) => switch (engine) {
  PlayerEngine.mediaKit => pure_platform.PlatformUtils.isOhos ? kAvPlayerBackendId : kMediaKitPlayerBackendId,
  PlayerEngine.fijk => kIjkPlayerBackendId,
  PlayerEngine.exo => kBetterPlayerBackendId,
};
