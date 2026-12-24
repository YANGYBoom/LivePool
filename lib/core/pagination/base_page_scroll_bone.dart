import 'dart:async';

import 'package:livepool/core/index.dart';
import 'package:livepool/core/pagination/base_controller.dart';
import 'package:livepool/core/platform/platform_utils.dart';

abstract class BasePageScrollAndStateBone<T> extends BaseController {
  final ScrollController _ownedScrollController = createLivePoolScrollController();
  ScrollController? _boundScrollController;

  /// Scroll position used by paging buttons and visibility flags.
  ///
  /// A tabbed view can bind one dedicated controller for its active tab. This
  /// keeps every PageView child on a unique ScrollController while preserving
  /// the shared paging actions.
  ScrollController get scrollController => _boundScrollController ?? _ownedScrollController;
  final EasyRefreshController easyRefreshController = EasyRefreshController(
    controlFinishRefresh: true,
    controlFinishLoad: true,
  );

  int currentPage = 1;
  final pageSize = 20.obs;
  final canLoadMore = false.obs;
  final list = <T>[].obs;
  final totalCount = Rxn<int>();

  final showBackToTop = false.obs;
  final showBackToBottom = false.obs;

  /// 移动端滚动到接近底部时自动请求下一页。
  ///
  /// EasyRefresh 的 onLoad 只在「已经到底还继续往上拖出越界」时才触发，触屏上
  /// 很多时候根本拉不出越界，用户看到的就是列表到底了也没有更多内容。真正该
  /// 判断的是滚动位置：距底部不足 [autoLoadMoreTriggerExtent] 就该预取，这样
  /// 用户在滑到底之前数据已经到了。桌面端有自己的翻页栏，不走这条路径。
  bool autoLoadMoreOnScroll = false;
  static const double autoLoadMoreTriggerExtent = 600;

  /// 一次到底后最多连补几页，避免平台永远报 hasMore 时把请求打成死循环。
  static const int _maxAutoLoadChain = 4;
  bool _autoLoadInFlight = false;
  int _autoLoadChain = 0;

  bool? _lastIsDesktop;
  bool? _pendingIsDesktop;
  int _layoutVersion = 0;
  Timer? _layoutRefreshTimer;

