import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/network/image_cache_manager.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_tab.dart';

/// 关注页的横向直播行：封面缩略图 + 房间标题/状态 + 进入直播间入口。
/// 与设计图的关注列表行一致，点击行为与网格卡片相同。
class FavoriteRoomListRow extends StatelessWidget {
  const FavoriteRoomListRow({super.key, required this.room});

  final LiveRoom room;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final coverUrl = normalizeNetworkImageUrl(room.cover);
    final int coverCacheWidth = (112 * MediaQuery.devicePixelRatioOf(context)).round().clamp(168, 336).toInt();
    final platform = platformDisplayName(room.platform ?? '');
    final nick = room.nick?.trim() ?? '';
    final area = room.area?.trim() ?? '';
    // 状态还没确认（刷新失败/超时）时不能说「未开播」：那是在拿「查不到」
    // 冒充「平台明确说没播」，插件平台网络慢时尤其容易误导。
    final status = room.isLiveStatusPending
        ? i18n('favorite_status_unknown')
        : (room.isLiveNow == true ? i18n('live_now') : (room.isRecord == true ? i18n('replay') : i18n('offline')));
    final subtitle = <String>[platform, area, status].where((part) => part.isNotEmpty).join(' · ');
    final title = room.title?.trim().isNotEmpty == true ? room.title!.trim() : nick;

    return Semantics(
      button: true,
      label: <String>[title, if (nick.isNotEmpty && nick != title) nick, subtitle].where((part) => part.isNotEmpty).join(', '),
      child: InkWell(
        key: ValueKey('favorite-room-row-${room.platform}-${room.roomId}'),
        borderRadius: BorderRadius.circular(14),
        onTap: () => unawaited(AppNavigator.toLiveRoomDetail(liveRoom: room)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 112,
                  child: Stack(
                    key: const ValueKey('favorite-row-cover'),
                    alignment: Alignment.topLeft,
                    children: [
                      Positioned.fill(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: coverUrl.isEmpty
                              ? ColoredBox(
                                  color: colors.surfaceContainerHighest,
                                  child: Icon(Icons.live_tv_rounded, size: 22, color: colors.onSurfaceVariant),
                                )
                              : CachedNetworkImage(
                                  imageUrl: coverUrl,
                                  httpHeaders: networkImageHeaders(coverUrl),
                                  cacheManager: AppImageCacheManager.instance,
                                  fit: BoxFit.cover,
                                  memCacheWidth: coverCacheWidth,
                                  fadeInDuration: Duration.zero,
                                  fadeOutDuration: Duration.zero,
                                  placeholder: (context, _) => ColoredBox(color: colors.surfaceContainerHighest),
                                  errorWidget: (context, _, _) => ColoredBox(
                                    color: colors.surfaceContainerHighest,
                                    child: Icon(Icons.broken_image_outlined, size: 20, color: colors.onSurfaceVariant),
                                  ),
                                ),
                        ),
                      ),
                      // 关注页封面左上角平台角标，与网格卡片保持一致。
                      Positioned(
                        left: 5,
                        top: 5,
                        child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 100),
                      child: Container(
                        key: const ValueKey('favorite-row-platform-badge'),
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.58),
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PlatformLogoAsset(asset: Sites.logoForId(room.normalizedPlatformId), size: 12),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                platform,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyles.t11.copyWith(
                                  fontSize: 10,
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyLarge
                          ?.copyWith(fontWeight: FontWeight.w700, color: colors.onSurface, height: 1.3),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                    ),
                    if (nick.isNotEmpty && nick != title) ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Icon(Icons.person_outline_rounded, size: 14, color: colors.onSurfaceVariant),
                          const SizedBox(width: 3),
                          Expanded(
                            child: Text(
                              nick,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 6),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // 行尾多了星标按钮，正文区变窄；这条入口文案必须能收缩，
                        // 否则窄屏/大字号下会横向溢出。
                        Flexible(
                          child: Text(
                            i18n('enter_live_room'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: colors.primary, fontWeight: FontWeight.w700),
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded, size: 14, color: colors.primary),
                      ],
                    ),
                  ],
                ),
              ),
              // 重点关注开关：列表视图下网格卡片的星标入口不可见，这里补一个，
              // 否则切到列表视图就没法把主播放进顶部横排。
              Align(
                alignment: Alignment.topCenter,
                child: Obx(() {
                final favorites = FavoriteRoomController.to;
                final bool important = favorites.isImportant(room);
                return IconButton(
                  key: ValueKey('favorite-row-important-${room.platform}-${room.roomId}'),
                  tooltip: important ? i18n('favorite_important_remove') : i18n('favorite_important_add'),
                  constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    important ? Remix.star_fill : Remix.star_line,
                    size: 20,
                    color: important ? colors.primary : colors.onSurfaceVariant,
                  ),
                  onPressed: () {
                    final result = favorites.toggleImportant(room);
                    if (result == null) {
                      ToastUtil.show(i18n('favorite_important_need_follow'));
                      return;
                    }
                    ToastUtil.show(i18n(result ? 'favorite_important_added' : 'favorite_important_removed'));
                  },
                  );
                }),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
