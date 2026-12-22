import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/widgets/common_avatar.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/data/history_controller.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_tab.dart';

enum _PickerSource { favorites, history }

@visibleForTesting
int compareMultiviewRooms(
  LiveRoom a,
  LiveRoom b, {
  bool preferRealOnline = false,
  bool Function(String? platform)? platformEnabled,
}) {
  var result = (b.isPlayableNow ? 1 : 0).compareTo(a.isPlayableNow ? 1 : 0);
  if (result != 0) return result;
  return LiveRoom.compareAudienceRanking(
    a,
    b,
    preferRealOnline: preferRealOnline,
    platformEnabled: platformEnabled ?? (_) => false,
  );
}

class MultiviewRoomPicker extends StatefulWidget {
  const MultiviewRoomPicker({super.key, required this.cellIndex, required this.onPicked});

  final int cellIndex;

  final void Function(LiveRoom liveroom) onPicked;

  @override
  State<MultiviewRoomPicker> createState() => _MultiviewRoomPickerState();
}

class _MultiviewRoomPickerState extends State<MultiviewRoomPicker> {
  _PickerSource _source = _PickerSource.favorites;
  String _query = '';

  List<LiveRoom> _roomsFor(_PickerSource source) {
    final raw = switch (source) {
      // 已关显示的平台不进入多窗口的关注候选，和关注页保持同一份可见集合。
      _PickerSource.favorites => FavoriteRoomController.to.visibleFavoriteRooms,
      _PickerSource.history => HistoryController.to.historyRooms.v,
    };

    final query = _query.trim().toLowerCase();

    final rooms = raw.where((room) {
      final platform = room.platform?.trim().toLowerCase() ?? '';
      if (!Sites.isSupported(platform)) return false;
      if ((room.roomId?.trim() ?? '').isEmpty) return false;

      if (query.isNotEmpty) {
        final nick = (room.nick ?? '').toLowerCase();
        final title = (room.title ?? '').toLowerCase();

        if (!nick.contains(query) && !title.contains(query)) {
          return false;
        }
      }

      return true;
    }).toList();

    final app = SettingsService.to.app;
    rooms.sort(
      (left, right) => compareMultiviewRooms(
        left,
        right,
        preferRealOnline: app.preferRealOnlineCounts.v,
        platformEnabled: app.isRealOnlineEnabledFor,
      ),
    );

    return rooms;
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final rooms = _roomsFor(_source);
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              onChanged: (value) => setState(() => _query = value),
              style: AppTextStyles.t13,
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Remix.search_line, size: 20),
                hintText: i18n('multiview_search_hint'),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: SegmentedButton<_PickerSource>(
              showSelectedIcon: false,
              selected: {_source},
              onSelectionChanged: (selection) => setState(() => _source = selection.first),
              segments: [
                ButtonSegment(value: _PickerSource.favorites, label: Text(i18n('favorites_title'))),
                ButtonSegment(value: _PickerSource.history, label: Text(i18n('history'))),
              ],
            ),
          ),
          Expanded(
            child: rooms.isEmpty
                ? AppStatusView(
                    type: AppStatusType.empty,
                    icon: Remix.tv_2_line,
                    title: i18n('multiview_no_rooms_title'),
                    subtitle: i18n('multiview_no_rooms_subtitle'),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                    itemCount: rooms.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 2),
                    itemBuilder: (context, index) {
                      final room = rooms[index];
                      return ListTile(
                        leading: _RoomTileLeading(room: room),
                        title: Text(
                          room.nick ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.t14Medium,
                        ),
                        subtitle: Text(
                          room.title ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.t12Muted,
                        ),
                        trailing: _LiveStatusBadge(room: room),
                        onTap: () => widget.onPicked(room),
                      );
                    },
                  
                    physics: const LivePoolScrollPhysics(),),
          ),
        ],
      );
    });
  }
}

class _RoomTileLeading extends StatelessWidget {
  const _RoomTileLeading({required this.room});

  final LiveRoom room;

  @override
  Widget build(BuildContext context) {
    final platform = room.platform?.trim().toLowerCase() ?? '';
    final hasLogo = Sites.isSupported(platform);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        CommonAvatar(avatarUrl: room.avatar, fallbackName: room.nick, radius: 19),
        if (hasLogo)
          Positioned(
            right: -3,
            bottom: -3,
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerLowest,
                shape: BoxShape.circle,
              ),
              child: PlatformLogoAsset(asset: Sites.logoForId(platform), size: 14),
            ),
          ),
      ],
    );
  }
}

class _LiveStatusBadge extends StatelessWidget {
  const _LiveStatusBadge({required this.room});

  final LiveRoom room;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = room.effectiveLiveStatus;
    final isLive = status == LiveStatus.live;
    final isReplay = status == LiveStatus.replay;
    final isCarousel = status == LiveStatus.carousel;
    final isPending = status == LiveStatus.unknown;
    // "Live now" keeps a success green because it is a state, not decoration;
    // #31C24C was picked against the old canvas and read as neon on the
    // lighter presets, so it drops to the same shade600 used for the other
    // success indicators in the app.
    final Color liveColor = Colors.green.shade600;
    final color = isLive
        ? liveColor
        : isReplay || isCarousel
        ? theme.colorScheme.tertiary
        : theme.colorScheme.onSurfaceVariant.withValues(alpha: isPending ? 0.5 : 0.35);
    final labelKey = isLive
        ? 'live_now'
        : isReplay
        ? 'replay'
        : isCarousel
        ? 'carousel'
        : isPending
        ? 'favorite_status_unknown'
        : 'offline';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        ),
        const SizedBox(width: 5),
        Text(
          i18n(labelKey),
          style: AppTextStyles.t11.copyWith(color: color, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}
