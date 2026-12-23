import 'dart:async';

import 'package:livepool/domains/live/domain/playback_recovery_policy.dart';
import 'package:media_core/media_core.dart';

typedef PlaybackRecoveryTargetExecutor = Future<bool> Function(
  PlaybackRecoveryTarget target,
  PlaybackRecoveryRequestContext context,
  int generation,
);

/// Owns the retry timer, generation fence and failed-candidate sets for one
/// playback session. It never touches the player directly: the facade supplies
/// [executeTarget] and translates terminal outcomes to UI/error streams.
class PlaybackRecoveryCoordinator {
  PlaybackRecoveryCoordinator({
    this.policy = const PlaybackRecoveryPolicy(),
    required this.executeTarget,
    required this.onStateChanged,
    required this.onTerminal,
  });

  final PlaybackRecoveryPolicy policy;
  final PlaybackRecoveryTargetExecutor executeTarget;
  final void Function(PlaybackRecoveryState state) onStateChanged;
  final void Function(PlaybackFailureInfo failure, PlaybackRecoveryState state) onTerminal;

  PlaybackRecoveryState _state = const PlaybackRecoveryState.idle();
  PlaybackRecoveryState get state => _state;

  /// Facade-side fence for async target preparation: a cancelled generation's
  /// resolver result must not publish a commit or open a new source.
  bool isGenerationCurrent(int generation) => !_disposed && generation == _generation;

  Timer? _retryTimer;
  Timer? _healthyTimer;
  int _generation = 0;
  int _attempt = 0;
  bool _disposed = false;

  final Set<String> _failedUrls = <String>{};
  final Set<String> _failedQualityKeys = <String>{};
  final Set<String> _attemptedTargetKeys = <String>{};

  PlaybackFailureInfo? _lastFailure;
  PlaybackRecoveryTarget? _activeTarget;

  /// Handles a terminal kernel failure. Returns nothing: either a retry is
  /// scheduled (state changes to waiting) or [onTerminal] is invoked once.
  void handleFailure(PlaybackFailureInfo failure, {required PlaybackRecoveryRequestContext context}) {
    if (_disposed) return;
    _healthyTimer?.cancel();
    _healthyTimer = null;

    final active = _activeTarget;
    if (active != null) {
      _markTargetFailed(active);
      _activeTarget = null;
    }
    _advanceAfterFailure(failure, context);
  }

  /// Called when the facade observes actual playing state. Starts the healthy
  /// reset timer; until it fires, a new failure keeps consuming the budget.
  void markPlaying() {
    if (_disposed) return;
    final wasRecovering = _state.phase == PlaybackRecoveryPhase.retrying || _activeTarget != null;
    _activeTarget = null;
    if (!wasRecovering) return;

    _healthyTimer?.cancel();
    _state = PlaybackRecoveryState.idle(attempt: _attempt, maxAttempts: policy.maxRetryRounds);
    onStateChanged(_state);

    if (_attempt <= 0) return;
    _healthyTimer = Timer(policy.healthyReset, () {
      if (_disposed) return;
      _attempt = 0;
      _failedUrls.clear();
      _failedQualityKeys.clear();
      _attemptedTargetKeys.clear();
      _lastFailure = null;
      if (_state.phase == PlaybackRecoveryPhase.idle) {
        _state = const PlaybackRecoveryState.idle();
        onStateChanged(_state);
      }
    });
  }

