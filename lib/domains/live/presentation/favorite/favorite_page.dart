import 'dart:async';

import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/presentation/tags/live_tag.dart';
import 'package:livepool/domains/live/presentation/favorite/room_grid_view.dart';
import 'package:livepool/core/widgets/common_appbar_actions.dart';
import 'package:livepool/domains/live/presentation/tags/tag_management_controller.dart';
import 'package:livepool/domains/live/presentation/favorite/favorite_controller.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_dropdown_selector.dart';
import 'package:livepool/core/consts/app_consts.dart';

@visibleForTesting
void selectFavoriteEmptyStateDestination(RxInt selectedHomeIndex) {
  selectedHomeIndex.value = HomeMenu.popular.index;
}

class FavoritePage extends StatefulWidget {
  const FavoritePage({super.key});

  @override
  State<FavoritePage> createState() => _FavoritePageState();
}

class _FavoritePageState extends State<FavoritePage> {
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  bool _showSearch = false;

  FavoriteController get controller => Get.find<FavoriteController>();

  @override
  void initState() {
    super.initState();
    // 进入关注页时在当前快照上后台刷新：不清空已有内容、不显示进度条，
    // 用户主动下拉刷新时才展示刷新进度。
    unawaited(controller.refreshOnPageVisible());
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _openSearch() {
    setState(() => _showSearch = true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _searchFocus.requestFocus());
  }

  void _closeSearch() {
    _searchController.clear();
    controller.searchKeyword.value = '';
    setState(() => _showSearch = false);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraint) {
        return Obx(() {
          bool showAction = Get.width <= 680;
          final availableSitesList = controller.availableFavoriteSites;
          final siteKey = ValueKey(availableSitesList.map((e) => e.id).join('|'));

          return Scaffold(
            appBar: AppBar(
              centerTitle: false,
              automaticallyImplyLeading: Navigator.of(context).canPop(),
              actions: [
                Obx(() {
                  final isList = SettingsService.to.app.favoriteRoomViewMode.v == 'list';
                  return IconButton(
                    key: const ValueKey('favorite-view-mode-toggle'),
                    tooltip: isList ? i18n('favorite_view_grid') : i18n('favorite_view_list'),
                    onPressed: () => SettingsService.to.app.toggleFavoriteRoomViewMode(),
                    icon: Icon(
                      isList ? Icons.grid_view_rounded : Icons.view_list_rounded,
                      size: 22,
                    ),
                  );
                }),
                IconButton(
                  key: const ValueKey('favorite-local-search-toggle'),
                  tooltip: i18n('favorite_search_hint'),
                  onPressed: () => _showSearch ? _closeSearch() : _openSearch(),
                  icon: Icon(_showSearch ? Icons.close_rounded : Remix.search_line, size: 22),
                ),
                if (showAction && !_showSearch) const CommonAppBarActions(showSearch: false),
              ],
              title: Text(i18n('favorites_title')),
              bottom: _showSearch
                  ? PreferredSize(
                      preferredSize: const Size.fromHeight(60),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                        child: TextField(
                          key: const ValueKey('favorite-local-search-field'),
                          controller: _searchController,
                          focusNode: _searchFocus,
                          onChanged: (value) {
                            controller.searchKeyword.value = value;
                            setState(() {}); // 刷新清除按钮的显示
                          },
                          decoration: InputDecoration(
                            hintText: i18n('favorite_search_hint'),
                            prefixIcon: const Icon(Icons.search_rounded, size: 20),
                            suffixIcon: _searchController.text.isEmpty
                                ? null
                                : IconButton(
                                    key: const ValueKey('favorite-local-search-clear'),
                                    tooltip: MaterialLocalizations.of(context).deleteButtonTooltip,
                                    onPressed: () {
                                      _searchController.clear();
                                      controller.searchKeyword.value = '';
                                      _searchFocus.requestFocus();
                                    },
                                    icon: const Icon(Icons.close_rounded, size: 18),
                                  ),
                            filled: true,
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                      ),
                    )
                  : null,
            ),
            body: _FavoriteSiteTabs(key: siteKey, controller: controller, availableSitesList: availableSitesList),
          );
        });
      },
    );
  }
}

@visibleForTesting
int resolveFavoriteSiteIndex({required List<String> siteIds, required String selectedSiteId, required int fallback}) {
  if (siteIds.isEmpty) return 0;
  final selectedIndex = siteIds.indexOf(selectedSiteId);
  return selectedIndex >= 0 ? selectedIndex : fallback.clamp(0, siteIds.length - 1).toInt();
}

