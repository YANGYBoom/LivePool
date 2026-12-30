import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/consts/app_consts.dart';
import 'package:livepool/core/platform/glass_nav_bar.dart';
import 'package:livepool/core/player/presentation/popup_route_tracker.dart';
import 'package:livepool/features/browser/browser_controller.dart';
import 'package:livepool/features/home/home_bottom_nav.dart';

/// 手机端首页外壳。
///
/// 鸿蒙上底栏交给原生 ArkTS（`uiMaterial.ImmersiveMaterial` 沉浸光感悬浮胶囊），
/// Flutter 只渲染页面主体，并给底栏留出让位高度；其它平台仍用 Material 的
/// [NavigationBar]，行为保持不变。
class HomeMobileView extends StatefulWidget {
  final Widget body;
  final int index;
  final void Function(int) onDestinationSelected;

  const HomeMobileView({super.key, required this.body, required this.index, required this.onDestinationSelected});

  @override
  State<HomeMobileView> createState() => _HomeMobileViewState();
}

class _HomeMobileViewState extends State<HomeMobileView> {
  /// 下推给原生底栏的栏目顺序 → [HomeMenu.index]，用于把点击换算回真实页签。
  List<int> _realIndexes = const <int>[];

  bool _visible = true;

  /// 是否已经把「当前应有的显隐」推给过原生。
  ///
  /// 只在值变化时下推是不够的：首页壳被重建（横竖屏切换、页面被系统重新创建）
  /// 后，`_visible` 回到默认 true，而原生侧可能还停在隐藏状态；这时值没变化，
  /// 就再也不会推 true，底栏会一直消失到下一次进出直播间。首帧无条件推一次。
  bool _synced = false;
  bool _customBarActive = false;
  Worker? _popupWorker;
  Worker? _browserWorker;