  BasePageScrollAndStateBone() {
    // Controllers are created from an already mounted route, so Get.width is
    // available here.  Establishing the initial paging mode before the first
    // frame prevents BasePageView from starting a second network refresh from
    // inside build while the controller's initial request is still running.
    final initialIsDesktop = Get.width > 680 && !PlatformUtils.isMobile;
    _lastIsDesktop = initialIsDesktop;
    pageSize.value = initialIsDesktop && Get.isRegistered<SettingsService>()
        ? SettingsService.to.page.defaultPageSize.v
        : 20;
    _ownedScrollController.addListener(_scrollListener);
    // Content changes the scroll extent without a scroll event; re-evaluate
    // the jump buttons once the new list has been laid out.
    ever<List<T>>(
      list,
      (_) => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (isClosed) return;
        _syncScrollFlags();
        // 首屏可能撑不满一屏，用户没有可滚动的空间也就没有滚动事件；
        // 列表变化后补一次判断，才能把视口填满。
        _maybeAutoLoadMore();
      }),
    );
  }

  void bindActiveScrollController(ScrollController? externalController) {
    if (isClosed) return;
    final previous = scrollController;
    if (identical(previous, externalController) ||
        (externalController == null && identical(previous, _ownedScrollController))) {
      return;
    }
    previous.removeListener(_scrollListener);
    _boundScrollController = externalController;
    scrollController.addListener(_scrollListener);
    _syncScrollFlags();
  }

  /// Async pagers expose their current operation, including connectivity and
  /// re-paging, so layout commits cannot change its dimensions mid-response.
  /// Synchronous local projections have no operation to await.
  Future<void>? get activePageOperation => null;

  void checkAndNotifyLayoutChange(bool isDesktop) {
    if (isClosed || (_pendingIsDesktop ?? _lastIsDesktop) == isDesktop) return;
    final version = ++_layoutVersion;
    _layoutRefreshTimer?.cancel();
    _pendingIsDesktop = isDesktop == _lastIsDesktop ? null : isDesktop;
    if (_pendingIsDesktop == null) return;

    // Keep the existing breakpoint debounce, but defer the state transition
    // itself as well as the refresh. Crossing back cancels the whole intent.
    _layoutRefreshTimer = Timer(const Duration(milliseconds: 120), () => unawaited(_commitLayout(version)));
  }

  Future<void> _commitLayout(int version) async {
    while (!isClosed && version == _layoutVersion) {
      final active = activePageOperation;
      if (active == null) break;
      await active;
    }
    if (isClosed || version != _layoutVersion) return;
    final isDesktop = _pendingIsDesktop;
    if (isDesktop == null) return;
    _pendingIsDesktop = null;
    final previousSize = pageSize.value;
    _lastIsDesktop = isDesktop;

    if (isDesktop) {
      pageSize.value = SettingsService.to.page.defaultPageSize.v;
      final int currentFirstItemIndex = (currentPage - 1) * previousSize;
      currentPage = (currentFirstItemIndex ~/ pageSize.value) + 1;
    } else {
      pageSize.value = 20;
      currentPage = 1;
    }

    await refreshData();
  }

  bool get usesDesktopPagination => _lastIsDesktop ?? Get.width > 680 && !PlatformUtils.isMobile;

  void _scrollListener() {
    _syncScrollFlags();
  }

  void _syncScrollFlags() {
    if (!scrollController.hasClients) {
      // Empty and error states have no scroll view: nothing to jump through.
      if (showBackToTop.value) showBackToTop.value = false;
      if (showBackToBottom.value) showBackToBottom.value = false;
      return;
    }
    final offset = scrollController.offset;
    final position = scrollController.position;
    final maxScroll = position.maxScrollExtent;

    if (offset > 400 && !showBackToTop.value) {
      showBackToTop.value = true;
    } else if (offset <= 400 && showBackToTop.value) {
      showBackToTop.value = false;
    }

    if (position.atEdge && offset > 0) {
      showBackToBottom.value = false;
    } else {
      if (maxScroll - offset > 400) {
        if (!showBackToBottom.value) showBackToBottom.value = true;
      } else {
        if (showBackToBottom.value) showBackToBottom.value = false;
      }
    }

    _maybeAutoLoadMore();
  }

  /// 距底部 [autoLoadMoreTriggerExtent] 以内就预取下一页。
  void _maybeAutoLoadMore() {
    if (!autoLoadMoreOnScroll || _autoLoadInFlight || loadding.value || usesDesktopPagination) return;
    if (!canLoadMore.value || !scrollController.hasClients) return;
    if (scrollController.position.extentAfter > autoLoadMoreTriggerExtent) {
      // 离开底部后重新计数：下次滑到底又能连补几页。
      _autoLoadChain = 0;
      return;
    }
    if (_autoLoadChain >= _maxAutoLoadChain) return;
    unawaited(_runAutoLoadMore());
  }

  Future<void> _runAutoLoadMore() async {
    // 进入 await 之前再确认一次，滚动事件与列表刷新可能同时到这里。
    if (_autoLoadInFlight || loadding.value || !autoLoadMoreOnScroll || !canLoadMore.value) return;
    if (usesDesktopPagination || !scrollController.hasClients) return;
    if (scrollController.position.extentAfter > autoLoadMoreTriggerExtent) return;
    if (_autoLoadChain >= _maxAutoLoadChain) return;

    _autoLoadInFlight = true;
    final int before = list.length;
    bool failed = false;
    try {
      await loadMoreData();
    } catch (_) {
      // 失败由控制器的错误状态与重试入口承接，滚动路径不另发提示。
      failed = true;
    } finally {
      _autoLoadInFlight = false;
    }
    if (isClosed) return;
    if (failed || pageError.value) {
      // 请求失败不代表源已经到底：保持「还有更多」，让错误条和重试入口生效。
      return;
    }
    if (list.length == before) {
      // 这一页没有新增房间：源已经到底，或在重复返回同一批数据。
      // 这时要把「还有更多」收起来，否则列表底部只会留一块空白，
      // 既不加载也不再往下滑，看起来就像卡住了。
      _autoLoadChain = _maxAutoLoadChain;
      canLoadMore.value = false;
      return;
    }
    _autoLoadChain++;
    // 新一页由 ever(list) 的 post-frame 回调继续判断，避免在布局中途追加。
  }

  @override
  void onClose() {
    _layoutVersion++;
    _pendingIsDesktop = null;
    _layoutRefreshTimer?.cancel();
    scrollController.removeListener(_scrollListener);
    _boundScrollController = null;
    _ownedScrollController.dispose();
    easyRefreshController.dispose();
    super.onClose();
  }

  void scrollToTopImmediate() {
    if (scrollController.hasClients) {
      scrollController.jumpTo(0);
    }
  }

  void finishRefreshControllers(IndicatorResult result) {
    if (usesDesktopPagination) return;
    easyRefreshController.finishRefresh(
      result == IndicatorResult.fail ? IndicatorResult.fail : IndicatorResult.success,
    );
    easyRefreshController.finishLoad(result);
  }

  void scrollToBottom() {
    if (!scrollController.hasClients) return;
    final distance = (scrollController.position.maxScrollExtent - scrollController.offset).abs();
    scrollController.animateTo(
      scrollController.position.maxScrollExtent,
      duration: _scrollAnimationDuration(distance),
      curve: Curves.easeOutCubic,
    );
  }

  void scrollToTopOrRefresh() {
    if (!scrollController.hasClients) return;
    if (scrollController.offset > 0) {
      scrollController.animateTo(
        0,
        duration: _scrollAnimationDuration(scrollController.offset),
        curve: Curves.easeOutCubic,
      );
    } else {
      if (_lastIsDesktop ?? Get.width > 680 && !PlatformUtils.isMobile) {
        refreshData();
      } else {
        easyRefreshController.callRefresh();
      }
    }
  }

  Duration _scrollAnimationDuration(double distance) {
    return Duration(milliseconds: (180 + distance / 8).round().clamp(220, 520));
  }

  Future<void> loadMoreData() async {
    if (loadding.value) return;
    if (usesDesktopPagination) {
      await goToPage(currentPage + 1);
    } else {
      currentPage++;
      await loadData();
    }
  }

  /// 用户手动改每页数量后写回全局默认(hive 持久化)。
  ///
  /// 不写回的话,下次进入页面时构造函数读取的仍是旧默认值(20),
  /// 用户选择的 80 就丢了。
  void persistUserPageSize(int? size) {
    if (size == null || size < 1) return;
    if (Get.isRegistered<SettingsService>()) {
      SettingsService.to.page.defaultPageSize.v = size;
    }
  }

  Future<void> loadData();

  /// Default retry retains the legacy refresh behavior. Native-cursor pagers
  /// can resume the failed action without restarting already consumed pages.
  Future<void> retryData() => refreshData();
  String get retryActionLabel => i18n('retry');
  bool get showInlineError => false;
  String? get pageNotice => null;
  Future<void> refreshData();
  Future<void> goToPage(int page);
  void setPageSize(int? newSize);
}
