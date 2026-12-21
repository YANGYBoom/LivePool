import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/live_play_controller.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';

/// Audience metric shown inline with the quality and line chips.
///
/// The metric used to lead with an icon and sit alone on its own row, which
/// turned one line of context into a three-row block. It is now plain text:
/// a muted label and the value, sharing a single line with the chips.
class AudienceInfo extends StatelessWidget {
  const AudienceInfo({super.key, required this.controller});

  final LivePlayController controller;

  @override
  Widget build(BuildContext context) {
    if (controller.site == Sites.iptvSite) {
      return const SizedBox.shrink();
    }

    return Obx(() {
      final room = controller.state.value.room.detail;

      if (room == null) {
        return const SizedBox.shrink();
      }

      final app = SettingsService.to.app;
      final theme = Theme.of(context);
      final colors = theme.colorScheme;

      final type = room.audienceType(
        preferRealOnline: app.preferRealOnlineCounts.v,
        platformEnabled: app.isRealOnlineEnabledFor(room.platform),
      );

      final value = room.audienceValue(
        preferRealOnline: app.preferRealOnlineCounts.v,
        platformEnabled: app.isRealOnlineEnabledFor(room.platform),
      );

      final label = i18n(switch (type) {
        AudienceMetricType.onlineViewers => 'audience_online',
        AudienceMetricType.totalViewers => 'audience_total',
        AudienceMetricType.followers => 'audience_followers',
        AudienceMetricType.popularity => 'audience_popularity',
        AudienceMetricType.unknown => 'audience_count',
      });

      // 没有数值就整格不画。
      //
      // 以前画的是「热度 等待中」—— 那等于把「我们不知道」当成一个读数印在
      // 页面上，用户读到的是一条假信息。用户的要求也一样：「热度如果有则
      // 左对齐，没有就隐藏」。这里返回零尺寸，[PlaybackControlsLayout] 收到
      // 空宽度后连分隔位置都不留，右侧的清晰度/线路自然贴到最右。
      if (value.trim().isEmpty) return const SizedBox.shrink();

      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
            ),
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              readableCount(value),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: colors.onSurface,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      );
    });
  }
}