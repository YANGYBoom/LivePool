import 'package:media_core/media_core.dart';
import 'package:livepool/core/config/playback_network_config.dart';
import 'package:livepool/core/models/live_play_quality.dart';

/// 弱网失败的粗分类；只决定回退策略与终态文案，不携带平台文案。
enum PlaybackFailureKind { network, timeout, sourceExpired, liveEnded, auth, formatUnsupported, cancelled, unknown }

enum PlaybackRecoveryPhase { idle, waiting, retrying, exhausted }

enum PlaybackRecoveryTargetKind { refreshedLine, backupLine, lowerQuality }

class PlaybackFailureInfo {
  const PlaybackFailureInfo({
    required this.kind,
    required this.retryable,
    required this.code,
    this.message,
    this.cause,
    this.stackTrace,
    this.httpStatus,
  });

  final PlaybackFailureKind kind;
  final bool retryable;
  final PlayerErrorCode code;
  final String? message;
  final Object? cause;
  final StackTrace? stackTrace;
  final int? httpStatus;

  @override
  String toString() => 'PlaybackFailureInfo($kind, retryable=$retryable, code=${code.value}, http=$httpStatus)';
}

/// 一次恢复尝试选定的主目标。每轮只发一个刷新/打开请求，内部 sweep 仍由内核负责。
class PlaybackRecoveryTarget {
  const PlaybackRecoveryTarget({
    required this.kind,
    required this.lineIndex,
    required this.qualityIndex,
    required this.qualityKey,
    required this.advanceLine,
    required this.requiresRefresh,
    this.lineUrl,
  });

  final PlaybackRecoveryTargetKind kind;
  final int lineIndex;
  final String? lineUrl;
  final int qualityIndex;
  final String qualityKey;
  final bool advanceLine;
  final bool requiresRefresh;

  String get key => switch (kind) {
    PlaybackRecoveryTargetKind.refreshedLine => 'refresh:$qualityKey',
    PlaybackRecoveryTargetKind.backupLine => 'backup:${lineUrl ?? lineIndex}',
    PlaybackRecoveryTargetKind.lowerQuality => 'quality:$qualityKey',
  };
}

/// 策略计算候选需要的值快照，避免策略层反向依赖 `LivePlayerFacade`。
class PlaybackRecoveryRequestContext {
  const PlaybackRecoveryRequestContext({
    required this.revision,
    required this.urls,
    required this.currentUrl,
    required this.currentLineIndex,
    required this.qualities,
    required this.currentQuality,
    required this.hasSourceResolver,
  });

  final int revision;
  final List<String> urls;
  final String currentUrl;
  final int currentLineIndex;
  final List<LivePlayQuality> qualities;
  final int currentQuality;
  final bool hasSourceResolver;
}

class PlaybackRecoveryState {
  const PlaybackRecoveryState({
    required this.phase,
    required this.attempt,
    required this.maxAttempts,
    this.target,
    this.delay = Duration.zero,
    this.failure,
  });

  const PlaybackRecoveryState.idle({this.attempt = 0, this.maxAttempts = 0})
    : phase = PlaybackRecoveryPhase.idle,
      target = null,
      delay = Duration.zero,
      failure = null;

  final PlaybackRecoveryPhase phase;
  final int attempt;
  final int maxAttempts;
  final PlaybackRecoveryTarget? target;
  final Duration delay;
  final PlaybackFailureInfo? failure;

  bool get isRecovering => phase == PlaybackRecoveryPhase.waiting || phase == PlaybackRecoveryPhase.retrying;
  bool get isExhausted => phase == PlaybackRecoveryPhase.exhausted;

  @override
  String toString() =>
      'PlaybackRecoveryState($phase, $attempt/$maxAttempts, target=${target?.kind.name}, failure=${failure?.kind.name})';
}

class PlaybackRecoveryPolicy {
  const PlaybackRecoveryPolicy({
    this.maxRetryRounds = PlaybackNetworkConfig.maxRetryRounds,
    this.retryDelays = PlaybackNetworkConfig.retryDelays,
    this.healthyReset = PlaybackNetworkConfig.healthyReset,
    this.maxFailedUrls = PlaybackNetworkConfig.maxFailedUrls,
  });

  final int maxRetryRounds;
  final List<Duration> retryDelays;
  final Duration healthyReset;
  final int maxFailedUrls;

  Duration delayForRound(int round) {
    if (retryDelays.isEmpty) return Duration.zero;
    final index = (round - 1).clamp(0, retryDelays.length - 1);
    return retryDelays[index];
  }

