import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/config/playback_network_config.dart';
import 'package:livepool/domains/live/domain/playback_recovery_policy.dart';
import 'package:media_core/media_core.dart';

void main() {
  test('默认恢复策略参数来自统一配置', () {
    const policy = PlaybackRecoveryPolicy();
    expect(policy.maxRetryRounds, PlaybackNetworkConfig.maxRetryRounds);
    expect(policy.retryDelays, PlaybackNetworkConfig.retryDelays);
    expect(policy.healthyReset, PlaybackNetworkConfig.healthyReset);
    expect(policy.maxFailedUrls, PlaybackNetworkConfig.maxFailedUrls);
    expect(PlaybackNetworkConfig.maxRetryRounds, 2);
    expect(PlaybackNetworkConfig.retryDelays, const [Duration(milliseconds: 750), Duration(seconds: 2)]);
    expect(PlaybackNetworkConfig.healthyReset, const Duration(seconds: 30));
  });

  test('HTTP 状态归类统一由配置判定', () {
    for (final status in <int>[401, 403, 404, 410]) {
      expect(PlaybackNetworkConfig.isSourceExpiredHttpStatus(status), isTrue, reason: 'status $status');
      expect(PlaybackNetworkConfig.isRetryableHttpStatus(status), isFalse, reason: 'status $status');
    }
    for (final status in <int?>[null, 408, 429, 500, 503, 599]) {
      expect(PlaybackNetworkConfig.isRetryableHttpStatus(status), isTrue, reason: 'status $status');
    }
    expect(PlaybackNetworkConfig.isRetryableHttpStatus(418), isFalse);

    const policy = PlaybackRecoveryPolicy();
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
    final teapot = policy.classify(
      const PlayerFailure(code: PlayerErrorCode.httpError, message: 'HTTP 418 I am a teapot'),
      hasSourceResolver: true,
    );
    expect(teapot.kind, PlaybackFailureKind.unknown);
    expect(teapot.retryable, isFalse);
  });

  test('播放网络超时与轮询常量集中定义', () {
    expect(PlaybackNetworkConfig.manifestProbeTimeout, const Duration(seconds: 3));
    expect(PlaybackNetworkConfig.connectivityCheckTimeout, const Duration(seconds: 2));
    expect(PlaybackNetworkConfig.relayConnectTimeout, const Duration(seconds: 15));
    expect(PlaybackNetworkConfig.relayRequestTimeout, const Duration(seconds: 20));
    expect(PlaybackNetworkConfig.relayChunkTimeout, const Duration(seconds: 15));
    expect(PlaybackNetworkConfig.relayKeyframeSearchTimeout, const Duration(seconds: 15));
    expect(PlaybackNetworkConfig.relayHandoverTimeout, const Duration(seconds: 10));
    expect(PlaybackNetworkConfig.relayAlignmentWindow, const Duration(seconds: 60));
    expect(PlaybackNetworkConfig.audioModeSwitchTimeout, const Duration(seconds: 5));
    expect(PlaybackNetworkConfig.danmakuStartTimeout, const Duration(seconds: 20));
    expect(PlaybackNetworkConfig.danmakuStopTimeout, const Duration(seconds: 5));
    expect(PlaybackNetworkConfig.danmakuStatusDedupWindow, const Duration(seconds: 3));
  });
}
