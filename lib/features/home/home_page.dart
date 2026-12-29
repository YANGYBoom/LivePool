import 'dart:io';
import 'dart:async';
import 'dart:developer';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter/services.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/logging/core_log.dart';
import 'package:move_to_desktop/move_to_desktop.dart';
import 'package:livepool/core/consts/app_consts.dart';
import 'package:livepool/domains/live/presentation/areas/areas_page.dart';
import 'package:livepool/features/home/mobile_view.dart';
import 'package:livepool/features/home/tablet_view.dart';
import 'package:livepool/features/browser/browser_page.dart';
import 'package:livepool/features/settings/settings_page.dart';
import 'package:livepool/core/platform/initial_room_handoff.dart';
import 'package:livepool/core/platform/local_notification_service.dart';
import 'package:livepool/core/player/models/player_engine.dart';
import 'package:livepool/domains/live/presentation/popular/popular_page.dart';
import 'package:livepool/domains/live/presentation/favorite/favorite_page.dart';
import 'package:livepool/domains/recorder/presentation/pages/recorder/recorder_page.dart';
import 'package:livepool/domains/live/presentation/favorite/favorite_controller.dart';
import 'package:livepool/domains/live/domain/global_player_service.dart';
import 'package:livepool/domains/live/presentation/popular/popular_controller.dart';
import 'package:livepool/domains/live/presentation/areas/areas_controller.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.updateCheckDelay = const Duration(seconds: 2), this.initializePackageInfo});

  @visibleForTesting
  final Duration updateCheckDelay;

  @visibleForTesting
  final Future<void> Function()? initializePackageInfo;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  Timer? _resumeRefreshTimer;
  Timer? _updateCheckTimer;
  final List<Timer> _memoryProbeTimers = <Timer>[];
  final FavoriteController favoriteController = Get.find<FavoriteController>();
  late final VoidCallback _favoriteTabListener;
  Worker? _savedMenuWorker;
  StreamSubscription<LocalNotificationTap>? _notificationTapSubscription;
  DateTime? _backgroundedAt;

  int _selectedIndex = 0;
  bool _browserTabOpened = false;

  final Map<HomeMenu, Widget> _pageMap = const {
    HomeMenu.favorites: FavoritePage(),
    HomeMenu.popular: PopularPage(),
    HomeMenu.areas: AreasPage(),
    HomeMenu.record: RecorderPage(),
    // 保留旧 settings 标识与持久化索引，末位展示个人内容与工具入口。
    HomeMenu.settings: MyPage(),
    HomeMenu.browser: BrowserPage(embedded: true),
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncInitialIndex();
    unawaited(LocalNotificationService.initialize());
    _notificationTapSubscription = LocalNotificationService.taps.listen((tap) {
      unawaited(_openNotificationTap(tap));
    });

    WidgetsBinding.instance.addPostFrameCallback((timeStamp) async {
      if (Platform.isAndroid) {
        SystemChrome.setSystemUIOverlayStyle(
          SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Theme.of(context).navigationBarTheme.backgroundColor,
          ),
        );
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      }

      await LocalNotificationService.initialize();
      final launchTap = LocalNotificationService.takeLaunchTap();
      if (launchTap != null && mounted) {
        await _openNotificationTap(launchTap);
        return;
      }
      final initialRoom = InitialRoomHandoff.take();
      if (initialRoom != null && mounted) {
        // MyApp prepares the global manager asynchronously while leaving the
        // native decoder cold. Reusing that same initialization Future keeps a
        // command-line room from racing a second manager into existence.
        await _openLiveRoom(initialRoom);
      }
    });

    // Give the visible room snapshot first use of the network and build
    // isolate. The update check is low-priority background work and previously
    // competed with the cold-start room verification and image requests.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _updateCheckTimer = Timer(widget.updateCheckDelay, () {
        if (mounted) unawaited(_checkForStartupUpdate());
      });
    });

    _scheduleMemoryProbes();

    _favoriteTabListener = () {
      if (mounted) {
        setState(() => _selectedIndex = favoriteController.tabBottomIndex.value);
      }
    };
    favoriteController.tabBottomIndex.addListener(_favoriteTabListener);

    _savedMenuWorker = ever(SettingsService.to.app.savedMenuIds, (v) {
      if (!mounted) {
        return;
      }
      List<String> value = Get.width <= 680
          ? HomeMenu.mobileIds(List<String>.from(v as List))
          : List<String>.from(v as List);
      final bool isTablet = Get.width > 680;
      if (isTablet) {
        value = value.where((id) => id != HomeMenu.record.id).toList();
      }
      if (value.isEmpty) {
        setState(() {
          _selectedIndex = -1;
        });
        favoriteController.tabBottomIndex.value = -1;
        return;
      }
      final currentMenuId = _selectedIndex >= 0 && _selectedIndex < HomeMenu.values.length
          ? HomeMenu.values[_selectedIndex].id
          : null;
      if (currentMenuId == null || !value.contains(currentMenuId)) {
        final firstMenu = HomeMenu.fromId(value.first);
        if (firstMenu != null) {
          onDestinationSelected(firstMenu.index);
        }
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      // The desktop picture-in-picture window steals the main window's focus
      // when it is opened or clicked; the main window then reports paused/
      // hidden although the app never left the screen. Recording that as
      // "backgrounded" made returning to the main window fire the resume
      // refresh on every pip interaction.
      if (Get.isRegistered<GlobalPlayerService>() && GlobalPlayerService.instance.player.isInPip.value) {
        return;
      }
      _resumeRefreshTimer?.cancel();
      _backgroundedAt ??= DateTime.now();
      return;
    }
    if (state != AppLifecycleState.resumed) return;
    final backgroundedAt = _backgroundedAt;
    _backgroundedAt = null;
    if (backgroundedAt == null || DateTime.now().difference(backgroundedAt) < const Duration(seconds: 15)) return;

    if (_selectedIndex < 0 || _selectedIndex >= HomeMenu.values.length) return;
    final menu = HomeMenu.values[_selectedIndex];
    _resumeRefreshTimer?.cancel();
    _updateCheckTimer?.cancel();
    _resumeRefreshTimer = Timer(const Duration(milliseconds: 450), () {
      if (!mounted) return;
      if (menu == HomeMenu.popular && Get.isRegistered<PopularController>()) {
        unawaited(Get.find<PopularController>().refreshCurrentData());
      } else if (menu == HomeMenu.areas && Get.isRegistered<AreasController>()) {
        unawaited(Get.find<AreasController>().refreshCurrentData());
      }
    });
  }

  /// 首页基线内存探针（仅 debug）：冷启动后第 2/5/10 秒各打一条，记录进程
  /// RSS 与 Flutter 解码图缓存（容量/上限/未完成加载数）。用 `hilog | grep
  /// HomeMemory` 就能看出首页那几百 MB 是图片解码缓存还是别的东西，不用再
  /// 依赖真机上的 `--mem-smaps` 逐段采样。
  void _scheduleMemoryProbes() {
    if (!kDebugMode) return;
    for (final int seconds in const <int>[2, 5, 10]) {
      _memoryProbeTimers.add(
        Timer(Duration(seconds: seconds), () {
          if (!mounted) return;
          final cache = PaintingBinding.instance.imageCache;
          int toMb(int bytes) => bytes ~/ (1024 * 1024);
          final String message =
              'HomeMemory +${seconds}s rss=${toMb(ProcessInfo.currentRss)}MB '
              'imageCache=${toMb(cache.currentSizeBytes)}/${toMb(cache.maximumSizeBytes)}MB '
              'entries=${cache.currentSize}/${cache.maximumSize} live=${cache.liveImageCount}';
          CoreLog.d(message);
          debugPrint(message);
        }),
      );
    }
  }

  void _syncInitialIndex() {
    List<String> activeIds = Get.width <= 680
        ? HomeMenu.mobileIds(SettingsService.to.app.savedMenuIds.v)
        : SettingsService.to.app.savedMenuIds.v;
    final bool isTablet = Get.width > 680;
    if (isTablet) {
      activeIds = activeIds.where((id) => id != HomeMenu.record.id).toList();
    }
    if (activeIds.isNotEmpty) {
      // 冷启动固定落在热门；只有用户把热门入口隐藏了才退回列表第一项。
      final initialMenu = HomeMenu.fromId(
        activeIds.contains(HomeMenu.popular.id) ? HomeMenu.popular.id : activeIds.first,
      );
      if (initialMenu != null) {
        _selectedIndex = initialMenu.index;
        favoriteController.tabBottomIndex.value = initialMenu.index;
      }
    }
  }

  void handMoveRefresh() {
    // 再次点击关注底栏只在当前信息上后台刷新，不显示刷新进度条；
    // 用户下拉刷新时才展示进度条。
    if (favoriteController.loadding.value) return;
    unawaited(favoriteController.refreshOnPageVisible());
  }

  void onDestinationSelected(int index) {
    if (index == HomeMenu.browser.index) _browserTabOpened = true;
    if (index == _selectedIndex && index == HomeMenu.favorites.index) {
      handMoveRefresh();
      return;
    }
    if (mounted) {
      setState(() => _selectedIndex = index);
    }
    favoriteController.tabBottomIndex.value = index;
  }

  /// 启动时只准备版本信息，不再自动检查更新。
  ///
  /// 原来每次冷启动都会请求更新源、有新版本就弹窗，这个弹窗会盖住首页
  /// （刚进设置页时也会被挡）。现在改成只在「设置 → 检查更新」里主动触发。
  Future<void> _checkForStartupUpdate() async {
    try {
      await (widget.initializePackageInfo ?? VersionUtil.initPackageInfo)();
    } catch (error, stackTrace) {
      log('Version info init failed: $error', name: 'HomePage', error: error, stackTrace: stackTrace);
    }
  }

  void onBackButtonPressed(bool didPop, _) {
    if (!didPop) {
      MoveToDesktop().moveToDesktop();
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: onBackButtonPressed,
      child: LayoutBuilder(
        builder: (context, constraint) {
          final bool isTablet = constraint.maxWidth > 680;

          return Obx(() {
            final activeMenuIds = List<String>.from(SettingsService.to.app.savedMenuIds.v);
            List<String> tabletActiveMenuIds = isTablet ? List.from(activeMenuIds) : HomeMenu.mobileIds(activeMenuIds);
            if (isTablet) {
              tabletActiveMenuIds.remove(HomeMenu.record.id);
            }

            int adjustedIndex = _selectedIndex;
            Widget currentWidget = const SizedBox.shrink();

            if (tabletActiveMenuIds.isNotEmpty) {
              if (adjustedIndex < 0 ||
                  adjustedIndex >= HomeMenu.values.length ||
                  !tabletActiveMenuIds.contains(HomeMenu.values[adjustedIndex].id)) {
                final fallbackMenu = HomeMenu.fromId(tabletActiveMenuIds.first);
                if (fallbackMenu != null) {
                  adjustedIndex = fallbackMenu.index;
                }
              }
              if (adjustedIndex >= 0 && adjustedIndex < HomeMenu.values.length) {
                final currentMenu = HomeMenu.values[adjustedIndex];
                currentWidget = _pageMap[currentMenu] ?? const SizedBox.shrink();
              }
            } else {
              adjustedIndex = -1;
            }

            Widget body = currentWidget;
            if (_browserTabOpened) {
              body = Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      ignoring: adjustedIndex != HomeMenu.browser.index,
                      child: TickerMode(
                        enabled: adjustedIndex == HomeMenu.browser.index,
                        child: Opacity(
                          opacity: adjustedIndex == HomeMenu.browser.index ? 1 : 0,
                          child: _pageMap[HomeMenu.browser]!,
                        ),
                      ),
                    ),
                  ),
                  if (adjustedIndex != HomeMenu.browser.index) Positioned.fill(child: currentWidget),
                ],
              );
            }

            return !isTablet
                ? HomeMobileView(body: body, index: adjustedIndex, onDestinationSelected: onDestinationSelected)
                : HomeTabletView(
                    body: body,
                    index: adjustedIndex,
                    activeMenuIds: tabletActiveMenuIds,
                    showRecord: activeMenuIds.contains(HomeMenu.record.id),
                    onDestinationSelected: onDestinationSelected,
                  );
          });
        },
      ),
    );
  }

  @override
  bool get wantKeepAlive => true;

  Future<void> _openNotificationTap(LocalNotificationTap tap) async {
    final room = tap.toLiveRoom();
    if (room == null) return;
    await _openLiveRoom(room);
  }

  Future<void> _openLiveRoom(LiveRoom room) async {
    if (!mounted) return;
    if (!GlobalPlayerService.instance.initialized) {
      await GlobalPlayerService.instance.initialize(defaultEngine: PlayerEngine.mediaKit);
    }
    if (!mounted) return;
    await AppNavigator.toLiveRoomDetail(liveRoom: room);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _notificationTapSubscription?.cancel();
    favoriteController.tabBottomIndex.removeListener(_favoriteTabListener);
    _savedMenuWorker?.dispose();
    _resumeRefreshTimer?.cancel();
    _updateCheckTimer?.cancel();
    for (final Timer timer in _memoryProbeTimers) {
      timer.cancel();
    }
    _memoryProbeTimers.clear();
    super.dispose();
  }
}
