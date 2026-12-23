import 'package:livepool/core/index.dart';
import 'package:livepool/core/utils/event_bus.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';

class FollowButton extends StatefulWidget {
  const FollowButton({super.key, required this.room});

  final LiveRoom room;

  @override
  State<FollowButton> createState() => _FollowButtonState();
}

class _FollowButtonState extends State<FollowButton> {
  bool _busy = false;

  Future<void> _toggleFavorite(bool isFavorite) async {
    if (_busy) return;
    setState(() => _busy = true);

    final favorites = FavoriteRoomController.to;
    try {
      if (!isFavorite) {
        final changed = await favorites.addRoomDurably(widget.room);
        if (changed) EventBus.instance.emit('changeFavorite', true);

        if (mounted && (changed || favorites.isFavorite(widget.room))) {
          Navigator.of(context).pop();
        }
        return;
      }

      final confirmed = await showDialog<bool>(
        context: context,
        useRootNavigator: false,
        builder: (dialogContext) => AlertDialog(
          scrollable: true,
          insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          title: Text(i18n('unfollow')),
          content: Text(i18n('unfollow_message', args: {'name': widget.room.nick ?? ''})),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: Text(i18n('cancel'))),
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: Text(i18n('confirm'))),
          ],
        ),
      );

      if (!mounted || confirmed != true) return;

      final changed = await favorites.removeRoomDurably(widget.room);
      if (changed) EventBus.instance.emit('changeFavorite', true);
      if (!mounted) return;
      if (!favorites.isFavorite(widget.room)) {
        Navigator.of(context).pop();
      }
    } catch (error) {
      debugPrint('Favorite room change failed: $error');
      ToastUtil.show(i18n('favorite_changes_save_failed'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final favoriteRooms = FavoriteRoomController.to.favoriteRooms.value;
      final isFavorite = favoriteRooms.any((candidate) => candidate.hasSameIdentity(widget.room));

      return FilledButton.tonal(
        onPressed: _busy ? null : () => _toggleFavorite(isFavorite),
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        ),
        child: Text(
          isFavorite ? i18n('unfollow') : i18n('follow'),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      );
    });
  }
}

/// 封面右上角的「录播」角标。
///
/// 和左上角平台角标保持同一套轻量视觉：半透明黑底 + 小图标 + 短文字，
/// 不抢封面主体，也不会遮掉大块画面。
class ReplayBadge extends StatelessWidget {
  const ReplayBadge({super.key, this.dense = false});

  final bool dense;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: dense ? 6 : 7, vertical: dense ? 3 : 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.58),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.videocam_rounded, color: Colors.white, size: dense ? 11 : 12),
          SizedBox(width: dense ? 3 : 4),
          Text(
            i18n('replay'),
            maxLines: 1,
            style: AppTextStyles.t11.copyWith(
              fontSize: dense ? 10 : 11,
              height: 1.1,
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// A cover metric stays compact and readable without obscuring thumbnails.
/// The full metric name remains available to accessibility and hover users.
class CoverMetricBadge extends StatelessWidget {
  const CoverMetricBadge({
    super.key,
    required this.icon,
    required this.value,
    required this.semanticLabel,
    this.dense = false,
  });

  final IconData icon;
  final String value;
  final String semanticLabel;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // Keep the background mostly neutral so the badge works on both bright
    // and dark cover images. The theme primary color is used as the accent.
    final backgroundColor = theme.brightness == Brightness.dark
        ? Colors.black.withValues(alpha: 0.58)
        : Colors.black.withValues(alpha: 0.48);

    final foregroundColor = Colors.white;

    return Tooltip(
      message: semanticLabel,
      child: Semantics(
        label: semanticLabel,
        container: true,
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: dense ? 6 : 8, vertical: dense ? 4 : 5),
          decoration: BoxDecoration(
            color: backgroundColor,
            borderRadius: BorderRadius.circular(dense ? 10 : 12),
            border: Border.all(color: theme.primaryColor.withValues(alpha: 0.12), width: 0.6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: foregroundColor, size: dense ? 14 : 16),
              SizedBox(width: dense ? 4 : 5),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.fade,
                softWrap: false,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontSize: dense ? 11 : 12,
                  color: foregroundColor,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
