import 'dart:async';

import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/glass_nav_bar.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/data/history_controller.dart';
import 'package:livepool/domains/live/presentation/history/history_page.dart';
import 'package:livepool/features/settings/settings_catalog.dart';
import 'package:livepool/features/settings/widgets/angel_plugin_unlock_trigger.dart';

/// 统一页面设计的「我的」页：身份卡保持现版本样式，下面依次是全局搜索、
/// 3×2 分类标签和当前分类的设置列表。
class _MyPageBody extends StatefulWidget {
  const _MyPageBody();

  @override
  State<_MyPageBody> createState() => _MyPageBodyState();
}

class _MyPageBodyState extends State<_MyPageBody> {
  /// 记住上次停留的分类，下次打开「我的」直接回到这里。
  static const String categoryPrefKey = 'mySettingsCategory';

  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  String _query = '';
  SettingsCategoryId _selectedCategory = SettingsCategoryId.playback;

  @override
  void initState() {
    super.initState();
    final String? stored = HivePrefUtil.getString(categoryPrefKey);
    if (stored != null) {
      for (final SettingsCategoryId id in SettingsCategoryId.values) {
        if (id.name == stored) {
          _selectedCategory = id;
          break;
        }
      }
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _selectCategory(SettingsCategoryId id) {
    if (id == _selectedCategory) return;
    setState(() => _selectedCategory = id);
    unawaited(HivePrefUtil.setString(categoryPrefKey, id.name));
    if (_scrollController.hasClients) {
      _scrollController.animateTo(0, duration: const Duration(milliseconds: 180), curve: Curves.easeOutCubic);
    }
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() => _query = '');
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final bool isDark = theme.brightness == Brightness.dark;
    final List<SettingsCategory> categories = buildSettingsCategories();
    final List<SettingsEntry> entries = buildSettingsCatalog();
    final bool searching = _query.trim().isNotEmpty;
    final SettingsCategory selectedCategory = categories.firstWhere(
      (SettingsCategory category) => category.id == _selectedCategory,
      orElse: () => categories.first,
    );
    final List<SettingsEntry> selectedEntries = entries
        .where((SettingsEntry entry) => entry.category == selectedCategory.id)
        .toList(growable: false);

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
              controller: _scrollController,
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
                const SizedBox(height: 14),
                _buildSearchField(context),
                const SizedBox(height: 12),
                if (searching)
                  ..._buildSearchResults(context, categories, entries)
                else ...[
                  _buildCategoryTabs(context, categories),
                  const SizedBox(height: 12),
                  _CategorySectionHeader(category: selectedCategory, count: selectedEntries.length),
                  const SizedBox(height: 8),
                  _MyEntryList(entries: selectedEntries),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 全局搜索：输入即过滤，跨全部分类展示命中条目，并标注所属分类。
  Widget _buildSearchField(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final BorderSide border = BorderSide(color: colors.outlineVariant.withValues(alpha: 0.62));
    return TextField(
      key: const ValueKey('my-search-field'),
      controller: _searchController,
      textInputAction: TextInputAction.search,
      onChanged: (String value) => setState(() => _query = value),
      decoration: InputDecoration(
        isDense: true,
        hintText: i18nOr('my_search_hint', '搜索功能与设置，如「定时」「刷新率」'),
        hintStyle: AppTextStyles.t13.copyWith(color: colors.onSurfaceVariant.withValues(alpha: 0.8)),
        prefixIcon: Icon(Icons.search_rounded, size: 19, color: colors.onSurfaceVariant),
        suffixIcon: _query.isEmpty
            ? null
            : IconButton(
                key: const ValueKey('my-search-clear'),
                tooltip: i18nOr('settings_search_clear', '清空'),
                onPressed: _clearSearch,
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
        filled: true,
        fillColor: colors.surfaceContainerLow,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: border),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: border),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: BorderSide(color: colors.primary.withValues(alpha: 0.75)),
        ),
      ),
    );
  }

  /// 六个分类 3×2 平铺，全部一眼可见；选中项用主色填充。
  Widget _buildCategoryTabs(BuildContext context, List<SettingsCategory> categories) {
    final List<Widget> rows = <Widget>[];
    for (int start = 0; start < categories.length; start += 3) {
      if (rows.isNotEmpty) rows.add(const SizedBox(height: 7));
      final List<SettingsCategory> rowItems = categories.skip(start).take(3).toList(growable: false);
      rows.add(
        Row(
          children: <Widget>[
            for (int i = 0; i < rowItems.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(width: 7),
              Expanded(
                child: _CategoryTab(
                  key: ValueKey('my-category-${rowItems[i].id.name}'),
                  title: rowItems[i].title,
                  selected: rowItems[i].id == _selectedCategory,
                  onTap: () => _selectCategory(rowItems[i].id),
                ),
              ),
            ],
          ],
        ),
      );
    }
    return Column(mainAxisSize: MainAxisSize.min, children: rows);
  }

  /// 搜索结果：按分类归位，基础与高级一起展示，不再折叠。
  List<Widget> _buildSearchResults(
    BuildContext context,
    List<SettingsCategory> categories,
    List<SettingsEntry> entries,
  ) {
    final List<SettingsEntry> matches = entries
        .where((SettingsEntry entry) => entry.matches(_query))
        .toList(growable: false);
    if (matches.isEmpty) {
      final ColorScheme colors = Theme.of(context).colorScheme;
      return <Widget>[
        Padding(
          key: const ValueKey('my-search-empty'),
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
    for (final SettingsCategory category in categories) {
      final List<SettingsEntry> group = matches
          .where((SettingsEntry entry) => entry.category == category.id)
          .toList(growable: false);
      if (group.isEmpty) continue;
      if (widgets.length > 1) widgets.add(const SizedBox(height: 16));
      widgets.add(context.buildGroupTitle(category.title));
      widgets.add(_MyEntryList(entries: group));
    }
    return widgets;
  }
}

/// 分类标签（3×2 网格里的一格）。
class _CategoryTab extends StatelessWidget {
  const _CategoryTab({super.key, required this.title, required this.selected, required this.onTap});

  final String title;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Material(
      clipBehavior: Clip.antiAlias,
      color: selected ? colors.primary : colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(11),
        side: BorderSide(color: selected ? colors.primary : colors.outlineVariant.withValues(alpha: 0.62), width: 0.9),
      ),
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 38,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  title,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: selected ? colors.onPrimary : colors.onSurfaceVariant,
                    height: 1.1,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 当前分类的说明行：主色竖条 + 分类名 + 一句说明 + 条数。
class _CategorySectionHeader extends StatelessWidget {
  const _CategorySectionHeader({required this.category, required this.count});

  final SettingsCategory category;
  final int count;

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
          const SizedBox(width: 7),
          Flexible(
            flex: 4,
            child: Text(
              category.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
                color: colors.onSurface,
                letterSpacing: 0.1,
              ),
            ),
          ),
          const SizedBox(width: 7),
          Flexible(
            flex: 6,
            child: Text(
              category.description,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, color: colors.onSurfaceVariant.withValues(alpha: 0.9)),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            i18nOr('my_count_items', '{count} 项', args: <String, String>{'count': '$count'}),
            style: TextStyle(fontSize: 10.5, color: colors.onSurfaceVariant.withValues(alpha: 0.9)),
          ),
        ],
      ),
    );
  }
}

