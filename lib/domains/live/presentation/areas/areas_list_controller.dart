import 'dart:async';

import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/data/area_visibility_store.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_resolver.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_validator.dart';
import 'package:livepool/domains/live/presentation/areas/area_display_config.dart';
import 'package:livepool/domains/live/presentation/areas/area_pic_mapper.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';

class AreasListController extends ServerAllPageController<LiveArea> {
  final Site site;
  final tabIndex = 0.obs;

  final categories = <AppLiveCategory>[].obs;

  /// The catalogue exactly as the server returned it, without the visibility
  /// filter applied.
  ///
  /// The filter is a local projection of this list, so a change in the
  /// visibility settings can be applied without another network request. It
  /// also keeps a failed refresh from resurrecting the hidden areas: the
  /// projection is re-applied to the cached catalogue, never to the stale
  /// unfiltered one.
  ///
  /// The snapshot owns its child lists. The published categories are rewritten
  /// in place while paging, and the raw catalogue must stay complete: a
  /// truncated snapshot would silently drop every area beyond the first page
  /// the next time the settings change.
  final List<AppLiveCategory> _rawCategories = <AppLiveCategory>[];

  /// The areas of every published category, keyed by category id.
  final Map<String, List<LiveArea>> _serverRawBackup = {};

  /// The identity of the category the user is currently on.
  ///
  /// Filtering can drop categories and shift every following index, so the
  /// selected category is tracked by identity and remapped afterwards.
  String? _selectedCategoryId;

  List<LiveArea> _flattenRawAllData = [];

  /// Whether this platform's directory renders as one flat grid.
  ///
  /// The flag is decided by the catalogue the server just returned rather than
  /// by the previous one: the "a single top-level category flattens by itself"
  /// rule can only be evaluated against fresh data.
  late bool _flatten = isFlatAreaSite(site.id);

  bool get isFlatten => _flatten;

  /// 切到该平台时校验板块封面：坏图自动换成精选映射里的同类图片。
  Future<void> validateCovers() async {
    final areas = categories.expand((category) => category.children).toList();
    if (areas.isEmpty) return;
    final changed = await AreaCoverValidator.sanitize(areas);
    if (!changed || isClosed) return;
    // 封面是对象内部字段，刷新一次才能让网格重绘。
    categories.refresh();
    list.refresh();
  }

  @override
  bool get showInlineError => site.id == Sites.ccSite;

  @override
  Future<void> refreshData() {
    // 用户主动刷新分区目录时，让之前取不到封面的分区重新试一次兜底封面。
    AreaCoverResolver.instance.clearFailures();
    return super.refreshData();
  }

  @override
  int get localItemCount => _getCurrentTabAllChildren().length;

  AreasListController(this.site);

  @override
  void onInit() {
    super.onInit();
    // 管理页改完显隐后分区页要立刻跟上：先本地重算，不等网络。
    AreaVisibilityStore.instance.revision.addListener(_onVisibilityChanged);
  }

  @override
  void onClose() {
    AreaVisibilityStore.instance.revision.removeListener(_onVisibilityChanged);
    super.onClose();
  }

  /// Applies the current visibility settings to the cached catalogue.
  ///
  /// This runs entirely locally: the areas page must reflect the settings
  /// immediately, even when the device is offline or the platform catalogue
  /// request would fail.
  void _onVisibilityChanged() {
    if (isClosed) return;
    _applyVisibility();
    // The catalogue itself may have changed on the server since the last
    // request. Refresh in the background, but keep the local projection as
    // the visible truth until the new catalogue arrives.
    unawaited(refreshData());
  }

  /// Re-projects the cached catalogue through the visibility filter.
  ///
  /// The visible rows are re-sliced from the projection, so the grid updates
  /// without a network request.
  void _applyVisibility() {
    if (isClosed || _rawCategories.isEmpty) return;
    final Set<String> hidden = AreaVisibilityStore.instance.hiddenFor(site.id);
    _publishCategories(_project(_rawCategories, hidden));
  }

  /// Projects the raw catalogue through the visibility settings.
  ///
  /// The published categories never share a child list with the raw
  /// catalogue: the paging code rewrites the published list in place, and the
  /// raw catalogue has to stay complete for the next projection.
  List<AppLiveCategory> _project(List<AppLiveCategory> raw, Set<String> hidden) {
    final List<AppLiveCategory> visible = filterHiddenAreas(raw, hidden);
    return <AppLiveCategory>[
      for (final AppLiveCategory category in visible)
        AppLiveCategory(id: category.id, name: category.name, children: List<LiveArea>.of(category.children)),
    ];
  }

