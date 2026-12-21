import 'package:livepool/core/models/live_area.dart';

/// Rewrites the stored favourite-area list so that one platform's entries
/// follow [orderedSlice], without touching any other platform's entries.
///
/// The stored list interleaves every platform, while a reorder gesture is
/// always scoped to a single platform tab. This maps the reordered slice back
/// onto the slots that platform already occupies, preserving the surrounding
/// entries and their order.
///
/// Returns [current] unchanged when:
/// * [orderedSlice] is empty or nothing in it carries a [LiveArea.identityKey];
/// * the slice's per-platform entry count disagrees with the store — a caller
///   working from a stale snapshot would otherwise silently orphan or
///   duplicate rows;
/// * the resolved slot count cannot be paired with the ordered entries.
List<LiveArea> applyAreaReorder(
  List<LiveArea> current,
  List<LiveArea> orderedSlice,
) {
  final replacementByKey = <String, LiveArea>{};
  for (final area in orderedSlice) {
    final key = area.identityKey;
    if (key != null) replacementByKey[key] = area;
  }
  if (replacementByKey.isEmpty) return current;

  // Which platforms this slice speaks for. A reorder gesture always covers one
  // tab, i.e. one platform, but the helper stays correct if several arrive.
  final platformsInSlice = <String>{
    for (final area in orderedSlice) area.platform ?? '',
  };

  // A slice that is missing an entry the store still holds came from a stale
  // snapshot. Writing it back would silently orphan that entry, so reject.
  for (final platform in platformsInSlice) {
    // Only identifiable entries can take part in a reorder; anything without a
    // stable key is not reachable from a tab and must not fail the check.
    final storedCount = current
        .where((area) =>
            (area.platform ?? '') == platform && area.identityKey != null)
        .length;
    final sliceCount = orderedSlice
        .where((area) =>
            (area.platform ?? '') == platform && area.identityKey != null)
        .length;
    if (storedCount != sliceCount) return current;
  }

  final occupiedSlots = <int>[];
  for (var index = 0; index < current.length; index++) {
    final key = current[index].identityKey;
    if (key != null && replacementByKey.containsKey(key)) {
      occupiedSlots.add(index);
    }
  }

  final ordered = orderedSlice
      .where((area) => replacementByKey.containsKey(area.identityKey))
      .toList(growable: false);

  if (occupiedSlots.length != ordered.length) return current;

  final result = List<LiveArea>.from(current);
  for (var slot = 0; slot < occupiedSlots.length; slot++) {
    result[occupiedSlots[slot]] = ordered[slot];
  }
  return result;
}

/// Counts how many favourite areas [platform] already holds.
int areaCountForPlatform(List<LiveArea> areas, String platform) {
  var count = 0;
  for (final area in areas) {
    if (area.platform == platform) count++;
  }
  return count;
}