/// Owns one stable site [TabController] across reactive data publications.
///
/// It also preserves the selected site by id when the configured platform
/// order changes, instead of resetting the visual controller to index zero
/// while the data controller still points at an older numeric index.
class _FavoriteSiteTabs extends StatefulWidget {
  const _FavoriteSiteTabs({super.key, required this.controller, required this.availableSitesList});

  final FavoriteController controller;
  final List<Site> availableSitesList;

  @override
  State<_FavoriteSiteTabs> createState() => _FavoriteSiteTabsState();
}

class _FavoriteSiteTabsState extends State<_FavoriteSiteTabs> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final Map<String, ScrollController> _siteScrollControllers = {};

  ScrollController _scrollControllerFor(String siteId) =>
      _siteScrollControllers.putIfAbsent(siteId, () => createLivePoolScrollController());

  @override
  void initState() {
    super.initState();
    final initialIndex = resolveFavoriteSiteIndex(
      siteIds: widget.availableSitesList.map((site) => site.id).toList(growable: false),
      selectedSiteId: widget.controller.selectedPlatformId,
      fallback: widget.controller.tabSiteIndex.value,
    );
    _tabController = TabController(
      length: widget.availableSitesList.length,
      initialIndex: initialIndex,
      vsync: this,
      animationDuration: livePoolTabTransitionDuration,
    )..addListener(_handleTabChanged);
    widget.controller.bindActiveScrollController(_scrollControllerFor(widget.availableSitesList[initialIndex].id));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.controller.selectSiteIndex(initialIndex);
    });
  }

  void _handleTabChanged() {
    final tabController = _tabController;
    if (tabController.indexIsChanging) return;
    final animationValue = tabController.animation?.value ?? tabController.index.toDouble();
    if ((animationValue - tabController.index).abs() > 0.001) return;
    final controller = widget.controller;
    if (tabController.index < 0 || tabController.index >= widget.availableSitesList.length) return;
    controller.bindActiveScrollController(_scrollControllerFor(widget.availableSitesList[tabController.index].id));
    controller.selectSiteIndex(tabController.index);
  }

  @override
  void dispose() {
    _tabController.removeListener(_handleTabChanged);
    _tabController.dispose();
    widget.controller.bindActiveScrollController(null);
    for (final controller in _siteScrollControllers.values) {
      controller.dispose();
    }
    _siteScrollControllers.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final availableSitesList = widget.availableSitesList;
    return Column(
      children: [
        PlatformDropdownSelector(sites: availableSitesList, controller: _tabController),
        FavoriteTagStrip(
          tags: controller.visibleTags,
          selectedTagId: controller.selectedTagId,
          allLabel: i18n('recorder_tab_all'),
          onSelected: controller.changeSelectedTag,
        ),
        Expanded(
          child: BasePageView<FavoriteController, LiveRoom>(
            controller: controller,
            enableRefresh: true,
            enableLoadMore: true,
            wrapMobileRefresh: false,
            preserveContentWhenEmpty: true,
            showScrollToTopBtn: SettingsService.to.page.showScrollToTopBtn.v,
            showPageSizeSelector: SettingsService.to.page.showPageSizeSelector.v,
            pageSizeOptions: SettingsService.to.page.pageSizeOptions,
            contentBuilder: (context, list, _) {
              final activeSiteIndex = controller.tabSiteIndex.value;
              return TabBarView(
                controller: _tabController,
                physics: const LivePoolBoundedScrollPhysics(),
                children: availableSitesList.asMap().entries.map((entry) {
                  final site = entry.value;
                  return Builder(
                    key: ValueKey('favorite_site_${site.id}'),
                    builder: (context) {
                      // PageView mounts only the active/nearby pages. Defer
                      // platform filtering and ScrollController allocation to
                      // that point rather than doing both for every platform
                      // on each reactive rebuild.
                      final isCurrentSite = entry.key == activeSiteIndex;
                      final pageList = isCurrentSite ? list : controller.filteredSyncedRoomsForSite(site.id);
                      return RoomGridView(
                        siteId: site.id,
                        scrollController: _scrollControllerFor(site.id),
                        displayList: pageList,
                        groupByLiveStatus: true,
                        emptyBuilder: (context) => _FavoriteEmptyState(controller: controller, siteId: site.id),
                      );
                    },
                  );
                }).toList(),
              );
            },
          ),
        ),
      ],
    );
  }
}

