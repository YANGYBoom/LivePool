/// Single source for playback network, retry and polling timeouts.
///
/// Covers the live playback facade recovery policy, loopback relays, manifest
/// probing, connectivity probing and danmaku network sessions. UI animation
/// timings intentionally stay with their widgets.
abstract final class PlaybackNetworkConfig {
  // ---- Weak-network recovery (#5) ----
  static const int maxRetryRounds = 2;
  static const List<Duration> retryDelays = <Duration>[Duration(milliseconds: 750), Duration(seconds: 2)];
  static const Duration healthyReset = Duration(seconds: 30);
  static const int maxFailedUrls = 16;

  static const Set<int> sourceExpiredHttpStatuses = <int>{401, 403, 404, 410};
  static const Set<int> retryableHttpStatuses = <int>{408, 429};

  static bool isSourceExpiredHttpStatus(int? status) => status != null && sourceExpiredHttpStatuses.contains(status);

  static bool isRetryableHttpStatus(int? status) =>
      status == null || retryableHttpStatuses.contains(status) || (status >= 500 && status <= 599);

  // ---- Stream relay / probing / connectivity ----
  static const Duration manifestProbeTimeout = Duration(seconds: 3);
  static const Duration connectivityCheckTimeout = Duration(seconds: 2);
  static const Duration relayConnectTimeout = Duration(seconds: 15);
  static const Duration relayRequestTimeout = Duration(seconds: 20);
  static const Duration relayChunkTimeout = Duration(seconds: 15);
  static const Duration relayKeyframeSearchTimeout = Duration(seconds: 15);
  static const Duration relayHandoverTimeout = Duration(seconds: 10);
  static const Duration relayAlignmentWindow = Duration(seconds: 60);

  // ---- Player/audio and danmaku network sessions ----
  static const Duration audioModeSwitchTimeout = Duration(seconds: 5);
  static const Duration danmakuStartTimeout = Duration(seconds: 20);
  static const Duration danmakuStopTimeout = Duration(seconds: 5);
  static const Duration danmakuStatusDedupWindow = Duration(seconds: 3);
}
