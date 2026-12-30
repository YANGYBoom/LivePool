import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:media_core/media_core.dart';

import 'av_player_events.dart';

/// Backend id of the HarmonyOS AVPlayer adapter.
const String kAvPlayerBackendId = 'avplayer';

/// [PlayerAdapter] backed by the HarmonyOS system media engine (AVPlayer).
///
/// The engine decodes through the platform's own pipeline (H.264/H.265 in
/// hardware, AAC/MP3 audio) and writes the picture into an external texture
/// the Flutter engine owns, so the picture is a normal composited layer: the
/// room's controls, danmaku and PiP chrome draw on top of it without a
/// platform view's z-order problems.
///
/// It is deliberately a thin transport. Everything the app knows about live
/// playback policy — retry ladders, line switching, quality pins — stays in
/// media_core; this class only moves commands to the platform and platform
/// reports back.
final class AvPlayerAdapter extends PlayerAdapterBase implements PlayerVideo {
  AvPlayerAdapter({super.id = kAvPlayerBackendId, PlayerAdapterCapabilities capabilities = defaultCapabilities})
    : super(capabilities: capabilities);

  /// What the platform engine can actually do.
  ///
  /// `supportsAudioOnly` is declared because the adapter implements it — by
  /// detaching the rendering surface — and not because AVPlayer can stop
  /// decoding the video track; see [onSetAudioOnly].
  ///
  /// `supportsRateControl` stays false: the platform only accepts a fixed
  /// enumeration of speeds, which is not the general contract, and live
  /// streams have nothing to speed up.
  ///
  /// `supportsVideoFrameProgress` stays false: AVPlayer exposes a
  /// `startRenderFrame` callback, but this build never raises it, and a
  /// backend that promises per-frame progress must actually report it.
  static const PlayerAdapterCapabilities defaultCapabilities = PlayerAdapterCapabilities(
    supportsLive: true,
    supportsSeek: true,
    supportsPause: true,
    supportsStop: true,
    supportsVolumeControl: true,
    supportsAudioOnly: true,
    supportsVideoSizeChanged: true,
    supportsVideoFrameProgress: false,
    supportsBufferingProgress: true,
    supportsHardwareDecoder: true,
    supportedProtocols: {'http', 'https', 'hls', 'dash', 'file'},
    supportedFormats: {'hls', 'flv', 'mp4', 'mkv', 'mpegTs', 'ts', 'dash', 'mpd', 'm4a', 'mp3'},
  );

  final ValueNotifier<BoxFit> _fitNotifier = ValueNotifier<BoxFit>(BoxFit.contain);
  final ValueNotifier<Size?> _videoSizeNotifier = ValueNotifier<Size?>(null);

  StreamSubscription<AvPlayerEvent>? _eventSubscription;
  Completer<void>? _prepared;

  int? _playerId;
  int? _textureId;
  BoxFit _videoFit = BoxFit.contain;
  bool _audioOnly = false;

  /// Whether the source being played is a live stream.
  ///
  /// A live engine completion is never "the video finished": it means the CDN
  /// closed the connection (斗鱼's web-h5 FLV answers with ~0.5 s of media and
  /// then EOS). Reporting it as a plain completion left the room on a frozen
  /// frame behind an endless "正在缓冲" cover with no retry; a live end is a
  /// failed line, so it goes through the same error path as any other failure.
  bool _live = false;

  /// Whether the engine is currently stalled waiting for data.
  ///
  /// Buffer-percentage reports arrive far more often than the state changes,
  /// so the flag is tracked here and the percentages are forwarded on top of
  /// it instead of re-asserting "buffering" on every sample.
  bool _buffering = false;

  /// Whether the platform surface is attached to the picture.
  bool get _surfaceEnabled => !_audioOnly;

  /// The texture the video layer renders, once [onInitialize] has run.
  int? get textureId => _textureId;

  /// Size of the decoded picture, when the engine has reported it.
  ValueListenable<Size?> get videoSize => _videoSizeNotifier;

