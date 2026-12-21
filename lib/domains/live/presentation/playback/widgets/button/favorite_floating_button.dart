import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/utils/event_bus.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';

class FavoriteFloatingButton extends StatefulWidget {
  const FavoriteFloatingButton({super.key, required this.room, this.compact = false});

  final LiveRoom room;
  final bool compact;

  @override
  State<FavoriteFloatingButton> createState() => _FavoriteFloatingButtonState();
}

class _FavoriteFloatingButtonState extends State<FavoriteFloatingButton> {
  bool _pending = false;

  Future<void> _toggleFavorite(BuildContext context, bool isFavorite) async {
    if (_pending) return;
    final targetRoom = widget.room;
    setState(() => _pending = true);
    try {
      if (!isFavorite) {
        if (await FavoriteRoomController.to.addRoomDurably(targetRoom)) {
          EventBus.instance.emit('changeFavorite', true);
        }
        return;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(i18n('unfollow')),
          content: Text(i18n('unfollow_message', args: {'name': targetRoom.nick ?? ''})),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: Text(i18n('cancel'))),
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: Text(i18n('confirm'))),
          ],
        ),
      );
      if (confirmed == true && await FavoriteRoomController.to.removeRoomDurably(targetRoom)) {
        EventBus.instance.emit('changeFavorite', true);
      }
    } catch (error) {
      debugPrint('Favorite room change failed: $error');
      ToastUtil.show(i18n('favorite_changes_save_failed'));
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      // Explicitly observe the persisted list. The former EventBus + local
      // setState path missed canonical room-id changes and external updates.
      final favoriteRooms = FavoriteRoomController.to.favoriteRooms.value;
      final isFavorite = favoriteRooms.any((candidate) => candidate.hasSameIdentity(widget.room));
      final label = i18n(isFavorite ? 'followed' : 'follow');

      if (widget.compact) {
        final colors = Theme.of(context).colorScheme;
        return AppHeaderActionButton(
          key: const ValueKey('favorite-action-button-compact'),
          // 关注是这一行里的主操作：用 primary 系的容器色，只有在已关注
          // 之后才降级成中性灰，让「已关注 / 未关注」一眼能分清。
          backgroundColor: isFavorite ? colors.surfaceContainerHighest : colors.primaryContainer,
          foregroundColor: isFavorite ? colors.onSurfaceVariant : colors.onPrimaryContainer,
          tooltip: label,
          icon: isFavorite ? Remix.heart_3_fill : Remix.heart_3_line,
          onPressed: _pending ? null : () => _toggleFavorite(context, isFavorite),
        );
      }
      return FilledButton(
        key: const ValueKey('favorite-action-button-expanded'),
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.all(
            isFavorite ? Get.theme.colorScheme.primary.withAlpha(125) : Get.theme.colorScheme.primary,
          ),
          // 设计图中的「+关注」胶囊按钮；视觉高度小于 48dp，但保留 48dp
          // 的材质触控区域，小屏和大字体下仍容易点到。
          shape: WidgetStateProperty.all(const StadiumBorder()),
          padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 14, vertical: 6)),
          textStyle: WidgetStateProperty.all(AppTextStyles.t12),
          minimumSize: WidgetStateProperty.all(const Size(72, 36)),
          tapTargetSize: MaterialTapTargetSize.padded,
        ),
        onPressed: _pending ? null : () => _toggleFavorite(context, isFavorite),
        child: Text(label),
      );
    });
  }
}
