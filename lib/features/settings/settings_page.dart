import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/glass_nav_bar.dart';
import 'package:livepool/core/source_check/source_check_feature.dart';
import 'package:livepool/domains/iptv/presentation/iptv_page.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/history/history_page.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/data/history_controller.dart';
import 'package:livepool/features/backup/backup_page.dart';
import 'package:livepool/features/settings/widgets/angel_plugin_unlock_trigger.dart';
import 'package:livepool/features/settings/pages/area_cover_mapping_page.dart';
import 'package:livepool/features/settings/pages/refresh_settings_page.dart';
import 'package:livepool/features/settings/pages/theme_settings_page.dart';
import 'package:livepool/domains/wallpaper/presentation/wallpaper_page.dart';
import 'package:livepool/features/settings/pages/video_settings_page.dart';
import 'package:livepool/features/settings/pages/local_config_preview_page.dart';
import 'package:livepool/features/settings/pages/platform_settings_page.dart';
import 'package:livepool/features/settings/pages/platform_area_visibility_page.dart';
import 'package:livepool/features/settings/pages/cache_data_settings_page.dart';
import 'package:livepool/features/settings/pages/general_settings_page.dart';
import 'package:livepool/features/settings/pages/navigation_settings_page.dart';
import 'package:livepool/features/settings/pages/network_proxy_settings_page.dart';
import 'package:livepool/features/settings/pages/player_kernel_settings_page.dart';
import 'package:livepool/features/settings/pages/local_interaction_settings_page.dart';

/// Identity block at the top of the "我的" page: avatar, product name and the
/// three counters a viewer actually returns for.
///
/// The counters read their controllers defensively. Every controller behind
/// them is registered with `lazyPut(fenix: true)`, so a bare `Get.find` inside
/// `build` would *create* it during layout - and for the recorder that means
/// spinning up scheduling machinery just to render a number. `isRegistered`
/// only inspects the key table; a controller that was never touched reports 0.
class _MyIdentityCard extends StatelessWidget {
  const _MyIdentityCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // 顶部身份区唯一有资格用渐变的地方：它是整页的视觉锚点，而渐变色只取自
    // 主题 primary，深浅主题都跟着走，不会出现第二套配色。
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.primary.withValues(alpha: 0.13), colors.surfaceContainerLow],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 25,
                backgroundColor: colors.primary,
                child: Icon(Remix.play_fill, color: colors.onPrimary, size: 27),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: AngelPluginUnlockTrigger(
                  key: const ValueKey('app-name-angel-unlock'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'LivePool',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.t18Bold.copyWith(color: colors.onSurface),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        i18n('my_library_subtitle'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.t12.copyWith(color: colors.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // No hairlines between the identity card and the stat row.
          //
          // `outlineVariant` is a light grey in the dark presets, so a 0.6px
          // rule sat as a bright scratch across the tinted card and read as a
          // rendering artefact rather than a separator. The stats already
          // separate themselves by alignment and weight, so the card is left
          // uninterrupted.
          Row(
            children: [
              _MyStat(
                value: _countOf<FavoriteRoomController>((FavoriteRoomController c) => c.visibleFavoriteRooms.length),
                label: i18n('favorites_title'),
                onTap: () => Get.toNamed(RoutePath.kFavorite),
              ),
              _MyStat(
                value: _countOf<FavoriteRoomController>((FavoriteRoomController c) => c.favoriteAreas.v.length),
                label: i18nOr('my_stat_areas', '分区'),
                onTap: () => Get.toNamed(RoutePath.kFavoriteAreas),
              ),
              _MyStat(
                value: _countOf<HistoryController>((HistoryController c) => c.historyRooms.v.length),
                label: i18nOr('my_stat_history', '历史'),
                onTap: () => Get.to(() => const HistoryPage()),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Formats a controller-backed count, or `-` when the controller has not been
  /// instantiated yet.
  ///
  /// [Obx] subscribes to the list so the number follows changes, but the
  /// `Get.find` is guarded first: wrapping the find itself in the reactive
  /// builder would instantiate the controller on first frame.
  Widget _countOf<T extends GetxController>(int Function(T controller) read) {
    if (!Get.isRegistered<T>()) return const Text('-');
    final T controller = Get.find<T>();
    return Obx(() => Text('${read(controller)}'));
  }
}

/// Section caption used on the "我的" page. Unlike settings captions these are
/// dark, slightly larger headings in the 08 design reference.
class _MySectionTitle extends StatelessWidget {
  const _MySectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 10),
      child: Text(text, style: AppTextStyles.t16Bold.copyWith(color: theme.colorScheme.onSurface)),
    );
  }
}

/// One cell of the identity card's counter strip.
///
/// Mature live apps (斗鱼 / 虎牙 / SOOP) put the three things a viewer actually
/// returns for - who they follow, what they saved, what they watched - on the
/// header itself, because it is the only block on the page that carries real
/// data instead of a navigation label. Keeping them as list rows spent a whole
/// section on three numbers.
class _MyStat extends StatelessWidget {
  const _MyStat({required this.value, required this.label, required this.onTap});

  final Widget value;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: DefaultTextStyle.merge(
                  style: AppTextStyles.t18Bold.copyWith(color: colors.onSurface),
                  maxLines: 1,
                  child: value,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.t11.copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Grid entry used by the "常用工具" block.
///
/// The tools row previously stacked five full-width list rows, which pushed the
/// last two entries below the fold. Their labels are short enough to sit three
/// per row, so the whole block now costs two rows of height.
///
/// Icons stay on one tone: the design baseline forbids per-entry accent
/// colours, and a grid of differently tinted squares is exactly that.
class _MyGridEntry extends StatelessWidget {
  const _MyGridEntry({required this.icon, required this.title, required this.onTap});

  final IconData icon;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 实心图标本身就是一块色，底块再重就会变成「色块叠色块」，
            // 显得脏。底块只做轻微的落位提示，靠图标撑视觉。
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: colors.primaryContainer.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, size: 19, color: colors.primary),
            ),
            const SizedBox(height: 8),
            Text(
              title,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.t12.copyWith(color: colors.onSurface, height: 1.25),
            ),
          ],
        ),
      ),
    );
  }
}