  /// Current viewport fit, as a listenable for the surface widget.
  ValueListenable<BoxFit> get fitListenable => _fitNotifier;

  /// Events arrive through one process-wide stream, so the base's
  /// source-scoped gate stays open and the adapter filters by id itself.
  @override
  bool get gatesSourceEvents => false;

  /// A failure reported while a source is being opened means the source did
  /// not open — the caller must not be told "opened" first.
  @override
  bool get engineReportsOpenFailure => true;

  AvPlayerChannel get _channel => AvPlayerChannel.instance;

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  @override
  Future<void> onInitialize(PlayerAdapterContext context) async {
    final ({int playerId, int textureId}) handle;
    try {
      handle = await _channel.create();
    } catch (error) {
      await _channel.log('adapter init FAILED: $error');
      rethrow;
    }

    _playerId = handle.playerId;
    _textureId = handle.textureId;
    await _channel.log('adapter init: player=${handle.playerId} texture=${handle.textureId}');

    _eventSubscription = _channel.events.where((event) => event.playerId == handle.playerId).listen(_onEvent);

    final volume = context.config.volume;
    if (volume != 1.0) {
      await _channel.setVolume(handle.playerId, volume.clamp(0.0, 1.0));
    }
  }

  @override
  Future<void> onOpen(PlayerSource source) async {
    final playerId = _playerId;
    if (playerId == null) {
      throw StateError('$runtimeType has no platform player.');
    }
    await _channel.log('open: ${source.uri} headers=${source.headers?.values.keys.toList()}');

    // 不要把上一次的画面尺寸清成 null：原生对同一路流重新 open 时未必会
    // 立刻再报一次 size，而纹理在 size 为空时会按 16:9 兜底并铺满父容器，
    // 竖屏流（小窗回来 retry 后）就会被横向拉伸。保留上一帧几何直到新尺寸到达。
    _buffering = false;
    _live = source.isLive;
    _prepared = Completer<void>();

    final url = source.uri.toString();
    final headers = source.headers?.values ?? const <String, String>{};

    await _channel.open(playerId: playerId, url: url, headers: headers);

    // Opening is not done when the URL is handed over: the engine still has
    // to probe the container and produce a first frame. Waiting here is what
    // keeps the room on its loading state instead of showing a black picture
    // that never fills in, and what turns a dead line into an error the
    // recovery ladder can act on.
    await _awaitPrepared(live: source.isLive, uri: source.uri);
    await _channel.log('opened: ${source.uri}');
  }

  /// 等 `prepared` 的上限：直播比点播短，HLS 又要比 FLV 长。
  ///
  /// 来秀的 flv 有时会卡在 prepare 阶段——数据在正常下载（实测 ~2.5 Mbps），
  /// 但原生解封装迟迟不进 `prepared`，要等上层放弃并释放才继续。原来统一等
  /// 12 秒，直播的每一秒都是纯损失：直播没有回看价值，"早点失败、让上层换线
  /// 或重试"比"让用户盯着缓冲圈 12 秒"更划算。
  ///
  /// HLS 例外：起播必须先拿到清单、再下载切片，斗鱼原画 2K60 一个切片就有
  /// 4.2 MB（4.17 s / ~8 Mbps），实证 6 秒内到不了 `prepared`。这个上限按封装
  /// 分开，FLV 仍然快失败。
  static const Duration _livePrepareTimeout = Duration(seconds: 6);
  static const Duration _liveHlsPrepareTimeout = Duration(seconds: 12);
  static const Duration _onDemandPrepareTimeout = Duration(seconds: 12);

  Future<void> _awaitPrepared({required bool live, required Uri uri}) async {
    final prepared = _prepared;
    if (prepared == null) {
      return;
    }
    final bool hls = uri.path.toLowerCase().endsWith('.m3u8');
    final timeout = !live
        ? _onDemandPrepareTimeout
        : hls
        ? _liveHlsPrepareTimeout
        : _livePrepareTimeout;
    try {
      await prepared.future.timeout(timeout);
    } on TimeoutException {
      throw StateError(
        'AVPlayer did not reach the prepared state in time '
        '(${timeout.inSeconds}s).',
      );
    } finally {
      _prepared = null;
    }
  }

