import 'package:flutter/material.dart';
import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/core/widgets/common_avatar.dart';
import 'package:livepool/core/widgets/livepool_scroll_physics.dart';

/// Keep the user's saved order and never expose disabled platforms.
List<LiveRoom> selectFavoriteRailRooms(Iterable<LiveRoom> rooms, Iterable<String> shownPlatforms, String platform) {
  final shown = shownPlatforms.map((id) => id.trim().toLowerCase()).toSet();
  final selected = platform.trim().toLowerCase();
  if (!shown.contains(selected)) return const [];
  return rooms.where((room) => room.normalizedPlatformId == selected).take(12).toList(growable: false);
}

/// 首页横排只展示当前平台、且正在直播的已关注主播（未开播/录播/轮播不进入）。
/// platform 为「全部」时展示所有显示中的平台；保留保存顺序与 12 条上限。
List<LiveRoom> selectHomeFavoriteRailRooms(
  Iterable<LiveRoom> rooms,
  Iterable<String> shownPlatforms,
  String platform,
) {
  final shown = shownPlatforms.map((id) => id.trim().toLowerCase()).toSet();
  final selected = platform.trim().toLowerCase();
  final allPlatforms = selected.isEmpty || selected == 'all';
  return rooms
      .where(
        (room) =>
            room.isLiveNow &&
            shown.contains(room.normalizedPlatformId) &&
            (allPlatforms || room.normalizedPlatformId == selected),
      )
      .take(12)
      .toList(growable: false);
}

/// Rooms for the priority rail: the user's hand-picked keys, in their order.
///
/// Only rooms present in [visibleRooms] survive, so the rail follows the same
/// platform / tag / search filtering as the grid underneath it. A priority key
/// for a room that is filtered out (or no longer followed) simply does not
/// render instead of leaking into another platform's tab.
List<LiveRoom> selectImportantRailRooms(Iterable<LiveRoom> visibleRooms, Iterable<String> importantKeys) {
  if (importantKeys.isEmpty) return const [];
  final byKey = <String, LiveRoom>{for (final room in visibleRooms) room.identityKey: room};
  return [
    for (final key in importantKeys) ?byKey[key],
  ];
}

/// The parent page supplies vertical scrolling, so this composition must shrink-wrap.
class FavoriteRailEmptyState extends StatelessWidget {
  const FavoriteRailEmptyState({super.key, required this.rail, required this.status});

  final Widget rail;
  final Widget status;

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [rail, status]);
}

/// Saved rooms only: this rail does not infer a current live status.
class FavoriteRoomRail extends StatelessWidget {
  const FavoriteRoomRail({
    super.key,
    required this.rooms,
    this.title,
    this.seeAllLabel,
    this.onSeeAll,
    this.markImportant = false,
    required this.onRoomTap,
  });

  final List<LiveRoom> rooms;
  final String? title;

  /// Optional trailing action shown beside the heading (e.g. "全部 ›").
  final String? seeAllLabel;
  final VoidCallback? onSeeAll;

  /// Draws a small star on each avatar. The favourites page rail is a
  /// hand-picked "priority" subset, so the badge explains why only these hosts
  /// appear while the grid below shows every follow.
  final bool markImportant;
  final ValueChanged<LiveRoom> onRoomTap;

  @override
  Widget build(BuildContext context) {
    if (rooms.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final style = theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final labelHeight = MediaQuery.textScalerOf(context).scale(style?.fontSize ?? 12) * (style?.height ?? 1.4);
    const double avatarExtent = 62;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title case final label?) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
                if (onSeeAll != null && seeAllLabel != null)
                  Semantics(
                    button: true,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: onSeeAll,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(seeAllLabel!, style: style?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                            Icon(Icons.chevron_right_rounded, size: 16, color: theme.colorScheme.onSurfaceVariant),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          SizedBox(
            height: avatarExtent + labelHeight + 12,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              // The rail sits inside a vertical pull-to-refresh owner. Without
              // its own physics it inherits that owner's refresh physics, so a
              // horizontal slide would drag the header out and the indicator
              // would paint a rotated strip of text along the left edge.
              physics: const LivePoolBoundedScrollPhysics(),
              itemCount: rooms.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, index) {
                final room = rooms[index];
                final nick = room.nick?.trim() ?? '';
                final roomTitle = room.title?.trim() ?? '';
                final name = nick.isNotEmpty ? nick : (roomTitle.isNotEmpty ? roomTitle : (room.roomId ?? ''));
                return SizedBox(
                  width: 72,
                  child: Semantics(
                    label: name,
                    button: true,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => onRoomTap(room),
                      child: ExcludeSemantics(
                        child: Column(
                          children: [
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(2.5),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: theme.colorScheme.primary.withValues(alpha: 0.55),
                                      width: 1.5,
                                    ),
                                  ),
                                  child: CommonAvatar(avatarUrl: room.avatar, radius: 27, fallbackName: name),
                                ),
                                if (markImportant)
                                  Positioned(
                                    right: -2,
                                    bottom: 2,
                                    child: Container(
                                      padding: const EdgeInsets.all(3),
                                      decoration: BoxDecoration(
                                        color: theme.colorScheme.surface,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: theme.colorScheme.primary.withValues(alpha: 0.35),
                                          width: 1,
                                        ),
                                      ),
                                      child: Icon(
                                        RemixIcons.star_fill,
                                        size: 11,
                                        color: theme.colorScheme.primary,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