  /// Takes an independent copy of a catalogue.
  ///
  /// The copy is what the raw catalogue keeps: paging rewrites the published
  /// child lists in place, so the snapshot must not share them.
  static List<AppLiveCategory> _snapshot(List<AppLiveCategory> categories) => <AppLiveCategory>[
        for (final AppLiveCategory category in categories)
          AppLiveCategory(id: category.id, name: category.name, children: List<LiveArea>.of(category.children)),
      ];

  /// Publishes a projected catalogue and re-aligns the selected category.
  void _publishCategories(List<AppLiveCategory> projected) {
    if (isClosed) return;
    final String? previousId = _currentCategoryId();
    final List<AppLiveCategory> next = dropEmptyCategories(projected);
    categories.assignAll(next);
    _alignSelectedCategory(previousId);
    // 隐藏分区可能让目录只剩一个栏目，此时扁平化更合适，判断依据是投影后的
    // 目录，和首次拉取时保持一致。
    _flatten = shouldFlattenCategories(site.id, next);
    _rebuildProjection();
    // The active category may have shrunk or vanished; re-slice the visible
    // rows so the grid matches the new projection right away.
    currentPage = 1;
    processLocalPaging(finishRefresh: false);
  }

  /// The identity of the category that is currently selected.
  String? _currentCategoryId() {
    if (_selectedCategoryId != null) return _selectedCategoryId;
    final int index = tabIndex.value;
    if (index < 0 || index >= categories.length) return null;
    return categories[index].id;
  }

  /// Remaps the selected category after the catalogue changed.
  ///
  /// A category can disappear when its areas are all hidden, which shifts
  /// every following index. The selection follows the category identity and
  /// falls back to the first entry when it is gone.
  void _alignSelectedCategory(String? previousId) {
    if (categories.isEmpty) {
      tabIndex.value = 0;
      _selectedCategoryId = null;
      return;
    }
    int index = 0;
    if (previousId != null) {
      final int found = categories.indexWhere((category) => category.id == previousId);
      if (found >= 0) index = found;
    }
    tabIndex.value = index;
    _selectedCategoryId = categories[index].id;
  }

  @override
  Future<List<LiveArea>> fetchAllServerData() async {
    if (isClosed) return [];
    var result = await site.liveSite.getCategores(1, 1000);
    if (isClosed) return [];
    // Read the latest selection after the request; a tab click while loading
    // belongs to the user, not to the request's earlier snapshot.
    final String? selectedId = _currentCategoryId();
    var channels = result.map((e) => AppLiveCategory.fromLiveCategory(e)).toList();
    AreaPicMapper.updateAreaListMaps(channels);

    // 平台目录会变（新分区冒出来、旧分区消失）：如果这个平台是「关闭所有」
    // 状态，先把新出现的分区补进隐藏列表，只有用户手动打开过的才放行。
    await AreaVisibilityStore.instance.reconcile(site.id, <String>[
      for (final AppLiveCategory category in channels)
        for (final LiveArea area in category.children)
          if (area.identityKey != null) area.identityKey!,
    ]);
    if (isClosed) return [];

    // 原始目录先整体缓存，显隐过滤只作用于投影层：设置一变就能本地重算，
    // 不需要再发一次网络请求，也不会因为请求失败把隐藏的分区放回来。
    // 快照自带子列表副本：分页会就地改写已发布栏目的子列表，原始目录必须完整。
    _rawCategories
      ..clear()
      ..addAll(_snapshot(channels));

    // 用户在「直播平台分区管理」里隐藏的分区不参与展示：过滤放在目录装配阶段，
    // 扁平化和分页都基于过滤后的结果，不会出现空标签或残留位置。
    final Set<String> hiddenAreas = AreaVisibilityStore.instance.hiddenFor(site.id);
    final List<AppLiveCategory> published = dropEmptyCategories(_project(_rawCategories, hiddenAreas));
    categories.assignAll(published);

    // 扁平化与否按过滤后的目录判断：分区被全部隐藏后只剩一个栏目时，
    // 展开成一张网格比留一个只有一栏的 tab 更合适。
    _flatten = shouldFlattenCategories(site.id, published);

    // A refreshed taxonomy may remove or reorder a parent (for example CC's
    // four legacy tabs becoming live categories plus official entry points).
    // Keep identity where possible; an obsolete index must not hide valid rows.
    _alignSelectedCategory(selectedId);

    return _rebuildProjection();
  }

