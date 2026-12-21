import 'dart:async';

import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';

/// Fetches one page of rooms for [area]. Only emptiness matters to the caller.
typedef AreaRoomProbe = Future<List<LiveRoom>> Function(LiveArea area);

/// Remembers whether each favourite area still has live rooms, for the
/// degraded rendering.
///
/// Two rules drive the whole design:
///
/// * Only a **positive empty answer** degrades a card. A timeout, a rate limit
///   or a parse failure says nothing about the area, so it leaves the state at
///   [AreaLiveness.unknown] and the card renders normally. Degrading on failure
///   would turn a flaky network into a page full of "no live rooms".
/// * A verdict is not sticky for the entire session. A successful answer ages
///   out after [freshFor], and a failed one is retried after [retryAfter], so a
///   long-lived page does not keep claiming an area is dead after the area came
///   back.
class AreaLivenessController extends GetxController {
  /// How long a settled verdict is reused before the card probes again.
  static const Duration freshFor = Duration(minutes: 5);

  /// How long a failed probe waits before it is attempted again.
  ///
  /// Shorter than [freshFor] because a failure carries no information: waiting
  /// the full window would leave a card permanently un-probed after one flaky
  /// request.
  static const Duration retryAfter = Duration(seconds: 45);

  /// How many probes may be in flight at once.
  ///
  /// The page fires one probe per visible card; without a cap a wide layout
  /// would hit a platform's rate limit instantly, and every one of those
  /// failures would look the same as "no live rooms".
  static const int maxConcurrentProbes = 3;

  final Map<String, AreaLiveness> _states = <String, AreaLiveness>{};
  final Map<String, DateTime> _settledAt = <String, DateTime>{};
  final Map<String, DateTime> _failedAt = <String, DateTime>{};
  final Set<String> _inFlight = <String>{};

  /// Test seam: replaces the platform call.
  ///
  /// Production leaves this null and the controller resolves the site itself.
  /// The unit tests need to distinguish "the platform answered empty" from "the
  /// request blew up", which is the one behaviour the degraded look depends on.
  @visibleForTesting
  AreaRoomProbe? roomProbeOverride;

  /// Bumped whenever a probe settles, so [Obx] blocks re-read the states.
  ///
  /// The map itself is not observable: a per-card observable would allocate one
  /// notifier per card per rebuild, and the page only needs "something changed".
  final revision = 0.obs;

  AreaLiveness stateOf(LiveArea area) {
    final key = area.identityKey;
    if (key == null) return AreaLiveness.unknown;
    return _states[key] ?? AreaLiveness.unknown;
  }

  bool needsProbe(LiveArea area) {
    final key = area.identityKey;
    if (key == null || _inFlight.contains(key)) return false;
    final settled = _settledAt[key];
    if (settled != null && _isFresh(settled, freshFor)) return false;
    final failed = _failedAt[key];
    if (failed != null && _isFresh(failed, retryAfter)) return false;
    return true;
  }

  /// Schedules a probe for every area in [areas] that needs one.
  ///
  /// Called once per build from the page rather than from each card: the page
  /// knows the whole list, and probing from a card would restart the probe
  /// inside that card's own build.
  void probeAll(Iterable<LiveArea> areas, {Duration? timeout}) {
    for (final area in areas) {
      if (!needsProbe(area)) continue;
      unawaited(probe(area, timeout: timeout));
    }
  }

  /// Asks the platform whether [area] still has rooms.
  ///
  /// One room is enough: this is a liveness check, not a listing, so the
  /// request asks for a single item and the response stays small on every
  /// adapter.
  Future<void> probe(LiveArea area, {Duration? timeout}) async {
    final key = area.identityKey;
    if (key == null || !needsProbe(area)) return;
    final platform = (area.platform ?? '').trim();
    if (platform.isEmpty || platform == Sites.allSite) return;
    if (_inFlight.length >= maxConcurrentProbes) return;
    if (isClosed) return;

    _inFlight.add(key);
    try {
      final probe = roomProbeOverride;
      final future = probe != null
          ? probe(area)
          : Sites.of(platform).liveSite.getCategoryRooms(area, page: 1, pageSize: 1);
      final rooms = await future.timeout(timeout ?? const Duration(seconds: 8));
      if (isClosed) return;
      _settle(key, rooms.isEmpty ? AreaLiveness.noLive : AreaLiveness.live);
    } on Object {
      // A failed probe proves nothing about the area, so the card keeps its
      // normal look. Only the retry clock moves.
      if (!isClosed) _fail(key);
    } finally {
      _inFlight.remove(key);
    }
  }

  void _settle(String key, AreaLiveness state) {
    _states[key] = state;
    _settledAt[key] = DateTime.now();
    _failedAt.remove(key);
    revision.value += 1;
  }

  void _fail(String key) {
    _failedAt[key] = DateTime.now();
    revision.value += 1;
  }

  static bool _isFresh(DateTime at, Duration window) =>
      DateTime.now().difference(at) < window;

  /// Drops every remembered result, so the next build probes again.
  ///
  /// Used on pull-to-refresh: a user who pulled wants current data, not a five
  /// minute old verdict.
  void invalidate() {
    if (_states.isEmpty && _settledAt.isEmpty && _failedAt.isEmpty) return;
    _states.clear();
    _settledAt.clear();
    _failedAt.clear();
    revision.value += 1;
  }

  /// Test seam: how many probes are pending right now.
  int get inFlightCount => _inFlight.length;

  @override
  void onClose() {
    _states.clear();
    _settledAt.clear();
    _failedAt.clear();
    _inFlight.clear();
    super.onClose();
  }
}