  @override
  Future<void> onAfterOpen(PlayerSource source) async {
    if (_audioOnly) {
      await _applySurfaceState();
    }
  }

  @override
  Future<void> onPlay() async {
    final playerId = _playerId;
    if (playerId == null) return;
    await _channel.play(playerId);
  }

  @override
  Future<void> onPause() async {
    final playerId = _playerId;
    if (playerId == null) return;
    await _channel.pause(playerId);
  }

  @override
  Future<void> onStop() async {
    final playerId = _playerId;
    if (playerId == null) return;
    await _channel.stop(playerId);
  }

  @override
  Future<void> onSeek(Duration position) async {
    final playerId = _playerId;
    if (playerId == null) return;
    await _channel.seek(playerId, position);
  }

  @override
  Future<void> silenceNow() async {
    final playerId = _playerId;
    if (playerId == null) return;
    await Future.wait<void>(<Future<void>>[_channel.setVolume(playerId, 0), _channel.pause(playerId)]);
  }

  @override
  Future<void> onSetVolume(double volume) async {
    final playerId = _playerId;
    if (playerId == null) return;
    await _channel.setVolume(playerId, volume.clamp(0.0, 1.0));
  }

  @override
  Future<void> onSetRate(double rate) async {
    // Declared unsupported; the platform's speed control is a fixed
    // enumeration that does not model an arbitrary rate.
  }

  @override
  Future<void> onSetAudioOnly(bool audioOnly) async {
    _audioOnly = audioOnly;
    await _applySurfaceState();
  }

  Future<void> _applySurfaceState() async {
    final playerId = _playerId;
    if (playerId == null) return;
    await _channel.setVideoSurfaceEnabled(playerId, _surfaceEnabled);
  }

  @override
  Future<void> onClose() async {
    final playerId = _playerId;
    if (playerId == null) return;
    await _channel.stop(playerId);
  }

  @override
  Future<void> onDispose() async {
    await _eventSubscription?.cancel();
    _eventSubscription = null;

    final playerId = _playerId;
    _playerId = null;
    _textureId = null;
    if (playerId != null) {
      try {
        await _channel.release(playerId);
      } on PlatformException catch (error) {
        debugPrint('AvPlayerAdapter: release failed: $error');
      }
    }

    _fitNotifier.dispose();
    _videoSizeNotifier.dispose();
  }

  // ---------------------------------------------------------------------------
  // PlayerVideo
  // ---------------------------------------------------------------------------

  @override
  bool get available => !isDisposed && !_audioOnly && _textureId != null;

  @override
  void setVideoFit(BoxFit fit) {
    if (_videoFit == fit || isDisposed) return;
    _videoFit = fit;
    _fitNotifier.value = fit;
  }

  @override
  Widget build() {
    final textureId = _textureId;
    if (textureId == null || !available) {
      return const SizedBox.shrink();
    }
    return _AvPlayerTexture(textureId: textureId, fit: _fitNotifier, size: _videoSizeNotifier);
  }

  @override
  Future<void> attach() async {}

  @override
  Future<void> detach() async {}

  // ---------------------------------------------------------------------------
  // Platform reports
  // ---------------------------------------------------------------------------

