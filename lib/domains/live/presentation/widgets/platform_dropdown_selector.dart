import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_tab.dart';

/// Visible platform filters with a searchable picker for long lists.
///
/// The strip owns its 16 px content gutter. Most call sites drop it straight
/// into a column or an AppBar bottom, with no wrapper of their own, so the
/// gutter has to live here. A caller that also insets it horizontally will
/// double the gutter and push the first chip to 32 px - see the alignment test
/// in `areas_page_alignment_test.dart`.
class PlatformDropdownSelector extends StatefulWidget {
  const PlatformDropdownSelector({
    super.key,
    required this.sites,
    required this.controller,
    this.allSites,
  });

  final List<Site> sites;
  final TabController controller;

  /// Optional full catalogue for the "更多平台" group. Defaults to
  /// [Sites.supportSites], which already applies platform/plugin gating.
  final List<Site>? allSites;

  /// Horizontal inset applied by the tab strip itself.
  ///
  /// A page that already insets its content must not inset this widget again.
  static const double contentInset = 16;

  static double heightFor(BuildContext context) =>
      (MediaQuery.textScalerOf(context).scale(14) * 1.4 + 24).clamp(52.0, double.infinity);

  @override
  State<PlatformDropdownSelector> createState() => _PlatformDropdownSelectorState();
}