/// One tool in the "常用工具" grid.
class _MyToolEntry {
  const _MyToolEntry({required this.icon, required this.title, required this.onTap});

  final IconData icon;
  final String title;
  final VoidCallback onTap;
}

/// Lays the tool entries out three per row on one shared surface.
///
/// The grid keeps the same one-tone icon treatment as the list rows it
/// replaced, so the block reads as a section rather than a colour chart.
class _MyToolGrid extends StatelessWidget {
  const _MyToolGrid({required this.entries});

  final List<_MyToolEntry> entries;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final cardColor = theme.cardTheme.color ?? colors.surfaceContainerLow;

    return Material(
      clipBehavior: Clip.antiAlias,
      color: cardColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.5), width: 0.6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // 大字体或窄屏时三列会把标签压成两行以上的碎片，降成两列。
            final double scaledLabel = MediaQuery.textScalerOf(context).scale(12);
            final int columns = constraints.maxWidth < 280 || scaledLabel > 15 ? 2 : 3;
            final int rows = (entries.length / columns).ceil();
            final List<Widget> lines = <Widget>[];
            for (int row = 0; row < rows; row++) {
              final int start = row * columns;
              final int end = (start + columns).clamp(0, entries.length);
              final List<_MyToolEntry> slice = entries.sublist(start, end);
              lines.add(
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    for (final _MyToolEntry entry in slice)
                      Expanded(
                        child: _MyGridEntry(icon: entry.icon, title: entry.title, onTap: entry.onTap),
                      ),
                    // 末行不足一列时补空位，保持每格宽度一致。
                    for (int pad = slice.length; pad < columns; pad++) const Expanded(child: SizedBox()),
                  ],
                ),
              );
            }
            return Column(mainAxisSize: MainAxisSize.min, children: lines);
          },
        ),
      ),
    );
  }
}

/// Compact entry row used on the "我的" page.
///
/// The default [BuildContext.buildTile] reserves room for a two-line slot
/// (title + subtitle) on every row. On this page most entries are
/// self-explanatory and the subtitles only repeated the title, so the rows
/// drop the second line and use the dense variant: six entries then fit where
/// two used to.
class _MyEntry extends StatelessWidget {
  const _MyEntry({required this.icon, required this.title, required this.onTap});