  PlaybackFailureInfo classify(PlayerFailure failure, {required bool hasSourceResolver}) {
    final category = failure.effectiveCategory;
    final httpStatus = extractHttpStatus(failure);

    if (failure.isCancelled ||
        failure.isInvalidState ||
        category == PlayerErrorCategory.cancellation ||
        category == PlayerErrorCategory.state) {
      return _info(failure, PlaybackFailureKind.cancelled, retryable: false, httpStatus: httpStatus);
    }
    if (failure.code == PlayerErrorCode.streamEndedUnexpectedly) {
      return _info(failure, PlaybackFailureKind.liveEnded, retryable: false, httpStatus: httpStatus);
    }
    if (category == PlayerErrorCategory.timeout) {
      return _info(failure, PlaybackFailureKind.timeout, retryable: true, httpStatus: httpStatus);
    }
    if (category == PlayerErrorCategory.network || category == PlayerErrorCategory.bandwidth) {
      return _info(failure, PlaybackFailureKind.network, retryable: true, httpStatus: httpStatus);
    }
    if (category == PlayerErrorCategory.http) {
      if (PlaybackNetworkConfig.isSourceExpiredHttpStatus(httpStatus)) {
        return _info(failure, PlaybackFailureKind.sourceExpired, retryable: hasSourceResolver, httpStatus: httpStatus);
      }
      if (PlaybackNetworkConfig.isRetryableHttpStatus(httpStatus)) {
        return _info(failure, PlaybackFailureKind.network, retryable: true, httpStatus: httpStatus);
      }
      return _info(failure, PlaybackFailureKind.unknown, retryable: false, httpStatus: httpStatus);
    }
    if (category == PlayerErrorCategory.authentication || category == PlayerErrorCategory.security) {
      return _info(failure, PlaybackFailureKind.auth, retryable: hasSourceResolver, httpStatus: httpStatus);
    }
    if (category == PlayerErrorCategory.source) {
      return _info(failure, PlaybackFailureKind.sourceExpired, retryable: hasSourceResolver, httpStatus: httpStatus);
    }
    if (category == PlayerErrorCategory.decoder ||
        category == PlayerErrorCategory.demuxer ||
        category == PlayerErrorCategory.media) {
      return _info(failure, PlaybackFailureKind.formatUnsupported, retryable: false, httpStatus: httpStatus);
    }
    return _info(failure, PlaybackFailureKind.unknown, retryable: false, httpStatus: httpStatus);
  }

  PlaybackFailureInfo _info(
    PlayerFailure failure,
    PlaybackFailureKind kind, {
    required bool retryable,
    required int? httpStatus,
  }) => PlaybackFailureInfo(
    kind: kind,
    retryable: retryable,
    code: failure.code,
    message: failure.message,
    cause: failure.cause,
    stackTrace: failure.stackTrace,
    httpStatus: httpStatus,
  );

  static int? extractHttpStatus(PlayerFailure failure) {
    final text = '${failure.message ?? ''} ${failure.cause ?? ''}';
    final match = RegExp(r'\b([45]\d\d)\b').firstMatch(text);
    if (match == null) return null;
    return int.tryParse(match.group(1)!);
  }

  String qualityKeyOf(List<LivePlayQuality> qualities, int index) {
    if (qualities.isEmpty) return 'default';
    final clamped = index.clamp(0, qualities.length - 1);
    return qualities[clamped].selectionId.toString();
  }

  /// 候选按优先级排列，由协调器过滤已尝试过的目标后取第一个。
  List<PlaybackRecoveryTarget> candidateTargets(
    PlaybackRecoveryRequestContext context, {
    required Set<String> failedUrls,
    required Set<String> failedQualityKeys,
    required Set<String> attemptedTargetKeys,
  }) {
    final targets = <PlaybackRecoveryTarget>[];
    final qualityIndex = context.qualities.isEmpty ? 0 : context.currentQuality.clamp(0, context.qualities.length - 1);
    final qualityKey = qualityKeyOf(context.qualities, qualityIndex);

    if (context.hasSourceResolver) {
      final refreshTarget = PlaybackRecoveryTarget(
        kind: PlaybackRecoveryTargetKind.refreshedLine,
        lineIndex: context.currentLineIndex,
        qualityIndex: qualityIndex,
        qualityKey: qualityKey,
        advanceLine: true,
        requiresRefresh: true,
      );
      if (!attemptedTargetKeys.contains(refreshTarget.key) && !failedQualityKeys.contains(qualityKey)) {
        targets.add(refreshTarget);
      }

      final lowerIndex = nextLowerQualityIndex(context.qualities, qualityIndex, failedQualityKeys: failedQualityKeys);
      if (lowerIndex != null) {
        final lowerKey = qualityKeyOf(context.qualities, lowerIndex);
        final lowerTarget = PlaybackRecoveryTarget(
          kind: PlaybackRecoveryTargetKind.lowerQuality,
          lineIndex: context.currentLineIndex,
          qualityIndex: lowerIndex,
          qualityKey: lowerKey,
          advanceLine: true,
          requiresRefresh: true,
        );
        if (!attemptedTargetKeys.contains(lowerTarget.key) && !failedQualityKeys.contains(lowerKey)) {
          targets.add(lowerTarget);
        }
      }
    }

    // 没有 resolver，或显式清晰度不可用：退回复用当前候选中的下一条备用线。
    final start = context.urls.isEmpty ? 0 : context.currentLineIndex.clamp(0, context.urls.length - 1);
    if (context.urls.length > 1) {
      for (var offset = 1; offset < context.urls.length; offset++) {
        final index = (start + offset) % context.urls.length;
        final url = context.urls[index];
        if (url == context.currentUrl || failedUrls.contains(url)) continue;
        final backupTarget = PlaybackRecoveryTarget(
          kind: PlaybackRecoveryTargetKind.backupLine,
          lineIndex: index,
          lineUrl: url,
          qualityIndex: qualityIndex,
          qualityKey: qualityKey,
          advanceLine: false,
          requiresRefresh: false,
        );
        if (!attemptedTargetKeys.contains(backupTarget.key)) {
          targets.add(backupTarget);
        }
      }
    }
    return targets;
  }

  /// 按已确认清晰度列表向更低一档寻找（列表按平台顺序/`sort` 降序）。
  int? nextLowerQualityIndex(
    List<LivePlayQuality> qualities,
    int currentQuality, {
    required Set<String> failedQualityKeys,
  }) {
    if (qualities.length <= 1) return null;
    final currentIndex = currentQuality.clamp(0, qualities.length - 1);
    final currentSort = qualities[currentIndex].sort;
    for (var index = currentIndex + 1; index < qualities.length; index++) {
      final key = qualityKeyOf(qualities, index);
      if (failedQualityKeys.contains(key)) continue;
      final candidate = qualities[index];
      if (candidate.sort <= currentSort || currentSort == 0) return index;
    }
    return null;
  }
}