  /// User intent boundary: pause, exit, switch line/room/engine, manual retry,
  /// new play or dispose. Cancels timers and invalidates in-flight work.
  void cancelForUserAction({bool resetBudget = true}) {
    _generation++;
    _retryTimer?.cancel();
    _retryTimer = null;
    _healthyTimer?.cancel();
    _healthyTimer = null;
    _activeTarget = null;
    if (resetBudget) {
      _attempt = 0;
      _failedUrls.clear();
      _failedQualityKeys.clear();
      _attemptedTargetKeys.clear();
      _lastFailure = null;
    }
    if (_state.phase != PlaybackRecoveryPhase.idle || _state.attempt > 0) {
      _state = const PlaybackRecoveryState.idle();
      onStateChanged(_state);
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    _retryTimer?.cancel();
    _retryTimer = null;
    _healthyTimer?.cancel();
    _healthyTimer = null;
    _activeTarget = null;
  }

  void _advanceAfterFailure(PlaybackFailureInfo failure, PlaybackRecoveryRequestContext context) {
    _lastFailure = failure;
    _recordFailedUrl(context.currentUrl);

    if (!failure.retryable || _attempt >= policy.maxRetryRounds) {
      _finishTerminal(failure);
      return;
    }

    final target = _nextTarget(context);
    if (target == null) {
      _finishTerminal(failure);
      return;
    }

    _attempt++;
    _attemptedTargetKeys.add(target.key);

    final delay = policy.delayForRound(_attempt);
    _state = PlaybackRecoveryState(
      phase: PlaybackRecoveryPhase.waiting,
      attempt: _attempt,
      maxAttempts: policy.maxRetryRounds,
      target: target,
      delay: delay,
      failure: failure,
    );
    onStateChanged(_state);

    _retryTimer?.cancel();
    final generation = _generation;
    _retryTimer = Timer(delay, () => _startAttempt(generation, target, context));
  }

  PlaybackRecoveryTarget? _nextTarget(PlaybackRecoveryRequestContext context) {
    final targets = policy.candidateTargets(
      context,
      failedUrls: _failedUrls,
      failedQualityKeys: _failedQualityKeys,
      attemptedTargetKeys: _attemptedTargetKeys,
    );
    return targets.isEmpty ? null : targets.first;
  }

  void _startAttempt(int generation, PlaybackRecoveryTarget target, PlaybackRecoveryRequestContext context) {
    if (_disposed || generation != _generation) return;
    _retryTimer = null;
    _activeTarget = target;
    _state = PlaybackRecoveryState(
      phase: PlaybackRecoveryPhase.retrying,
      attempt: _attempt,
      maxAttempts: policy.maxRetryRounds,
      target: target,
      failure: _lastFailure,
    );
    onStateChanged(_state);
    unawaited(_runAttempt(generation, target, context));
  }

  Future<void> _runAttempt(
    int generation,
    PlaybackRecoveryTarget target,
    PlaybackRecoveryRequestContext context,
  ) async {
    var started = false;
    try {
      started = await executeTarget(target, context, generation);
    } catch (_) {
      started = false;
    }
    if (_disposed || generation != _generation) return;
    if (started) return;

    _markTargetFailed(target);
    _activeTarget = null;
    final failure = _lastFailure;
    if (failure == null) {
      _finishTerminal(
        PlaybackFailureInfo(kind: PlaybackFailureKind.unknown, retryable: false, code: PlayerErrorCode.unknown),
      );
      return;
    }
    _advanceAfterFailure(failure, context);
  }

  void _markTargetFailed(PlaybackRecoveryTarget target) {
    _attemptedTargetKeys.add(target.key);
    if (target.kind == PlaybackRecoveryTargetKind.backupLine) {
      final url = target.lineUrl;
      if (url != null && url.isNotEmpty) _failedUrls.add(url);
    } else {
      _failedQualityKeys.add(target.qualityKey);
    }
  }

  void _recordFailedUrl(String url) {
    if (url.trim().isEmpty) return;
    _failedUrls.add(url);
    while (_failedUrls.length > policy.maxFailedUrls) {
      _failedUrls.remove(_failedUrls.first);
    }
  }

  void _finishTerminal(PlaybackFailureInfo failure) {
    _retryTimer?.cancel();
    _retryTimer = null;
    _healthyTimer?.cancel();
    _healthyTimer = null;
    _activeTarget = null;
    _state = PlaybackRecoveryState(
      phase: PlaybackRecoveryPhase.exhausted,
      attempt: _attempt,
      maxAttempts: policy.maxRetryRounds,
      failure: failure,
    );
    onStateChanged(_state);
    onTerminal(failure, _state);
  }
}