  final IconData icon;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      horizontalTitleGap: 10,
      minLeadingWidth: 0,
      minVerticalPadding: 0,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: Icon(icon, color: theme.colorScheme.primary, size: 22),
      title: Text(
        title,
        style: AppTextStyles.t15.copyWith(fontWeight: FontWeight.w600, color: theme.colorScheme.onSurface),
      ),
      trailing: Icon(
        Icons.chevron_right_rounded,
        color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.65),
        size: 20,
      ),
      onTap: onTap,
    );
  }
}

/// Personal library and utility entry points; settings stay one route away.
class MyPage extends StatelessWidget {
  const MyPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: LivePoolAppBar(title: Text(i18n('nav_my'))),
      body: ListView(
        physics: const LivePoolScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + GlassNavBar.contentInset),
        children: [
          // 身份卡：头像 + 名称 + 三格计数。
          //
          // 成熟直播 App 都把「关注 / 收藏 / 历史」这类真实计数直接压在头部，
          // 因为这是整页唯一携带数据而不是导航标签的区域。原来这里是一张只剩
          // 头像和名字的空卡，真正的计数却藏在一整组列表行里，两边都吃亏：
          // 头部没有内容可看，列表又白占一屏。
          _MyIdentityCard(),
          const SizedBox(height: 20),

          // 平台配置原来混在「我的内容」里，和关注、历史挤在一屏；它们改的是
          // 直播平台本身的显隐规则，单独一组更容易被找到，也不再撑高首屏。
          _MySectionTitle(i18n('settings_platform_and_network')),
          context.buildModernCard(<Widget>[
            _MyEntry(
              icon: Remix.apps_2_fill,
              title: i18n('platform_settings'),
              onTap: () => Get.to(() => const PlatformSettingsPage()),
            ),
            _MyEntry(
              icon: Remix.layout_grid_fill,
              title: i18nOr('platform_area_visibility', '直播平台分区管理'),
              onTap: () => Get.to(() => const PlatformAreaVisibilityPage()),
            ),
            _MyEntry(
              icon: Remix.image_2_fill,
              title: i18n('area_cover_mapping_title'),
              onTap: () => Get.to(() => const AreaCoverMappingPage()),
            ),
          ], dense: true),

          const SizedBox(height: 20),
          _MySectionTitle(i18n('my_tools')),
          // 工具项文案都很短，三列宫格把五行压成两行；设置类入口留在列表里
          // 反而会让人不断往下滚。
          _MyToolGrid(
            entries: <_MyToolEntry>[
              _MyToolEntry(
                icon: Remix.settings_4_fill,
                title: i18n('settings_title'),
                onTap: () => Get.to(() => const SettingsPage()),
              ),
              _MyToolEntry(
                icon: Remix.user_settings_fill,
                title: i18n('third_party_auth'),
                onTap: () => Get.toNamed(RoutePath.kSettingsAccount),
              ),
              if (SourceCheckFeature.enabled)
                _MyToolEntry(
                  icon: Remix.radar_fill,
                  title: i18n('source_check_title'),
                  onTap: () => Get.toNamed(RoutePath.kSourceCheck),
                ),
              _MyToolEntry(
                icon: Remix.links_fill,
                title: i18n('open_link'),
                onTap: () => Get.toNamed(RoutePath.kToolbox),
              ),
              _MyToolEntry(
                icon: Remix.cloud_fill,
                title: i18n('backup_recover'),
                onTap: () => Get.to(() => const BackupPage()),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class SettingsPage extends GetView<SettingsService> {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final screenWidth = mediaQuery.size.width;
    final scaledActionFontSize = mediaQuery.textScaler.scale(14);
    final useCompactConfigAction = screenWidth < 520 || scaledActionFontSize > 18;
    final configPreviewLabel = i18n('config_preview');
    void openConfigPreview() => Get.to(() => LocalConfigPreviewPage());

    return Scaffold(
      appBar: LivePoolAppBar(
        scrolledUnderElevation: screenWidth > 640 ? 0 : null,
        title: Text(i18n('settings_title'), maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (useCompactConfigAction)
            IconButton(
              key: const ValueKey('settings-config-preview-action'),
              tooltip: configPreviewLabel,
              onPressed: openConfigPreview,
              icon: const Icon(Remix.file_text_line, size: 20),
            )
          else
            TextButton.icon(
              key: const ValueKey('settings-config-preview-action'),
              onPressed: openConfigPreview,
              icon: const Icon(Remix.file_text_line, size: 18),
              label: Text(configPreviewLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: ListView(
        physics: const LivePoolScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          context.buildGroupTitle(i18n('settings_viewing_experience')),
          context.buildModernCard([
            context.buildTile(
              icon: Remix.palette_line,
              title: i18n("theme_customization"),
              subtitle: i18n("theme_customization_desc"),
              onTap: () => Get.to(() => const ThemeSettingsPage()),
            ),
            context.buildTile(
              icon: Remix.image_line,
              title: i18n("ui_background_settings"),
              subtitle: i18n("background_entry_subtitle"),
              onTap: () => Get.to(() => const WallpaperPage()),
            ),
            context.buildTile(
              icon: Remix.refresh_line,
              title: i18n("refresh_settings"),
              subtitle: i18n("refresh_settings_subtitle"),
              onTap: () => Get.to(() => const RefreshSettingsPage()),
            ),
            context.buildTile(
              icon: Remix.film_line,
              title: i18n("video"),
              subtitle: i18n("video_desc"),
              onTap: () => Get.to(() => const VideoSettingsPage()),
            ),
            context.buildTile(
              icon: Remix.cpu_line,
              title: i18n("player_kernel"),
              subtitle: i18n("player_kernel_desc"),
              onTap: () => Get.to(() => const PlayerKernelSettingsPage()),
            ),
            context.buildTile(
              icon: Icons.auto_awesome_rounded,
              title: i18n('local_interaction_title'),
              subtitle: i18n('local_interaction_settings_desc'),
              onTap: () => Get.to(() => const LocalInteractionSettingsPage()),
            ),
          ]),

          const SizedBox(height: 20),
          context.buildGroupTitle(i18n('general_settings')),
          context.buildModernCard([
            // 这两页在 84cc578「设置升为底栏页签」重构时丢了入口，页面的功能
            // 还在但用户碰不到：刷新率模式、窗口尺寸、定时关机、退出确认、
            // 底栏排序与显隐都只能从这两个页面改。恢复入口而不是删页面。
            context.buildTile(
              icon: Remix.settings_3_line,
              title: i18n("general"),
              subtitle: i18n("general_desc"),
              onTap: () => Get.to(() => const GeneralSettingsPage()),
            ),
            context.buildTile(
              icon: Remix.dashboard_3_line,
              title: i18n("navigation_display_settings"),
              subtitle: i18n("navigation_display_settings_desc"),
              onTap: () => Get.to(() => const NavigationSettingsPage()),
            ),
          ]),

          const SizedBox(height: 20),
          context.buildGroupTitle(i18n('settings_platform_and_network')),
          context.buildModernCard([
            if (Sites.supportsIptv)
              context.buildTile(
                icon: Remix.tv_line,
                title: i18n("iptv_settings"),
                subtitle: i18n("manage_iptv_sources"),
                onTap: () => Get.to(() => const IptvPage()),
              ),
            context.buildTile(
              icon: Remix.global_line,
              title: i18n("custom_network_proxy"),
              subtitle: i18n("custom_network_proxy_desc"),
              onTap: () => Get.to(() => const NetworkProxySettingsPage()),
            ),
          ]),

          const SizedBox(height: 20),
          context.buildGroupTitle(i18n('settings_app_and_data')),

          context.buildModernCard([
            context.buildTile(
              icon: Remix.database_2_line,
              title: i18n("cache_and_data"),
              subtitle: i18n("cache_and_data_desc"),
              onTap: () => Get.to(() => const CacheDataSettingsPage()),
            ),
            context.buildTile(
              icon: Remix.history_line,
              title: i18n("history"),
              subtitle: i18n("watch_history_desc"),
              onTap: () => Get.to(() => const HistoryPage()),
            ),
            context.buildTile(
              icon: Remix.cloud_line,
              title: i18n("backup_recover"),
              subtitle: i18n("backup_recover_desc"),
              onTap: () => Get.to(() => const BackupPage()),
            ),
            // 「关于」页是检查更新、版本历史与开源许可的唯一入口。这几个
            // 页面当初只挂在 /about 路由上，而路由本身没有任何导航点，
            // 于是整条链路连同启动时的发布历史预加载都成了死代码。
            context.buildTile(
              icon: Remix.information_line,
              title: i18n("about"),
              subtitle: i18n("about_desc"),
              onTap: () => Get.toNamed<void>(RoutePath.kAbout),
            ),
          ]),

          const SizedBox(height: 32),
        ],
      ),
    );
  }
}
