import 'package:flutter/material.dart';
import 'package:livepool/core/utils/i18n.dart';
import 'package:livepool/domains/live/domain/playback_recovery_policy.dart';

String playbackRecoveryProgressMessage(PlaybackRecoveryState state) {
  final isLowQuality = state.target?.kind == PlaybackRecoveryTargetKind.lowerQuality;
  final key = isLowQuality ? 'playback_recovering_low_quality' : 'playback_recovering_line';
  final fallback = isLowQuality
      ? '当前线路不可用，正在切换低码率重试（${state.attempt}/${state.maxAttempts} 次）…'
      : '网络不稳定，正在切换备用线路（${state.attempt}/${state.maxAttempts} 次）…';
  return i18nOr(key, fallback, args: {'attempt': '${state.attempt}', 'max': '${state.maxAttempts}'});
}

String playbackFailureReasonMessage(PlaybackFailureInfo failure, {required int attempts}) {
  final args = {'attempts': '$attempts'};
  return switch (failure.kind) {
    PlaybackFailureKind.network || PlaybackFailureKind.timeout =>
      attempts <= 0
          ? i18n('error_network')
          : i18nOr('playback_failure_after_retries', '网络连接失败，已重试 $attempts 次', args: args),
    PlaybackFailureKind.sourceExpired =>
      attempts <= 0
          ? i18nOr('error_source', '播放源异常')
          : i18nOr('playback_failure_source_after_retries', '播放源已失效，已尝试备用线路和低清晰度', args: args),
    PlaybackFailureKind.auth => i18nOr('playback_failure_auth', '平台拒绝访问，请重新登录或更新 Cookie'),
    PlaybackFailureKind.liveEnded => i18nOr('playback_failure_live_ended', '直播已结束'),
    PlaybackFailureKind.formatUnsupported => i18nOr('error_codec', '当前播放器解码失败'),
    PlaybackFailureKind.cancelled || PlaybackFailureKind.unknown => i18nOr('error_unknown', '未知播放错误'),
  };
}

/// Terminal failure stays actionable without replacing the native video subtree.
class PlaybackFailureOverlay extends StatefulWidget {
  const PlaybackFailureOverlay({
    super.key,
    required this.hasError,
    required this.onRetry,
    required this.child,
    this.failureReason,
    this.recoveringMessage,
  });

  final bool hasError;
  final Future<void> Function() onRetry;
  final Widget child;
  final String? failureReason;
  final String? recoveringMessage;

  @override
  State<PlaybackFailureOverlay> createState() => _PlaybackFailureOverlayState();
}

class _PlaybackFailureOverlayState extends State<PlaybackFailureOverlay> {
  bool _retrying = false;
  bool _retryFailed = false;

  @override
  void didUpdateWidget(PlaybackFailureOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hasError && !widget.hasError) _retryFailed = false;
  }

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() {
      _retrying = true;
      _retryFailed = false;
    });
    try {
      await widget.onRetry();
    } catch (_) {
      // The room refresh normally owns its error UI; retain an action if it throws.
      if (mounted) setState(() => _retryFailed = true);
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final showFailure = widget.hasError || _retryFailed || _retrying;
    final recovering = widget.recoveringMessage?.trim() ?? '';
    final reason = widget.failureReason?.trim() ?? '';
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (!showFailure && recovering.isNotEmpty)
          Align(
            alignment: Alignment.bottomCenter,
            child: IgnorePointer(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 24, left: 16, right: 16),
                child: Semantics(
                  liveRegion: true,
                  child: Material(
                    color: const Color(0xCC202124),
                    borderRadius: BorderRadius.circular(18),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      child: Text(
                        recovering,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white, fontSize: 12),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (showFailure) ...[
          const IgnorePointer(child: ColoredBox(color: Color(0x55000000))),
          LayoutBuilder(
            builder: (context, constraints) => Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: 360, maxHeight: constraints.maxHeight * 0.65),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Material(
                    color: const Color(0xEE202124),
                    borderRadius: BorderRadius.circular(20),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              i18nOr('playback_failure_title', 'Playback interrupted'),
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white, fontSize: 16),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            reason.isNotEmpty
                                ? reason
                                : i18nOr('playback_failure_hint', 'Reload the room to get a fresh stream.'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white70, fontSize: 13),
                          ),
                          const SizedBox(height: 8),
                          FilledButton.icon(
                            onPressed: _retrying ? null : _retry,
                            icon: const Icon(Icons.refresh),
                            label: Text(i18nOr('retry', 'Retry')),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