/// 一组入口：一张圆角卡片，内部细线分隔。
class _MyEntryList extends StatelessWidget {
  const _MyEntryList({required this.entries});

  final List<SettingsEntry> entries;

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
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: isDark ? 0.55 : 0.8), width: 0.9),
      ),
      child: Column(
        children: <Widget>[
          for (int i = 0; i < entries.length; i++) ...<Widget>[
            if (i > 0) Divider(height: 1, thickness: 0.7, indent: 56, endIndent: 12, color: dividerColor),
            _MyEntryRow(entry: entries[i]),
          ],
        ],
      ),
    );
  }
}

class _MyEntryRow extends StatelessWidget {
  const _MyEntryRow({required this.entry});

  final SettingsEntry entry;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final bool isDark = theme.brightness == Brightness.dark;
    return InkWell(
      key: ValueKey('my-entry-${entry.id}'),
      onTap: entry.onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
        child: Row(
          children: <Widget>[
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: colors.primary.withValues(alpha: isDark ? 0.14 : 0.10),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(entry.icon, size: 17, color: colors.primary),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    entry.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: colors.onSurface, height: 1.2),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    entry.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: colors.onSurfaceVariant.withValues(alpha: 0.9),
                      height: 1.2,
                    ),
                  ),
                ],
              ),
            ),
            if (entry.value != null) ...<Widget>[
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 82),
                child: Obx(() {
                  final String text = entry.value!();
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: isDark ? 0.16 : 0.10),
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: colors.primary),
                    ),
                  );
                }),
              ),
            ],
            const SizedBox(width: 3),
            Icon(Icons.chevron_right_rounded, size: 18, color: colors.onSurfaceVariant.withValues(alpha: 0.55)),
          ],
        ),
      ),
    );
  }
}

/// 「我的」身份卡：新版 App 图标 + Live/Pool 双色字标 + 三格数据。
///
/// 样式与现版本保持一致：大圆角渐变卡、64 图标、三格大数字。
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

/// 个人中心入口；设置已按分类合并进本页。
class MyPage extends StatelessWidget {
  const MyPage({super.key});

  @override
  Widget build(BuildContext context) => const _MyPageBody();
}

/// 兼容旧路由 `/settings`：与「我的」页同一套内容。
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) => const MyPage();
}
