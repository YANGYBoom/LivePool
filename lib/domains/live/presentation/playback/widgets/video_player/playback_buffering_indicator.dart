import 'dart:async';

import 'package:flutter/material.dart';
import 'package:livepool/domains/live/domain/global_player_service.dart';

/// 直播缓冲时的中心指示器。
///
/// 此前播放器进入 `buffering` 时界面毫无反应：画面只是定格，控制栏也不会
/// 自己出现，用户看到的是"播一下，卡几秒，又接着播"，像是播放器自己暂停。
/// 这里把那段定格明确解释成"正在缓冲"。
///
/// 边沿网络下直播常常 1~2 秒的短缓冲就会自愈，所以亮起要延迟
/// [showDelay]，避免每次自愈都闪一下；收起则立即执行。
class PlaybackBufferingIndicator extends StatefulWidget {
  const PlaybackBufferingIndicator({
    super.key,
    this.showDelay = const Duration(milliseconds: 320),
    this.size = 34,
  });

  final Duration showDelay;
  final double size;

  @override
  State<PlaybackBufferingIndicator> createState() => _PlaybackBufferingIndicatorState();
}

class _PlaybackBufferingIndicatorState extends State<PlaybackBufferingIndicator> {
  StreamSubscription<bool>? _subscription;
  Timer? _showTimer;
  bool _buffering = false;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    final player = GlobalPlayerService.instance.player;
    _buffering = player.isBuffering;
    if (_buffering) _scheduleShow();
    _subscription = player.onBuffering.listen(_onBufferingChanged);
  }

  @override
  void dispose() {
    _showTimer?.cancel();
    _subscription?.cancel();
    super.dispose();
  }

  void _onBufferingChanged(bool buffering) {
    if (!mounted || buffering == _buffering) return;
    _buffering = buffering;
    if (buffering) {
      _scheduleShow();
      return;
    }
    _showTimer?.cancel();
    _showTimer = null;
    _setVisible(false);
  }

  void _scheduleShow() {
    if (_visible) return;
    if (widget.showDelay <= Duration.zero) {
      _setVisible(true);
      return;
    }
    _showTimer?.cancel();
    _showTimer = Timer(widget.showDelay, () {
      _showTimer = null;
      if (_buffering) _setVisible(true);
    });
  }

  void _setVisible(bool visible) {
    if (_visible == visible || !mounted) return;
    setState(() => _visible = visible);
  }

  @override
  Widget build(BuildContext context) {
    // 隐藏时不入树：转圈动画会每帧请求重绘，而视频纹理本身已经在满帧解码，
    // 不能为了一个看不见的指示器再养一条动画时间线。
    if (!_visible) return const SizedBox.shrink();
    final indicator = RepaintBoundary(
      child: Container(
        width: widget.size + 26,
        height: widget.size + 26,
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: .34), shape: BoxShape.circle),
        alignment: Alignment.center,
        child: SizedBox.square(
          dimension: widget.size,
          child: CircularProgressIndicator(strokeWidth: 2.6, color: Colors.white.withValues(alpha: .92)),
        ),
      ),
    );
    return IgnorePointer(
      child: Center(
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0, end: 1),
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          builder: (context, opacity, child) => Opacity(opacity: opacity, child: child),
          child: indicator,
        ),
      ),
    );
  }
}