  void _onEvent(AvPlayerEvent event) {
    switch (event.type) {
      case AvPlayerEventType.prepared:
        _channel.log('event: prepared');
        final prepared = _prepared;
        if (prepared != null && !prepared.isCompleted) {
          prepared.complete();
        }
      case AvPlayerEventType.playing:
        emitPlaying();
      case AvPlayerEventType.paused:
        emitPaused();
      case AvPlayerEventType.stopped:
        break;
      case AvPlayerEventType.completed:
        if (_live) {
          // A live stream has no end: EOS is the CDN hanging up. Treated as a
          // completion it would leave the picture frozen and the room waiting
          // for data that never comes; as a failure the line is retried or
          // replaced, and the user sees the failure instead of a spinner.
          _channel.log('live stream ended (EOS)');
          reportEngineError(code: PlayerErrorCode.streamEndedUnexpectedly, message: '直播流已结束：CDN 关闭了连接');
          break;
        }
        emitCompleted();
      case AvPlayerEventType.buffering:
        _buffering = event.isBuffering;
        emitBuffering(_buffering);
      case AvPlayerEventType.bufferProgress:
        final percent = event.percent;
        if (percent == null) {
          break;
        }
        // Carries the ratio only: the transport state is what the native
        // start/end transitions said, not whatever the last sample implies.
        emitBuffering(_buffering, progress: (percent / 100).clamp(0.0, 1.0));
      case AvPlayerEventType.position:
        final positionMs = event.intValue;
        if (positionMs != null) {
          emitPositionChanged(Duration(milliseconds: positionMs));
        }
      case AvPlayerEventType.duration:
        final data = event.data['durationMs'];
        final durationMs = data is num ? data.toInt() : null;
        if (durationMs != null && durationMs > 0) {
          emitDurationChanged(Duration(milliseconds: durationMs));
        }
      case AvPlayerEventType.size:
        final width = (event.data['width'] as num?)?.toInt();
        final height = (event.data['height'] as num?)?.toInt();
        if (width != null && height != null && width > 0 && height > 0) {
          _channel.log('event: size ${width}x$height');
          _videoSizeNotifier.value = Size(width.toDouble(), height.toDouble());
          emitVideoSizeChangedIfChanged(width, height);
        }
      case AvPlayerEventType.frame:
        // Never raised by this build; the capability is false so the emitter
        // must not be called (it asserts on an undeclared signal).
        break;
      case AvPlayerEventType.error:
        _channel.log('event: error ${event.message}');
        final prepared = _prepared;
        if (prepared != null && !prepared.isCompleted) {
          prepared.completeError(StateError(event.message ?? 'AVPlayer error'));
        }
        reportEngineError(message: event.message ?? 'AVPlayer error');
      case AvPlayerEventType.unknown:
        break;
    }
  }
}

/// Paints the platform texture, letterboxed by the current [BoxFit].
///
/// The texture arrives at the decoded resolution, so its box has to be fitted
/// against the viewport the host gives the player; painting it into the whole
/// viewport would stretch a 4:3 stream across a 16:9 screen.
final class _AvPlayerTexture extends StatelessWidget {
  const _AvPlayerTexture({required this.textureId, required this.fit, required this.size});

  final int textureId;
  final ValueListenable<BoxFit> fit;
  final ValueListenable<Size?> size;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<BoxFit>(
      valueListenable: fit,
      builder: (context, fitValue, _) {
        return ValueListenableBuilder<Size?>(
          valueListenable: size,
          builder: (context, sizeValue, _) {
            return LayoutBuilder(
              builder: (context, constraints) {
                final texture = Texture(textureId: textureId);
                if (sizeValue == null || sizeValue.isEmpty) {
                  // Some FLV streams (e.g. Douyu direct FLV) can stay in
                  // `prepared/playing` without reporting a video size on the
                  // emulator. Keep the texture painted with a 16:9 fallback so
                  // decoded frames still reach the screen; a later size event
                  // replaces the fallback with the exact geometry.
                  return ClipRect(
                    child: Center(
                      child: AspectRatio(aspectRatio: 16 / 9, child: texture),
                    ),
                  );
                }
                final box = constraints.biggest;
                if (box.isEmpty) {
                  return texture;
                }
                final fitted = applyBoxFit(fitValue, sizeValue, box);
                final destination = fitted.destination;
                return ClipRect(
                  child: Center(
                    child: SizedBox(width: destination.width, height: destination.height, child: texture),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}