class _PlatformDropdownSelectorState extends State<PlatformDropdownSelector> {
  /// 选中「更多平台」里的新平台后，父页面会因 hotAreasList 变化重建并换一组
  /// sites / TabController。放在静态字段里，即使父级用 ValueKey 重建了本组件
  /// （关注页、收藏分区页），新实例也能接住这次切换。
  static String? _pendingSelectionId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _consumePendingSelection());
  }

  @override
  void didUpdateWidget(covariant PlatformDropdownSelector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sites != widget.sites || oldWidget.controller != widget.controller) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _consumePendingSelection());
    }
  }

  void _consumePendingSelection() {
    if (!mounted) return;
    final String? siteId = _pendingSelectionId;
    if (siteId == null) return;
    final int index = widget.sites.indexWhere((Site site) => site.id == siteId);
    if (index < 0 || index >= widget.controller.length) return;
    _pendingSelectionId = null;
    widget.controller.animateTo(index, curve: Curves.easeOutCubic);
  }

  List<Site> _moreSites() {
    final Set<String> enabledIds = widget.sites.map((Site site) => site.id).toSet();
    final Iterable<Site> catalogue = widget.allSites ?? Sites.supportSites;
    return <Site>[
      for (final Site site in catalogue)
        if (!enabledIds.contains(site.id)) site,
    ];
  }

  Future<void> _openPicker() async {
    final List<Site> moreSites = _moreSites();
    final String selectedId = widget.controller.index >= 0 && widget.controller.index < widget.sites.length
        ? widget.sites[widget.controller.index].id
        : '';
    final Site? picked = await showModalBottomSheet<Site>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext context) => _PlatformPickerSheet(
        enabledSites: widget.sites,
        moreSites: moreSites,
        selectedId: selectedId,
      ),
    );
    if (!mounted || picked == null) return;
    final int existingIndex = widget.sites.indexWhere((Site site) => site.id == picked.id);
    if (existingIndex >= 0) {
      if (existingIndex < widget.controller.length) {
        widget.controller.animateTo(existingIndex, curve: Curves.easeOutCubic);
      }
      return;
    }
    if (!Get.isRegistered<FavoriteRoomController>()) return;
    _pendingSelectionId = picked.id;
    // 在「更多平台」里选中即启用，加入平台栏并切到该平台。
    FavoriteRoomController.to.setPlatformShown(picked.id, shown: true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _consumePendingSelection());
  }

  @override
  Widget build(BuildContext context) {
    final List<Site> sites = widget.sites;
    final TabController controller = widget.controller;
    if (sites.isEmpty || controller.length == 0) return const SizedBox.shrink();
    final ColorScheme colors = Theme.of(context).colorScheme;
    final bool nightHall = SettingsService.to.theme.isNightHall;
    final double height = PlatformDropdownSelector.heightFor(context);
    return AnimatedBuilder(
      animation: controller,
      builder: (BuildContext context, _) => SizedBox(
        height: height,
        child: Row(
          children: [
            Expanded(
              child: ScrollableTabBar(
                controller: controller,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                padding: const EdgeInsets.symmetric(horizontal: PlatformDropdownSelector.contentInset),
                labelPadding: EdgeInsets.zero,
                indicator: const BoxDecoration(),
                indicatorPadding: EdgeInsets.zero,
                dividerHeight: 0,
                dividerColor: Colors.transparent,
                // The tab's default InkWell overlay is rectangular. The chip
                // below owns the selected background, so forwarding the
                // overlay would briefly render a second square selection while
                // a pointer is pressed or a tab animation is settling.
                overlayColor: ScrollableTabBar.noSelectionOverlay,
                splashFactory: ScrollableTabBar.noSelectionSplash,
                tabs: List.generate(sites.length, (int index) {
                  final bool selected = index == controller.index;
                  if (nightHall) {
                    // 夜场放映厅：细下划线平台页签，选中项池青短线 + 亮色文字。
                    return Tab(
                      height: height,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 20),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                PlatformLogo(site: sites[index], size: 18),
                                const SizedBox(width: 7),
                                Text(
                                  sites[index].name,
                                  style: const TextStyle(fontSize: 14, height: 1.4).copyWith(
                                    color: selected ? colors.onSurface : colors.onSurfaceVariant,
                                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              height: 2.5,
                              width: selected ? 22 : 0,
                              decoration: BoxDecoration(
                                color: colors.primary,
                                borderRadius: BorderRadius.circular(2),
                                boxShadow: selected
                                    ? <BoxShadow>[BoxShadow(color: colors.primary.withValues(alpha: 0.75), blurRadius: 8)]
                                    : null,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                  return Tab(
                    height: height,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: selected ? colors.primaryContainer : colors.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PlatformLogo(site: sites[index], size: 18),
                            const SizedBox(width: 7),
                            Text(
                              sites[index].name,
                              style: const TextStyle(fontSize: 14, height: 1.4).copyWith(
                                color: selected ? colors.onPrimaryContainer : colors.onSurfaceVariant,
                                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ),
            IconButton(
              key: const ValueKey('platform-picker'),
              tooltip: i18nOr('platform_picker_search_tooltip', '搜索或选择平台'),
              onPressed: _openPicker,
              // 恢复之前的筛选/调节图标，避免和页面右上角的搜索图标重复。
              icon: const Icon(Icons.tune_rounded, size: 20),
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}

class _PlatformPickerSheet extends StatefulWidget {
  const _PlatformPickerSheet({
    required this.enabledSites,
    required this.moreSites,
    required this.selectedId,
  });

  final List<Site> enabledSites;
  final List<Site> moreSites;
  final String selectedId;

  @override
  State<_PlatformPickerSheet> createState() => _PlatformPickerSheetState();
}

class _PlatformPickerSheetState extends State<_PlatformPickerSheet> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _matches(Site site, String query) {
    if (query.isEmpty) return true;
    return site.name.toLowerCase().contains(query) || site.id.toLowerCase().contains(query);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final String query = _query.trim().toLowerCase();
    final List<Site> enabled = widget.enabledSites.where((Site site) => _matches(site, query)).toList();
    final List<Site> more = widget.moreSites.where((Site site) => _matches(site, query)).toList();
    final double sheetHeight = (MediaQuery.sizeOf(context).height * 0.72).clamp(260.0, 640.0);

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Material(
        color: colors.surface,
        clipBehavior: Clip.antiAlias,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        child: SizedBox(
          height: sheetHeight,
          child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 4),
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: colors.onSurfaceVariant.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      i18nOr('platform_picker_title', '选择直播平台'),
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('platform-picker-close'),
                    tooltip: i18nOr('close', '关闭'),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: TextField(
                key: const ValueKey('platform-search-field'),
                controller: _searchController,
                // 不要自动拉起键盘：先让用户看清平台列表，只有主动点输入框才聚焦弹键盘。
                autofocus: false,
                textInputAction: TextInputAction.search,
                onChanged: (String value) => setState(() => _query = value),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: i18nOr('platform_search_hint', '搜索平台'),
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          key: const ValueKey('platform-search-clear'),
                          tooltip: i18nOr('clear', '清空'),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _query = '');
                          },
                          icon: const Icon(Icons.close_rounded, size: 18),
                        ),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.4)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.4)),
                  ),
                ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                key: const ValueKey('platform-picker-scroll'),
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                child: enabled.isEmpty && more.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: Center(
                          child: Text(
                            i18nOr('platform_search_empty', '没有匹配的平台'),
                            key: const ValueKey('platform-search-empty'),
                            style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
                          ),
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (enabled.isNotEmpty)
                            ..._buildSection(
                              context,
                              title: i18nOr('platform_enabled_group', '已启用'),
                              sites: enabled,
                              isMore: false,
                            ),
                          if (more.isNotEmpty)
                            ..._buildSection(
                              context,
                              title: i18nOr('platform_more_group', '更多平台'),
                              sites: more,
                              isMore: true,
                            ),
                        ],
                      ),
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }

  List<Widget> _buildSection(
    BuildContext context, {
    required String title,
    required List<Site> sites,
    required bool isMore,
  }) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
        child: Text(
          '$title (${sites.length})',
          key: ValueKey(isMore ? 'platform-more-header' : 'platform-enabled-header'),
          style: theme.textTheme.labelMedium?.copyWith(
            color: colors.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      for (final Site site in sites)
        ListTile(
          key: ValueKey('platform-option-${site.id}'),
          dense: true,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          leading: PlatformLogo(site: site, size: 28),
          title: Text(site.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: isMore
              ? Icon(Icons.add_circle_outline_rounded, size: 20, color: colors.onSurfaceVariant)
              : (site.id == widget.selectedId ? Icon(Icons.check_rounded, color: colors.primary) : null),
          onTap: () => Navigator.of(context).pop(site),
        ),
    ];
  }
}