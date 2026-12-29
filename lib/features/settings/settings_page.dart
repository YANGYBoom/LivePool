import 'dart:async';

import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/glass_nav_bar.dart';
import 'package:livepool/core/config/theme_settings_controller.dart';
import 'package:livepool/core/source_check/source_check_feature.dart';
import 'package:livepool/domains/live/presentation/history/history_page.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/data/history_controller.dart';
import 'package:livepool/features/backup/backup_page.dart';
import 'package:livepool/features/settings/widgets/angel_plugin_unlock_trigger.dart';
import 'package:livepool/features/settings/settings_catalog.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/features/settings/pages/area_cover_mapping_page.dart';
import 'package:livepool/features/settings/pages/local_config_preview_page.dart';
import 'package:livepool/features/settings/pages/platform_settings_page.dart';
import 'package:livepool/features/settings/pages/platform_area_visibility_page.dart';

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

/// 「夜场放映厅」设计下的「我的」页：延续首页的深炭底、池青强调与圆角卡片语言，
/// 身份区用新版 App 图标与 Live/Pool 双色字标，平台入口做成三列 bento 卡、
/// 常用工具做成两列卡片，不再是浅色设置页的列表堆叠。
class _NightHallMyPage extends StatelessWidget {
  const _NightHallMyPage();