  /// Recomputes the flat list and the per-category cache from the published
  /// catalogue and returns the rows of the active category.
  List<LiveArea> _rebuildProjection() {
    if (isClosed) return [];
    if (_flatten) {
      _flattenRawAllData = flattenCategories(categories);
      return _flattenRawAllData;
    }
    _serverRawBackup.clear();
    for (final AppLiveCategory cat in categories) {
      _serverRawBackup[cat.id] = List<LiveArea>.of(cat.children);
    }
    return _getCurrentTabAllChildren();
  }

  List<LiveArea> _getCurrentTabAllChildren() {
    if (isFlatten) {
      return _flattenRawAllData;
    }
    int activeIndex = tabIndex.value;
    if (activeIndex >= categories.length || categories.isEmpty) {
      return [];
    }
    final catId = categories[activeIndex].id;
    return _serverRawBackup[catId] ?? [];
  }

  /// Switches a category from the catalogue already returned by the server.
  ///
  /// Re-entering [loadData] for every settled horizontal swipe needlessly
  /// passed through the asynchronous loading pipeline and published extra
  /// reactive frames. Category contents are local at this point, so update the
  /// active slice synchronously and keep the finger-to-page transition linear.
  void selectCategory(int index) {
    if (isClosed || isFlatten || index < 0 || index >= categories.length || tabIndex.value == index) return;
    tabIndex.value = index;
    _selectedCategoryId = categories[index].id;
    currentPage = 1;
    processLocalPaging(finishRefresh: !hasActiveLoad);
  }

  @override
  void processLocalPaging({bool finishRefresh = true}) {
    if (isClosed) return;
    // Selecting cached rows is not completion of a pending server snapshot.
    void finish(IndicatorResult result) {
      if (finishRefresh) finishRefreshControllers(result);
    }

    if (isFlatten) {
      final allItems = _flattenRawAllData;
      totalCount.value = allItems.length;

      if (allItems.isEmpty) {
        list.clear();
        canLoadMore.value = false;
        pageEmpty.value = true;
        finish(IndicatorResult.noMore);
        return;
      }

      if (usesDesktopPagination) {
        int startIndex = (currentPage - 1) * pageSize.value;
        if (startIndex >= allItems.length) {
          currentPage = 1;
          startIndex = 0;
        }

        int endIndex = startIndex + pageSize.value;
        if (endIndex > allItems.length) endIndex = allItems.length;

        final newData = allItems.sublist(startIndex, endIndex);
        list.assignAll(newData);
        canLoadMore.value = endIndex < allItems.length;
        pageEmpty.value = list.isEmpty;
        finish(canLoadMore.value ? IndicatorResult.success : IndicatorResult.noMore);
        if (currentPage == 1) {
          scrollToTopImmediate();
        }
      } else {
        list.assignAll(allItems);
        canLoadMore.value = false;
        pageEmpty.value = list.isEmpty;
        finish(IndicatorResult.noMore);
      }
      return;
    }

    int activeIndex = tabIndex.value;
    if (categories.isEmpty || activeIndex >= categories.length) {
      list.clear();
      canLoadMore.value = false;
      pageEmpty.value = true;
      finish(IndicatorResult.noMore);
      return;
    }

    final currentCategory = categories[activeIndex];
    final allItems = _getCurrentTabAllChildren();
    totalCount.value = allItems.length;

    if (allItems.isEmpty) {
      list.clear();
      canLoadMore.value = false;
      pageEmpty.value = true;
      if (usesDesktopPagination && currentCategory.children.isNotEmpty) {
        currentCategory.children.clear();
        categories.refresh();
      }
      finish(IndicatorResult.noMore);
      return;
    }

    if (usesDesktopPagination) {
      int startIndex = (currentPage - 1) * pageSize.value;
      if (startIndex >= allItems.length) {
        currentPage = 1;
        startIndex = 0;
      }

      int endIndex = startIndex + pageSize.value;
      if (endIndex > allItems.length) endIndex = allItems.length;

      final newData = allItems.sublist(startIndex, endIndex);
      list.assignAll(newData);
      // This is an owned plain List, not RxList: the vendored assignAll
      // extension appends to plain lists instead of replacing their contents.
      currentCategory.children
        ..clear()
        ..addAll(newData);
      canLoadMore.value = endIndex < allItems.length;
      pageEmpty.value = list.isEmpty;
      if (currentPage == 1) {
        scrollToTopImmediate();
      }
      finish(canLoadMore.value ? IndicatorResult.success : IndicatorResult.noMore);
      categories.refresh();
    } else {
      list.assignAll(allItems);
      canLoadMore.value = false;
      pageEmpty.value = list.isEmpty;
      finish(IndicatorResult.noMore);
    }
  }
}