  @override
  void initState() {
    super.initState();
    if (GlassNavBar.isSupported) {
      GlassNavBar.onSelected = _onNativeSelected;
      // 原生侧的栏目清单是上一条 payload 的去重缓存，壳重建后必须重推。
      GlassNavBar.resetCache();
      HomeRouteCoverage.covered.addListener(_syncVisibility);
      _popupWorker = ever(PopupRouteTracker.openPopups, (_) => _syncVisibility());
      _browserWorker = ever(BrowserController.isShowingWebsite, (_) => _syncVisibility());
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncVisibility());
    }
  }

  @override
  void dispose() {
    if (GlassNavBar.isSupported) {
      HomeRouteCoverage.covered.removeListener(_syncVisibility);
      _popupWorker?.dispose();
      _browserWorker?.dispose();
      GlassNavBar.onSelected = null;
      GlassNavBar.setVisible(false);
    }
    super.dispose();
  }

  void _syncVisibility() {
    if (!mounted || !GlassNavBar.isSupported) return;
    // The native ArkTS bar floats above Flutter routes and cannot be covered by
    // Dialog/BottomSheet overlays. Hide it for every popup route, then restore
    // it when the final nested popup closes.
    final bool visible =
        !_customBarActive &&
        shouldShowHomeGlassNavBar(
          homeCovered: HomeRouteCoverage.covered.value,
          openPopupCount: PopupRouteTracker.openPopups.value,
          browserShowingWebsite: BrowserController.isShowingWebsite.value,
        );
    if (visible == _visible && _synced) return;
    _visible = visible;
    _synced = true;
    GlassNavBar.setVisible(visible);
  }

  void _onNativeSelected(int virtualIndex) {
    if (virtualIndex < 0 || virtualIndex >= _realIndexes.length) return;
    widget.onDestinationSelected(_realIndexes[virtualIndex]);
  }

  String _labelOf(HomeMenu menu) {
    switch (menu) {
      case HomeMenu.favorites:
        return i18n('favorites_title');
      case HomeMenu.popular:
        return i18n('nav_home');
      case HomeMenu.areas:
        return i18n('areas_title');
      case HomeMenu.record:
        return i18n('record_center');
      case HomeMenu.settings:
        return i18n('nav_my');
      case HomeMenu.browser:
        return i18n('browser_title');
    }
  }

  IconData? _iconOf(HomeMenu menu, {required bool selected}) {
    switch (menu) {
      case HomeMenu.favorites:
        return selected ? Remix.heart_3_fill : Remix.heart_3_line;
      case HomeMenu.popular:
        return selected ? Remix.home_5_fill : Remix.home_5_line;
      case HomeMenu.areas:
        return selected ? Remix.apps_2_fill : Remix.apps_2_line;
      case HomeMenu.record:
        return selected ? Remix.download_2_fill : Remix.download_2_line;
      case HomeMenu.settings:
        return selected ? Remix.user_3_fill : Remix.user_3_line;
      case HomeMenu.browser:
        return selected ? Remix.compass_3_fill : Remix.compass_3_line;
    }
  }

  /// 按当前栏目配置生成 Flutter 自绘底栏的条目与真实页签映射。
  ({List<HomeNavEntry> entries, List<int> realIndexes}) _collectNavEntries() {
    final List<HomeNavEntry> entries = <HomeNavEntry>[];
    final List<int> realIndexes = <int>[];
    for (String id in HomeMenu.mobileIds(SettingsService.to.app.savedMenuIds.v)) {
      final menu = HomeMenu.fromId(id);
      if (menu == null) continue;
      realIndexes.add(menu.index);
      entries.add(
        HomeNavEntry(
          key: menu.id,
          icon: _iconOf(menu, selected: false)!,
          selectedIcon: _iconOf(menu, selected: true)!,
          label: _labelOf(menu),
        ),
      );
    }
    return (entries: entries, realIndexes: realIndexes);
  }

  /// 非经典样式时悬浮在页面主体之上的 Flutter 底栏（三种样式由 [HomeBottomNavBar] 绘制）。
  /// 夜场放映厅设计下，底栏保持「经典」时改用夜场 dock；其它样式照用户选择。
  HomeBottomNavStyle? _resolveHomeBarStyle() {
    final theme = SettingsService.to.theme;
    if (theme.isNightHall && theme.resolvedBottomNavStyle == AppConsts.defaultBottomNavStyleKey) {
      return HomeBottomNavStyle.nightDock;
    }
    return homeBottomNavStyleFromKey(theme.resolvedBottomNavStyle);
  }

  Widget _buildCustomBar(HomeBottomNavStyle style) {
    return Obx(() {
      final ({List<HomeNavEntry> entries, List<int> realIndexes}) data = _collectNavEntries();
      if (data.entries.length <= 1) return const SizedBox.shrink();
      int selected = data.realIndexes.indexOf(widget.index);
      if (selected == -1) selected = 0;
      final bool multiViewEnabled = SettingsService.to.app.enableMultiView.v;
      return Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        child: HomeBottomNavBar(
          style: style,
          entries: data.entries,
          selectedIndex: selected,
          bottomInset: MediaQuery.paddingOf(context).bottom,
          onSelected: (int virtualIndex) {
            if (virtualIndex >= 0 && virtualIndex < data.realIndexes.length) {
              widget.onDestinationSelected(data.realIndexes[virtualIndex]);
            }
          },
          onMultiview: multiViewEnabled ? () => AppNavigator.toMultiview() : null,
        ),
      );
    });
  }

  Widget _buildMaterialBar() {
    return Obx(() {
      final List<NavigationDestination> destinations = [];
      final List<int> virtualToRealMap = [];
      final activeMenuIds = HomeMenu.mobileIds(SettingsService.to.app.savedMenuIds.v);
      for (String id in activeMenuIds) {
        final menu = HomeMenu.fromId(id);
        if (menu != null) {
          virtualToRealMap.add(menu.index);
          switch (menu) {
            case HomeMenu.favorites:
              destinations.add(
                NavigationDestination(
                  icon: const Icon(Remix.heart_3_line),
                  selectedIcon: const Icon(Remix.heart_3_fill),
                  label: _labelOf(menu),
                ),
              );
              break;
            case HomeMenu.popular:
              destinations.add(
                NavigationDestination(
                  icon: const Icon(Remix.home_5_line),
                  selectedIcon: const Icon(Remix.home_5_fill),
                  label: _labelOf(menu),
                ),
              );
              break;
            case HomeMenu.areas:
              destinations.add(
                NavigationDestination(
                  icon: const Icon(Remix.apps_2_line),
                  selectedIcon: const Icon(Remix.apps_2_fill),
                  label: _labelOf(menu),
                ),
              );
              break;
            case HomeMenu.record:
              destinations.add(
                NavigationDestination(
                  icon: const Icon(Remix.download_2_line),
                  selectedIcon: const Icon(Remix.download_2_fill),
                  label: _labelOf(menu),
                ),
              );
              break;
            case HomeMenu.settings:
              destinations.add(
                NavigationDestination(
                  icon: const Icon(Remix.user_3_line),
                  selectedIcon: const Icon(Remix.user_3_fill),
                  label: _labelOf(menu),
                ),
              );
              break;
            case HomeMenu.browser:
              destinations.add(
                NavigationDestination(
                  icon: const Icon(Remix.compass_3_line),
                  selectedIcon: const Icon(Remix.compass_3_fill),
                  label: _labelOf(menu),
                ),
              );
              break;
          }
        }
      }
      if (destinations.length <= 1) return const SizedBox.shrink();
      int activeSelectedIndex = virtualToRealMap.indexOf(widget.index);
      if (activeSelectedIndex == -1) {
        activeSelectedIndex = 0;
      }
      // 底栏高度是固定的 80dp，栏目标签在 2x 字号下会顶出可视区；这里把
      // 放大量收到 1.3x（正文页仍然跟随系统字号），和原生玻璃底栏的表现对齐。
      return MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: NavigationBar(
          destinations: destinations,
          selectedIndex: activeSelectedIndex,
          onDestinationSelected: (int virtualIndex) {
            if (virtualIndex < virtualToRealMap.length) {
              widget.onDestinationSelected(virtualToRealMap[virtualIndex]);
            }
          },
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!GlassNavBar.isSupported) {
      return Obx(() {
        final HomeBottomNavStyle? customStyle = _resolveHomeBarStyle();
        if (customStyle != null) {
          return Scaffold(body: Stack(children: <Widget>[widget.body, _buildCustomBar(customStyle)]));
        }
        return Scaffold(bottomNavigationBar: _buildMaterialBar(), body: widget.body);
      });
    }

    return Obx(() {
      final HomeBottomNavStyle? customStyle = _resolveHomeBarStyle();
      if (customStyle != null) {
        _customBarActive = true;
        _synced = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) GlassNavBar.setVisible(false);
        });
        return Scaffold(body: Stack(children: <Widget>[widget.body, _buildCustomBar(customStyle)]));
      }
      if (_customBarActive) {
        _customBarActive = false;
        _synced = false;
        WidgetsBinding.instance.addPostFrameCallback((_) => _syncVisibility());
      }

      final List<GlassNavItem> items = <GlassNavItem>[];
      final List<int> realIndexes = <int>[];
      for (String id in HomeMenu.mobileIds(SettingsService.to.app.savedMenuIds.v)) {
        final menu = HomeMenu.fromId(id);
        if (menu == null) continue;
        realIndexes.add(menu.index);
        items.add(GlassNavItem(key: menu.id, label: _labelOf(menu)));
      }
      _realIndexes = realIndexes;

      int selected = realIndexes.indexOf(widget.index);
      if (selected == -1) selected = 0;

      final bool visible = _visible && items.length > 1;
      final ColorScheme colors = Theme.of(context).colorScheme;
      final bool dark = Theme.of(context).brightness == Brightness.dark;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        GlassNavBar.configure(
          items: items,
          selectedIndex: selected,
          visible: visible,
          isDarkTheme: dark,
          primaryColor: colors.primary,
          barSurfaceColor: dark ? colors.surfaceContainer.withValues(alpha: 0.92) : colors.surface.withValues(alpha: 0.94),
          barIdleColor: colors.onSurfaceVariant.withValues(alpha: 0.82),
          barOutlineColor: colors.outlineVariant.withValues(alpha: dark ? 0.22 : 0.5),
          viewportWidth: MediaQuery.sizeOf(context).width,
        );
      });

      // 不做整体让位：内容要能滚到胶囊底下，玻璃才有东西可折射。
      // 各列表自己在末尾多留 GlassNavBar.contentInset，最后一行不会被压住。
      return Scaffold(body: widget.body);
    });
  }
}