class FavoriteTagStrip extends StatelessWidget {
  const FavoriteTagStrip({
    super.key,
    required this.tags,
    required this.selectedTagId,
    required this.allLabel,
    required this.onSelected,
    this.labelStyle,
  });

  final RxList<LiveTag> tags;
  final RxString selectedTagId;
  final String allLabel;
  final ValueChanged<String> onSelected;
  final TextStyle? labelStyle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Obx(() {
      // Read both reactive values before entering ListView.builder. Its lazy
      // itemBuilder runs outside GetX's dependency collector, which previously
      // to a custom tag.
      final visibleTags = tags.toList(growable: false);
      final activeTagId = selectedTagId.value;
      if (visibleTags.isEmpty) return const SizedBox.shrink();
      final effectiveLabelStyle = DefaultTextStyle.of(context).style.merge(labelStyle ?? AppTextStyles.t12);
      final textScaler = MediaQuery.textScalerOf(context);
      final textDirection = Directionality.of(context);
      var tallestLabel = 0.0;
      for (final label in <String>[allLabel, ...visibleTags.map((tag) => tag.name)]) {
        final painter = TextPainter(
          text: TextSpan(text: label, style: effectiveLabelStyle),
          textScaler: textScaler,
          textDirection: textDirection,
          maxLines: 1,
        )..layout();
        if (painter.height > tallestLabel) tallestLabel = painter.height;
      }
      // ChoiceChip owns a 48 px touch target. The list padding adds another
      // 12 px, while scaled label text may require more than the default chip
      // height. Derive the rail height instead of clipping either contract.
      final scaledStripHeight = tallestLabel + 28;
      final stripHeight = scaledStripHeight < 60 ? 60.0 : scaledStripHeight;
      return SizedBox(
        key: const ValueKey('favorite_tag_strip'),
        height: stripHeight,
        width: double.infinity,
        child: ListView.builder(
          scrollDirection: Axis.horizontal,
          physics: const LivePoolBoundedScrollPhysics(),
          clipBehavior: Clip.hardEdge,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          itemCount: visibleTags.length + 1,
          itemBuilder: (context, index) {
            final isAll = index == 0;
            final tag = isAll ? null : visibleTags[index - 1];
            final tagId = tag?.id ?? TagManagementController.allTagKey;
            final isSelected = activeTagId == tagId;
            return Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                key: ValueKey('favorite_tag_$tagId'),
                showCheckmark: false,
                label: Text(
                  tag?.name ?? allLabel,
                  maxLines: 1,
                  style: effectiveLabelStyle.copyWith(
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                    color: isSelected ? theme.colorScheme.onPrimaryContainer : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                selected: isSelected,
                selectedColor: theme.colorScheme.primaryContainer,
                backgroundColor: theme.colorScheme.surfaceContainerLow,
                shape: const StadiumBorder(),
                side: BorderSide.none,
                onSelected: (_) => onSelected(tagId),
              ),
            );
          },
        ),
      );
    });
  }
}

class _FavoriteEmptyState extends StatelessWidget {
  const _FavoriteEmptyState({required this.controller, required this.siteId});

  final FavoriteController controller;
  final String siteId;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final totalForSite = controller.favoriteCountForSite(siteId);
      final globalTotal = controller.favoriteCountForSite(Sites.allSite);

      if (globalTotal == 0) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppStatusView(
              type: AppStatusType.empty,
              icon: Remix.heart_3_fill,
              title: i18n('empty_favorite_online_title'),
              subtitle: i18n('empty_favorite_online_subtitle'),
              buttonText: i18n('retry'),
              onButtonPressed: controller.refreshData,
            ),
            TextButton.icon(
              key: const ValueKey('favorite-empty-discover'),
              onPressed: () => selectFavoriteEmptyStateDestination(controller.tabBottomIndex),
              icon: const Icon(Icons.explore_outlined),
              label: Text(i18n('favorite_discover_action')),
            ),
          ],
        );
      }

      final subtitleKey = totalForSite == 0 ? 'favorite_empty_platform_subtitle' : 'favorite_empty_filter_subtitle';
      final subtitle = i18n(subtitleKey).replaceAll('{count}', totalForSite.toString());

      return AppStatusView(
        type: AppStatusType.empty,
        icon: Remix.heart_3_fill,
        title: i18n('favorite_empty_online_title'),
        subtitle: subtitle,
        buttonText: i18n('retry'),
        onButtonPressed: controller.refreshData,
      );
    });
  }
}
