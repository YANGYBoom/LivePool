import 'dart:async';

import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/domain/global_player_service.dart';
import 'package:livepool/domains/live/domain/live_player_facade.dart';

/// 起播遮挡层：在画面真正「播稳」之前，用封面 + 转圈盖住视频。
///
/// 为什么需要它：鸿蒙 AVPlayer 走 FLV 直播时，`prepared` 时通常只有
/// 0.5~1.6 s 缓冲就直接开播，播一两秒必然欠载；欠载之后播放器要等缓存
/// 重新涨到 4~5 s 才恢复（这个门槛由播放器内部决定，`setPlaybackStrategy`
/// 的起播/止播水位线在这条链路上改不动）。于是用户看到的是"播一下、
/// 冻住几秒、又接着播"——像是自己暂停了。
///
/// 那几秒既然免不了，就不要让用户看见半个画面：先盖住，等连续播放
/// [stablePlayWindow] 且期间没有再进缓冲，再淡出揭开。用户读到的就变成
/// "正在缓冲 → 开始播放"，而不是"播放器坏了"。
class PlaybackStartingCover extends StatefulWidget {
  const PlaybackStartingCover({
    super.key,
    required this.room,
    this.stablePlayWindow = const Duration(milliseconds: 1200),
    this.maxHold = const Duration(seconds: 15),
  });

  final LiveRoom room;

  /// 连续干净播放多久算「播稳了」。太短会在下一次欠载时刚揭开又冻住。
  final Duration stablePlayWindow;

  /// 兜底：无论如何不超过这么久，避免异常态下一直盖着。
  final Duration maxHold;

  @override
  State<PlaybackStartingCover> createState() => _PlaybackStartingCoverState();
}

class _PlaybackStartingCoverState extends State<PlaybackStartingCover> {
  static const _revealDuration = Duration(milliseconds: 320);

  StreamSubscription<bool>? _bufferingSub;
  StreamSubscription<bool>? _transportSub;
  StreamSubscription<FacadeStreamCommit?>? _commitSub;

  Timer? _stableTimer;
  Timer? _maxHoldTimer;
  Timer? _watchdog;

  bool _visible = true;
  bool _revealing = false;

  @override
  void initState() {
    super.initState();
    final player = GlobalPlayerService.instance.player;
    // 播放已经稳定时重建遮挡层（例如切换全屏换了外层布局）不应再盖一次
    // 「正在缓冲」：只有当前确实在起播/缓冲时才显示。
    if (player.isTransportPlaying && !player.isBuffering) {
      _visible = false;
    }
    _bufferingSub = player.onBuffering.listen((_) => _evaluate());
    _transportSub = player.onTransportPlaying.listen((_) => _evaluate());
    // 换台/换清晰度/换线路都会重新开流，遮挡层要重新盖回去。
    _commitSub = player.onCommitChanged.listen((_) => _restart());
    if (_visible) {
      _armMaxHold();
      // 两个状态流只在「变化」时说话，起播这几秒里靠这个低频巡检兜底；
      // 遮挡层最多存在 [PlaybackStartingCover.maxHold]，不会长期占着定时器。
      _watchdog = Timer.periodic(const Duration(milliseconds: 400), (_) => _evaluate());
    }
  }

  @override
  void dispose() {
    _bufferingSub?.cancel();
    _transportSub?.cancel();
    _commitSub?.cancel();
    _stableTimer?.cancel();
    _maxHoldTimer?.cancel();
    _watchdog?.cancel();
    super.dispose();
  }

  void _armMaxHold() {
    _maxHoldTimer?.cancel();
    _maxHoldTimer = Timer(widget.maxHold, () {
      if (!mounted) return;
      _reveal(force: true);
    });
  }

  void _restart() {
    if (!mounted) return;
    _stableTimer?.cancel();
    _stableTimer = null;
    if (_visible) {
      _armMaxHold();
      return;
    }
    setState(() {
      _visible = true;
      _revealing = false;
    });
    _armMaxHold();
    _watchdog ??= Timer.periodic(const Duration(milliseconds: 400), (_) => _evaluate());
  }

  void _evaluate() {
    if (!mounted || !_visible || _revealing) return;
    final player = GlobalPlayerService.instance.player;
    // 终局失败时不要把"正在缓冲"继续盖满 maxHold：失败浮层已经把结论说清楚，
    // 底下再转 15 秒的圈只会让人以为是另一个问题。
    if (player.hasError.value) {
      _reveal(force: true);
      return;
    }
    if (!player.isTransportPlaying || player.isBuffering) {
      // 还没开始播，或者正卡在缓冲：重新计时。
      _stableTimer?.cancel();
      _stableTimer = null;
      return;
    }
    if (_stableTimer?.isActive ?? false) return;
    _stableTimer = Timer(widget.stablePlayWindow, () {
      if (!mounted) return;
      final current = GlobalPlayerService.instance.player;
      if (!current.isTransportPlaying || current.isBuffering) return;
      _reveal();
    });
  }

  void _reveal({bool force = false}) {
    if (!mounted || !_visible) return;
    final player = GlobalPlayerService.instance.player;
    if (!force && (!player.isTransportPlaying || player.isBuffering)) return;
    _stableTimer?.cancel();
    _stableTimer = null;
    _maxHoldTimer?.cancel();
    _maxHoldTimer = null;
    _watchdog?.cancel();
    _watchdog = null;
    setState(() => _revealing = true);
    Future<void>.delayed(_revealDuration, () {
      if (!mounted) return;
      setState(() => _visible = false);
    });
  }

  String get _coverImage {
    for (final candidate in <String?>[widget.room.cover, widget.room.avatar]) {
      final normalized = normalizeNetworkImageUrl(candidate);
      if (normalized.isNotEmpty) return normalized;
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    final image = _coverImage;
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: _revealing ? 0 : 1,
        duration: _revealDuration,
        curve: Curves.easeOut,
        child: ColoredBox(
          key: const ValueKey('playback-starting-cover'),
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (image.isNotEmpty)
                Image.network(
                  image,
                  fit: BoxFit.cover,
                  headers: networkImageHeaders(image),
                  errorBuilder: (context, error, stackTrace) => const SizedBox.expand(),
                ),
              // 压暗到能看清转圈，也遮住低分辨率的封面。
              ColoredBox(color: Colors.black.withValues(alpha: .48)),
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox.square(
                          dimension: 34,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.6,
                            color: Colors.white.withValues(alpha: .92),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          i18n('playback_buffering'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: .82)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
