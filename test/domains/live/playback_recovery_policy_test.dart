import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/models/live_play_quality.dart';
import 'package:livepool/domains/live/domain/playback_recovery_policy.dart';
import 'package:media_core/media_core.dart';

PlaybackRecoveryRequestContext _context({
  bool hasResolver = true,
  List<String> urls = const ['https://cdn.example/live.flv', 'https://backup.example/live.flv'],
  String currentUrl = 'https://cdn.example/live.flv',
  int currentLine = 0,
  List<LivePlayQuality> quals = const [],
  int currentQuality = 0,
}) => PlaybackRecoveryRequestContext(
  revision: 1,
  urls: urls,
  currentUrl: currentUrl,
  currentLineIndex: currentLine,
  qualities: quals,
  currentQuality: currentQuality,
  hasSourceResolver: hasResolver,
);

List<LivePlayQuality> _qualities() => [
  LivePlayQuality(quality: '原画', id: 'origin', sort: 3),
  LivePlayQuality(quality: '高清', id: 'hd', sort: 2),
  LivePlayQuality(quality: '标清', id: 'sd', sort: 1),
];

void main() {
  const policy = PlaybackRecoveryPolicy();

  group('classify', () {
    test('network/timeout are retryable', () {
      final network = policy.classify(const PlayerFailure.network(), hasSourceResolver: false);
      expect(network.kind, PlaybackFailureKind.network);
      expect(network.retryable, isTrue);
      final timeout = policy.classify(const PlayerFailure.timeout(), hasSourceResolver: false);
      expect(timeout.kind, PlaybackFailureKind.timeout);
      expect(timeout.retryable, isTrue);
    });

    test('http 5xx is retryable while 403 requires a fresh source', () {
      final server = policy.classify(
        const PlayerFailure(code: PlayerErrorCode.httpError, message: 'HTTP 503 Service Unavailable'),
        hasSourceResolver: false,
      );
      expect(server.kind, PlaybackFailureKind.network);
      expect(server.retryable, isTrue);
      final forbidden = policy.classify(
        const PlayerFailure(code: PlayerErrorCode.httpError, message: 'HTTP 403 Forbidden'),
        hasSourceResolver: true,
      );
      expect(forbidden.kind, PlaybackFailureKind.sourceExpired);
      expect(forbidden.httpStatus, 403);
      expect(forbidden.retryable, isTrue);
      final forbiddenWithoutResolver = policy.classify(
        const PlayerFailure(code: PlayerErrorCode.httpError, message: 'HTTP 403 Forbidden'),
        hasSourceResolver: false,
      );
      expect(forbiddenWithoutResolver.retryable, isFalse);
    });

    test('cancelled, live ended and format errors are not retried', () {
      expect(policy.classify(const PlayerFailure.cancelled(), hasSourceResolver: true).retryable, isFalse);
      expect(
        policy
            .classify(const PlayerFailure(code: PlayerErrorCode.streamEndedUnexpectedly), hasSourceResolver: true)
            .kind,
        PlaybackFailureKind.liveEnded,
      );
      final decoder = policy.classify(
        const PlayerFailure(code: PlayerErrorCode.decoderError, category: PlayerErrorCategory.decoder),
        hasSourceResolver: true,
      );
      expect(decoder.kind, PlaybackFailureKind.formatUnsupported);
      expect(decoder.retryable, isFalse);
    });

    test('source/auth errors only retry when a resolver can refresh them', () {
      final source = const PlayerFailure(code: PlayerErrorCode.sourceInvalid);
      expect(policy.classify(source, hasSourceResolver: true).retryable, isTrue);
      expect(policy.classify(source, hasSourceResolver: false).retryable, isFalse);
      final auth = const PlayerFailure(code: PlayerErrorCode.authenticationFailed);
      expect(policy.classify(auth, hasSourceResolver: true).retryable, isTrue);
      expect(policy.classify(auth, hasSourceResolver: false).retryable, isFalse);
    });
  });

  group('candidateTargets', () {
    test('resolver path prefers refreshed backup line then one lower quality', () {
      final qualities = _qualities();
      final first = policy.candidateTargets(
        _context(quals: qualities),
        failedUrls: const {},
        failedQualityKeys: const {},
        attemptedTargetKeys: const {},
      );
      expect(first.first.kind, PlaybackRecoveryTargetKind.refreshedLine);
      expect(first.first.requiresRefresh, isTrue);
      expect(first.first.lineIndex, 0);
      expect(first[1].kind, PlaybackRecoveryTargetKind.lowerQuality);
      expect(first[1].qualityIndex, 1);

      final second = policy.candidateTargets(
        _context(quals: qualities),
        failedUrls: const {},
        failedQualityKeys: const {'origin'},
        attemptedTargetKeys: const {'refresh:origin'},
      );
      expect(second.first.kind, PlaybackRecoveryTargetKind.lowerQuality);
      expect(second.first.qualityKey, 'hd');
    });

    test('no resolver falls back to the next unfailed backup URL', () {
      final targets = policy.candidateTargets(
        _context(hasResolver: false, quals: _qualities()),
        failedUrls: const {},
        failedQualityKeys: const {},
        attemptedTargetKeys: const {},
      );
      expect(targets, hasLength(1));
      expect(targets.first.kind, PlaybackRecoveryTargetKind.backupLine);
      expect(targets.first.lineUrl, 'https://backup.example/live.flv');
      final afterBackup = policy.candidateTargets(
        _context(hasResolver: false, quals: _qualities()),
        failedUrls: const {'https://backup.example/live.flv'},
        failedQualityKeys: const {},
        attemptedTargetKeys: const {},
      );
      expect(afterBackup, isEmpty);
    });

    test('lower quality skips failed qualities and single quality yields none', () {
      expect(policy.nextLowerQualityIndex(_qualities(), 0, failedQualityKeys: const {'hd'}), 2);
      expect(policy.nextLowerQualityIndex([LivePlayQuality(quality: '原画')], 0, failedQualityKeys: const {}), isNull);
    });
  });

  test('backoff uses [750ms, 2s] and clamps beyond list', () {
    expect(policy.delayForRound(1), const Duration(milliseconds: 750));
    expect(policy.delayForRound(2), const Duration(seconds: 2));
    expect(policy.delayForRound(5), const Duration(seconds: 2));
    expect(policy.maxRetryRounds, 2);
    expect(policy.healthyReset, const Duration(seconds: 30));
  });
}