  @override
  Widget build(BuildContext context) {
    final Color onSurface = Theme.of(context).colorScheme.onSurface;
    return Scaffold(
      backgroundColor: NightHallPalette.canvas,
      body: Stack(
        children: <Widget>[
          // 顶部右侧一团很淡的池青氛围光，和首页放映厅的暗场灯光呼应。
          Positioned(
            top: -150,
            right: -120,
            child: IgnorePointer(
              child: Container(
                width: 360,
                height: 360,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: <Color>[
                      NightHallPalette.accent.withValues(alpha: 0.10),
                      NightHallPalette.accent.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            bottom: false,
            child: ListView(
              key: const ValueKey('my-page-night-hall'),
              physics: const LivePoolScrollPhysics(),
              padding: EdgeInsets.fromLTRB(16, 8, 16, 28 + GlassNavBar.contentInset),
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
                  child: Text(
                    i18n('nav_my'),
                    style: TextStyle(
                      fontSize: 34,
                      height: 1.1,
                      fontWeight: FontWeight.w800,
                      color: onSurface,
                      letterSpacing: -0.5,
                    ),
                  ),
                ),
                const _NightHallIdentityCard(),
                const SizedBox(height: 24),
                _NightHallSectionTitle(i18n('settings_platform_and_network')),
                const SizedBox(height: 10),
                _NightHallPlatformGroup(
                  children: <Widget>[
                    _NightHallPlatformRow(
                      icon: Remix.apps_2_fill,
                      title: i18n('platform_settings'),
                      subtitle: i18nOr('platform_settings_desc', '修改直播平台显示'),
                      onTap: () => Get.to(() => const PlatformSettingsPage()),
                    ),
                    _NightHallPlatformRow(
                      icon: Remix.layout_grid_fill,
                      title: i18nOr('platform_area_visibility', '直播平台分区管理'),
                      subtitle: i18nOr('platform_area_visibility_desc', '按平台分组，显隐指定分区'),
                      onTap: () => Get.to(() => const PlatformAreaVisibilityPage()),
                    ),
                    _NightHallPlatformRow(
                      icon: Remix.image_2_fill,
                      title: i18n('area_cover_mapping_title'),
                      subtitle: i18nOr('area_cover_mapping_subtitle', '为平台一键替换分区板块封面'),
                      onTap: () => Get.to(() => const AreaCoverMappingPage()),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                _NightHallSectionTitle(i18n('my_tools')),
                const SizedBox(height: 10),
                _NightHallToolGrid(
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
          ),
        ],
      ),
    );
  }
}

class _NightHallSectionTitle extends StatelessWidget {
  const _NightHallSectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: <Widget>[
          Container(
            width: 3,
            height: 14,
            decoration: BoxDecoration(color: NightHallPalette.accent, borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(width: 8),
          Text(
            text,
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              color: Theme.of(context).colorScheme.onSurface,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }
}

/// 夜场「我的」身份卡：新版 App 图标 + Live/Pool 双色字标 + 三格数据。
class _NightHallIdentityCard extends StatelessWidget {
  const _NightHallIdentityCard();

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final String brandName = i18nOr('app_name', 'LivePool');
    final int brandSplit = brandName.length < 2 ? brandName.length : (brandName.length / 2).ceil();
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: NightHallPalette.accent.withValues(alpha: 0.22), width: 0.8),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xFF153533), Color(0xFF121B23), Color(0xFF10151B)],
          stops: <double>[0, 0.5, 1],
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: NightHallPalette.accent.withValues(alpha: 0.10),
            blurRadius: 26,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Stack(
          children: <Widget>[
            Positioned(
              top: -56,
              right: -36,
              child: IgnorePointer(
                child: Container(
                  width: 180,
                  height: 180,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: <Color>[
                        NightHallPalette.accent.withValues(alpha: 0.18),
                        NightHallPalette.accent.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      // 直接使用应用桌面图标，和系统桌面/启动图保持同一品牌形象。
                      Container(
                        width: 64,
                        height: 64,
                        foregroundDecoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.10), width: 0.8),
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          boxShadow: <BoxShadow>[
                            BoxShadow(
                              color: NightHallPalette.accent.withValues(alpha: 0.18),
                              blurRadius: 18,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(18),
                          child: Image.asset(
                            'assets/icons/icon.png',
                            width: 64,
                            height: 64,
                            fit: BoxFit.cover,
                            filterQuality: FilterQuality.medium,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: AngelPluginUnlockTrigger(
                          key: const ValueKey('app-name-angel-unlock'),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              RichText(
                                maxLines: 1,
                                text: TextSpan(
                                  style: TextStyle(
                                    fontSize: 24,
                                    fontWeight: FontWeight.w800,
                                    color: colors.onSurface,
                                    letterSpacing: -0.5,
                                    height: 1.15,
                                  ),
                                  children: <TextSpan>[
                                    TextSpan(text: brandName.substring(0, brandSplit)),
                                    TextSpan(
                                      text: brandName.substring(brandSplit),
                                      style: const TextStyle(color: NightHallPalette.accent),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                i18n('my_library_subtitle'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant.withValues(alpha: 0.92)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Container(height: 0.7, color: Colors.white.withValues(alpha: 0.07)),
                  const SizedBox(height: 8),
                  Row(
                    children: <Widget>[
                      _NightStat(
                        value: _countOf<FavoriteRoomController>(
                          (FavoriteRoomController c) => c.visibleFavoriteRooms.length,
                        ),
                        label: i18n('favorites_title'),
                        onTap: () => Get.toNamed(RoutePath.kFavorite),
                      ),
                      _NightStat(
                        value: _countOf<FavoriteRoomController>((FavoriteRoomController c) => c.favoriteAreas.v.length),
                        label: i18nOr('my_stat_areas', '分区'),
                        onTap: () => Get.toNamed(RoutePath.kFavoriteAreas),
                      ),
                      _NightStat(
                        value: _countOf<HistoryController>((HistoryController c) => c.historyRooms.v.length),
                        label: i18nOr('my_stat_history', '历史'),
                        onTap: () => Get.to(() => const HistoryPage()),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _countOf<T extends GetxController>(int Function(T controller) read) {
    if (!Get.isRegistered<T>()) {
      return const Text('-');
    }
    final T controller = Get.find<T>();
    return Obx(() => Text('${read(controller)}'));
  }
}

class _NightStat extends StatelessWidget {
  const _NightStat({required this.value, required this.label, required this.onTap});

  final Widget value;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              FittedBox(
                fit: BoxFit.scaleDown,
                child: DefaultTextStyle.merge(
                  style: TextStyle(
                    fontSize: 25,
                    fontWeight: FontWeight.w800,
                    color: colors.onSurface,
                    letterSpacing: -0.4,
                    height: 1.05,
                  ),
                  maxLines: 1,
                  child: value,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: colors.onSurfaceVariant.withValues(alpha: 0.9),
                  letterSpacing: 0.6,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 夜场「平台与网络」入口：一张圆角卡片内三行紧凑入口，细线分隔。
class _NightHallPlatformGroup extends StatelessWidget {
  const _NightHallPlatformGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Material(
      clipBehavior: Clip.antiAlias,
      color: const Color(0xFF141B22),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.06), width: 0.8),
      ),
      child: Column(
        children: <Widget>[
          for (int i = 0; i < children.length; i++) ...<Widget>[
            if (i > 0)
              Divider(
                height: 1,
                thickness: 0.7,
                indent: 58,
                endIndent: 14,
                color: Colors.white.withValues(alpha: 0.06),
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _NightHallPlatformRow extends StatelessWidget {
  const _NightHallPlatformRow({required this.icon, required this.title, required this.subtitle, required this.onTap});

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Row(
          children: <Widget>[
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: NightHallPalette.accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, size: 18, color: NightHallPalette.accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: colors.onSurface, height: 1.2),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: colors.onSurfaceVariant.withValues(alpha: 0.88),
                      height: 1.2,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 18, color: colors.onSurfaceVariant.withValues(alpha: 0.55)),
          ],
        ),
      ),
    );
  }
}

/// 夜场常用工具：两列卡片；奇数项时最后一项占满整行，避免孤零零半格。
class _NightHallToolGrid extends StatelessWidget {
  const _NightHallToolGrid({required this.entries});

  final List<_MyToolEntry> entries;

  @override
  Widget build(BuildContext context) {
    final List<Widget> rows = <Widget>[];
    for (int i = 0; i < entries.length; i += 2) {
      final _MyToolEntry first = entries[i];
      final bool hasSecond = i + 1 < entries.length;
      if (rows.isNotEmpty) rows.add(const SizedBox(height: 10));
      rows.add(
        Row(
          children: <Widget>[
            Expanded(child: _NightHallToolCard(entry: first)),
            if (hasSecond) ...<Widget>[
              const SizedBox(width: 10),
              Expanded(child: _NightHallToolCard(entry: entries[i + 1])),
            ],
          ],
        ),
      );
    }
    return Column(mainAxisSize: MainAxisSize.min, children: rows);
  }
}

class _NightHallToolCard extends StatelessWidget {
  const _NightHallToolCard({required this.entry});

  final _MyToolEntry entry;

  @override
  Widget build(BuildContext context) {
    return Material(
      clipBehavior: Clip.antiAlias,
      color: const Color(0xFF141B22),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(17),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.06), width: 0.8),
      ),
      child: InkWell(
        onTap: entry.onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 11, 8, 11),
          child: Row(
            children: <Widget>[
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: NightHallPalette.accent.withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(entry.icon, size: 18, color: NightHallPalette.accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  entry.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.onSurface,
                    height: 1.25,
                  ),
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: Theme.of(context).colorScheme.onSurfaceVariant.withValues(alpha: 0.55),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Personal library and utility entry points; settings stay one route away.
class MyPage extends StatelessWidget {
  const MyPage({super.key});

  @override
  Widget build(BuildContext context) {
    // 订阅 pageDesign，保证在主题定制页切回经典/切到夜场后，
    // 仍留在后台栈里的「我的」页立即重建对应布局，而不是保留旧分支。
    if (!Get.isRegistered<SettingsService>() || !Get.isRegistered<ThemeSettingsController>()) {
      return _buildClassicPage(context);
    }
    return Obx(() {
      final bool nightHall = SettingsService.to.theme.isNightHall;
      return nightHall ? const _NightHallMyPage() : _buildClassicPage(context);
    });
  }

  Widget _buildClassicPage(BuildContext context) {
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

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  /// 高级分组展开状态，默认折叠。落盘保存，用户展开一次后下次进入仍然展开。
  static const String advancedExpandedKey = 'settingsAdvancedExpanded';

  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  late bool _advancedExpanded;

  @override
  void initState() {
    super.initState();
    _advancedExpanded = HivePrefUtil.getBool(advancedExpandedKey) ?? false;
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _toggleAdvanced() {
    setState(() => _advancedExpanded = !_advancedExpanded);
    unawaited(HivePrefUtil.setBool(advancedExpandedKey, _advancedExpanded));
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() => _query = '');
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final screenWidth = mediaQuery.size.width;
    final scaledActionFontSize = mediaQuery.textScaler.scale(14);
    final useCompactConfigAction = screenWidth < 520 || scaledActionFontSize > 18;
    final configPreviewLabel = i18n('config_preview');
    void openConfigPreview() => Get.to(() => LocalConfigPreviewPage());

    final List<SettingsEntry> entries = buildSettingsCatalog();
    final bool searching = _query.trim().isNotEmpty;
    final List<SettingsEntry> matches = searching
        ? entries.where((SettingsEntry entry) => entry.matches(_query)).toList(growable: false)
        : const <SettingsEntry>[];
    final List<SettingsEntry> basicEntries = entries
        .where((SettingsEntry entry) => entry.tier == SettingsTier.basic)
        .toList(growable: false);
    final List<SettingsEntry> advancedEntries = entries
        .where((SettingsEntry entry) => entry.tier == SettingsTier.advanced)
        .toList(growable: false);
    final List<SettingsEntry> footerEntries = entries
        .where((SettingsEntry entry) => entry.tier == SettingsTier.footer)
        .toList(growable: false);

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
          _buildSearchField(context),
          const SizedBox(height: 16),
          if (searching)
            ..._buildSearchResults(context, matches)
          else ...[
            ..._buildGroupedTiles(context, basicEntries),
            // 高级设置、页脚「关于」都按一级卡片处理，间距与同组卡片一致（8）：
            // 4 会被上一张卡粘住，12/20 又和页面其它卡片对不上。
            const SizedBox(height: 8),
            _buildAdvancedSection(context, advancedEntries),
            if (footerEntries.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              _buildFooterTiles(context, footerEntries),
            ],
          ],
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  /// 顶部搜索框：输入即过滤，命中项跨「基础 / 高级」一起列出。
  Widget _buildSearchField(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final BorderSide border = BorderSide(color: colors.outlineVariant.withValues(alpha: 0.5));
    return TextField(
      key: const ValueKey('settings-search-field'),
      controller: _searchController,
      textInputAction: TextInputAction.search,
      onChanged: (String value) => setState(() => _query = value),
      decoration: InputDecoration(
        isDense: true,
        hintText: i18nOr('settings_search_hint', '搜索设置项'),
        hintStyle: AppTextStyles.t14.copyWith(color: colors.onSurfaceVariant.withValues(alpha: 0.8)),
        prefixIcon: Icon(Icons.search_rounded, size: 20, color: colors.onSurfaceVariant),
        suffixIcon: _query.isEmpty
            ? null
            : IconButton(
                key: const ValueKey('settings-search-clear'),
                tooltip: i18nOr('settings_search_clear', '清空'),
                onPressed: _clearSearch,
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
        filled: true,
        fillColor: colors.surfaceContainerLow,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: border),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: border),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.primary.withValues(alpha: 0.7)),
        ),
      ),
    );
  }

  /// 基础项：仍按原分组顺序渲染。
  List<Widget> _buildGroupedTiles(BuildContext context, List<SettingsEntry> entries) {
    final List<Widget> widgets = <Widget>[];
    for (final MapEntry<String, List<SettingsEntry>> group in groupSettingsEntries(entries)) {
      if (widgets.isNotEmpty) widgets.add(const SizedBox(height: 20));
      widgets.add(context.buildGroupTitle(group.key));
      widgets.add(
        context.buildModernCard(<Widget>[
          for (final SettingsEntry entry in group.value) _buildEntryTile(context, entry),
        ]),
      );
    }
    return widgets;
  }

  /// 高级分组：标题行可点击展开/收起，收起时只占一行。
  Widget _buildAdvancedSection(BuildContext context, List<SettingsEntry> entries) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          clipBehavior: Clip.antiAlias,
          color: theme.cardTheme.color ?? colors.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.5), width: 0.6),
          ),
          child: ListTile(
            key: const ValueKey('settings-advanced-toggle'),
            horizontalTitleGap: 10,
            minLeadingWidth: 0,
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            leading: Icon(Remix.equalizer_line, color: colors.primary, size: 22),
            title: Text(
              i18nOr('settings_advanced_group', '高级设置'),
              style: AppTextStyles.t15.copyWith(fontWeight: FontWeight.w600, color: colors.onSurface),
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                i18nOr(
                  'settings_advanced_group_desc',
                  '{count} 项内核、网络与显示配置',
                  args: <String, String>{'count': '${entries.length}'},
                ),
                style: AppTextStyles.t12.copyWith(color: colors.onSurfaceVariant),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            trailing: AnimatedRotation(
              turns: _advancedExpanded ? 0.5 : 0,
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              child: Icon(Icons.keyboard_arrow_down_rounded, color: colors.onSurfaceVariant, size: 22),
            ),
            onTap: _toggleAdvanced,
          ),
        ),
        if (_advancedExpanded) ...[
          const SizedBox(height: 10),
          // 层级靠两点表达：整体向右缩进，让子项不再与上方标题卡左右对齐；
          // 子项共用一张卡、内部用细分隔线，而不是各自一张独立卡片——后者和
          // 一级入口长得一模一样，看起来就没有上下级关系。
          Padding(
            padding: const EdgeInsets.only(left: 16),
            child: Material(
              clipBehavior: Clip.antiAlias,
              color: theme.cardTheme.color ?? colors.surfaceContainerLow,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.5), width: 0.6),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  for (int index = 0; index < entries.length; index++) ...<Widget>[
                    if (index > 0)
                      Divider(
                        height: 1,
                        thickness: 0.6,
                        indent: 56,
                        color: colors.outlineVariant.withValues(alpha: 0.45),
                      ),
                    _buildEntryTile(context, entries[index], dense: true),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// 搜索结果：命中项按原分组归位，基础与高级一起展示，不再折叠。
  List<Widget> _buildSearchResults(BuildContext context, List<SettingsEntry> matches) {
    if (matches.isEmpty) {
      final ThemeData theme = Theme.of(context);
      final ColorScheme colors = theme.colorScheme;
      return <Widget>[
        Padding(
          key: const ValueKey('settings-search-empty'),
          padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 16),
          child: Column(
            children: [
              Icon(Icons.search_off_rounded, size: 40, color: colors.onSurfaceVariant.withValues(alpha: 0.6)),
              const SizedBox(height: 12),
              Text(
                i18nOr('settings_search_empty', '没有匹配的设置项'),
                style: AppTextStyles.t15.copyWith(color: colors.onSurface),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                i18nOr('settings_search_empty_desc', '换个关键词试试，例如「弹幕」「代理」'),
                style: AppTextStyles.t12.copyWith(color: colors.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ];
    }

    final List<Widget> widgets = <Widget>[
      Padding(
        padding: const EdgeInsets.only(left: 4, top: 2, bottom: 10),
        child: Text(
          i18nOr('settings_search_matches', '匹配 {count} 项', args: <String, String>{'count': '${matches.length}'}),
          style: AppTextStyles.t12.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ),
    ];
    for (final MapEntry<String, List<SettingsEntry>> group in groupSettingsEntries(matches)) {
      if (widgets.length > 1) widgets.add(const SizedBox(height: 16));
      widgets.add(context.buildGroupTitle(group.key));
      widgets.add(
        context.buildModernCard(<Widget>[
          for (final SettingsEntry entry in group.value) _buildEntryTile(context, entry),
        ]),
      );
    }
    return widgets;
  }

  Widget _buildEntryTile(BuildContext context, SettingsEntry entry, {bool dense = false}) {
    return context.buildTile(
      key: ValueKey('settings-entry-${entry.id}'),
      icon: entry.icon,
      title: entry.title,
      subtitle: entry.subtitle,
      dense: dense,
      onTap: entry.onTap,
    );
  }

  /// 页脚入口（目前只有「关于」）：固定在「高级设置」之后，样式仍是一级入口的
  /// 卡片，位置本身说明它不属于上面任何分组。
  Widget _buildFooterTiles(BuildContext context, List<SettingsEntry> entries) {
    return context.buildModernCard(<Widget>[
      for (final SettingsEntry entry in entries) _buildEntryTile(context, entry),
    ]);
  }
}
