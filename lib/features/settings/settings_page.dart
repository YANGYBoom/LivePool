import 'dart:async';

import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/glass_nav_bar.dart';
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

/// 常用工具入口数据：我的页两列工具卡使用。
class _MyToolEntry {
  final IconData icon;
  final String title;
  final VoidCallback onTap;

  const _MyToolEntry({required this.icon, required this.title, required this.onTap});
}

/// 统一页面设计的「我的」页：沿用夜场布局骨架（大标题、身份卡、三列平台 bento、
/// 两列工具卡），配色随当前浅色 / 深色主题切换。
class _MyPageBody extends StatelessWidget {
  const _MyPageBody();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final bool isDark = theme.brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: colors.surface,
      body: Stack(
        children: <Widget>[
          // 顶部右侧一团很淡的主色氛围光，和首页的暗场灯光/浅色渐变呼应。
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
                      colors.primary.withValues(alpha: isDark ? 0.10 : 0.07),
                      colors.primary.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            bottom: false,
            child: ListView(
              key: const ValueKey('my-page'),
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
                      color: colors.onSurface,
                      letterSpacing: -0.5,
                    ),
                  ),
                ),
                const _MyIdentityCard(),
                const SizedBox(height: 24),
                _MySectionTitle(i18n('settings_platform_and_network')),
                const SizedBox(height: 10),
                _MyPlatformGroup(
                  children: <Widget>[
                    _MyPlatformRow(
                      icon: Remix.apps_2_fill,
                      title: i18n('platform_settings'),
                      subtitle: i18nOr('platform_settings_desc', '修改直播平台显示'),
                      onTap: () => Get.to(() => const PlatformSettingsPage()),
                    ),
                    _MyPlatformRow(
                      icon: Remix.layout_grid_fill,
                      title: i18nOr('platform_area_visibility', '直播平台分区管理'),
                      subtitle: i18nOr('platform_area_visibility_desc', '按平台分组，显隐指定分区'),
                      onTap: () => Get.to(() => const PlatformAreaVisibilityPage()),
                    ),
                    _MyPlatformRow(
                      icon: Remix.image_2_fill,
                      title: i18n('area_cover_mapping_title'),
                      subtitle: i18nOr('area_cover_mapping_subtitle', '为平台一键替换分区板块封面'),
                      onTap: () => Get.to(() => const AreaCoverMappingPage()),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                _MySectionTitle(i18n('my_tools')),
                const SizedBox(height: 10),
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
          ),
        ],
      ),
    );
  }
}

class _MySectionTitle extends StatelessWidget {
  const _MySectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: <Widget>[
          Container(
            width: 3,
            height: 14,
            decoration: BoxDecoration(color: colors.primary, borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                color: colors.onSurface,
                letterSpacing: 0.2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 「我的」身份卡：新版 App 图标 + Live/Pool 双色字标 + 三格数据。
class _MyIdentityCard extends StatelessWidget {
  const _MyIdentityCard();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final bool isDark = theme.brightness == Brightness.dark;
    final Color cardLow = colors.surfaceContainerLow;
    final Color gradientStart = Color.lerp(cardLow, colors.primary, isDark ? 0.18 : 0.12)!;
    final Color gradientMid = Color.lerp(cardLow, colors.primary, isDark ? 0.06 : 0.04)!;
    final String brandName = i18nOr('app_name', 'LivePool');
    final int brandSplit = brandName.length < 2 ? brandName.length : (brandName.length / 2).ceil();
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: colors.primary.withValues(alpha: 0.22), width: 0.8),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[gradientStart, gradientMid, colors.surface],
          stops: const <double>[0, 0.5, 1],
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: colors.primary.withValues(alpha: isDark ? 0.10 : 0.06),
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
                        colors.primary.withValues(alpha: isDark ? 0.18 : 0.12),
                        colors.primary.withValues(alpha: 0),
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
                          border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.5), width: 0.8),
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          boxShadow: <BoxShadow>[
                            BoxShadow(
                              color: colors.primary.withValues(alpha: isDark ? 0.18 : 0.10),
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
                                      style: TextStyle(color: colors.primary),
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
                  Container(height: 0.7, color: colors.outlineVariant.withValues(alpha: 0.6)),
                  const SizedBox(height: 8),
                  Row(
                    children: <Widget>[
                      _MyStat(
                        value: _countOf<FavoriteRoomController>(
                          (FavoriteRoomController c) => c.visibleFavoriteRooms.length,
                        ),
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

class _MyStat extends StatelessWidget {
  const _MyStat({required this.value, required this.label, required this.onTap});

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

/// 「平台与网络」入口：一张圆角卡片内三行紧凑入口，细线分隔。
class _MyPlatformGroup extends StatelessWidget {
  const _MyPlatformGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final bool isDark = theme.brightness == Brightness.dark;
    final Color dividerColor = colors.outlineVariant.withValues(alpha: isDark ? 0.5 : 0.65);
    return Material(
      clipBehavior: Clip.antiAlias,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: isDark ? 0.55 : 0.8), width: 0.8),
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
                color: dividerColor,
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _MyPlatformRow extends StatelessWidget {
  const _MyPlatformRow({required this.icon, required this.title, required this.subtitle, required this.onTap});

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final bool isDark = theme.brightness == Brightness.dark;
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
                color: colors.primary.withValues(alpha: isDark ? 0.12 : 0.10),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, size: 18, color: colors.primary),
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

/// 常用工具：两列卡片；奇数项时最后一项占满整行，避免孤零零半格。
class _MyToolGrid extends StatelessWidget {
  const _MyToolGrid({required this.entries});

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
            Expanded(child: _MyToolCard(entry: first)),
            if (hasSecond) ...<Widget>[
              const SizedBox(width: 10),
              Expanded(child: _MyToolCard(entry: entries[i + 1])),
            ],
          ],
        ),
      );
    }
    return Column(mainAxisSize: MainAxisSize.min, children: rows);
  }
}

class _MyToolCard extends StatelessWidget {
  const _MyToolCard({required this.entry});

  final _MyToolEntry entry;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final bool isDark = theme.brightness == Brightness.dark;
    return Material(
      clipBehavior: Clip.antiAlias,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(17),
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: isDark ? 0.55 : 0.8), width: 0.8),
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
                  color: colors.primary.withValues(alpha: isDark ? 0.13 : 0.10),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(entry.icon, size: 18, color: colors.primary),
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
                    color: colors.onSurface,
                    height: 1.25,
                  ),
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: colors.onSurfaceVariant.withValues(alpha: 0.55),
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
  Widget build(BuildContext context) => const _MyPageBody();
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
