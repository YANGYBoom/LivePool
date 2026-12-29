import 'dart:io';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/app/router/app_pages.dart';
import 'package:livepool/core/platform/file_utils.dart';
import 'package:livepool/core/platform/launch_overlay.dart';
import 'package:livepool/core/platform/system_back_bridge.dart';
import 'package:livepool/core/perf/frame_stats.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:livepool/app/bootstrap/initialized.dart';
import 'package:material_ui/material_ui.dart' as material;
import 'package:livepool/core/platform/platform_utils.dart';
import 'package:livepool/core/platform/desktop_manager.dart';
import 'package:livepool/app/router/navigation_observer.dart';
import 'package:livepool/core/utils/shared_media_intake.dart';
import 'package:livepool/core/player/kernel/player_consts.dart';
import 'package:livepool/core/player/models/player_engine.dart';
import 'package:livepool/core/platform/share_command_handler.dart';
import 'package:livepool/core/config/player_settings_controller.dart';
import 'package:livepool/core/platform/system_text_scale.dart';
import 'package:livepool/core/ui/text_scale.dart';
import 'package:livepool/domains/live/domain/global_player_service.dart';
import 'package:livepool/core/player/presentation/popup_route_tracker.dart';
import 'package:livepool/domains/wallpaper/presentation/app_background.dart';
import 'package:livepool/domains/iptv/data/services/epg_import_manager.dart';
import 'package:livepool/domains/live/data/link/shared_live_link_opener.dart';
import 'package:livepool/domains/iptv/data/services/iptv_import_manager.dart';
import 'package:livepool/domains/wallpaper/domain/background_controller.dart';
import 'package:livepool/domains/live/presentation/favorite/favorite_controller.dart';
import 'package:livepool/core/source_check/source_check_feature.dart';
import 'package:livepool/domains/live/presentation/source_check/source_check_auto_runner.dart';

void main(List<String> args) async {
  // Flutter abbreviates every framework error after the first one. In release
  // builds that abbreviation hides the actual exception behind a diagnostics
  // node, making a grey player surface impossible to diagnose from logcat.
  // Always retain the concrete exception and stack locally on the device.
  FlutterError.onError = (details) {
    FlutterError.dumpErrorToConsole(details, forceReport: true);
  };

  await AppInitializer().initialize(args);

  // 鸿蒙返回键：原生转过来，由播放页展示态 / 路由栈决定语义。
  SystemBackBridge.attach();

  // 帧耗时采样（默认关闭，见 lib/core/perf/frame_stats.dart）。
  FrameStats.start();

  // 系统字号：只有「跟随系统」用到，但要在首帧之前读好，否则第一帧会按
  // 1.0 排版再跳一次。读失败按 1.0 处理，不影响启动。
  unawaited(SystemTextScale.initialize());

  runApp(
    EasyLocalization(
      supportedLocales: const [Locale('en'), Locale('zh')],
      path: 'assets/translations',
      fallbackLocale: const Locale('zh'),
      assetLoader: const RootBundleAssetLoader(),
      child: MyApp(),
    ),
  );

  _dismissLaunchOverlay();
}

/// 撤掉鸿蒙原生启动层（app 图标 + 「LivePool」）。
///
/// 时机只有一个正确答案：**第一帧真的画完之后**。原生层盖住的是 Flutter 引擎
/// 出首帧之前的白底，早一帧撤掉就把白屏露出来了。首帧之后再留一小段，让入场
/// 动画播完；用户关掉「启动动画」时不额外停留，首帧就撤。
///
/// 非鸿蒙平台没有这一层，[LaunchOverlay.isSupported] 为 false 直接返回。
void _dismissLaunchOverlay() {
  if (!LaunchOverlay.isSupported) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    Duration hold = const Duration(milliseconds: 520);
    try {
      if (!SettingsService.to.app.showSplashPage.v) hold = Duration.zero;
    } catch (error) {
      debugPrint('Launch overlay: setting unavailable -> $error');
    }
    if (hold == Duration.zero) {
      unawaited(LaunchOverlay.dismiss());
    } else {
      unawaited(Future<void>.delayed(hold, LaunchOverlay.dismiss));
    }
  });
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with DesktopWindowMixin {
  SharedMediaReceiver? _sharedMediaReceiver;
  bool _dynamicThemeChangeScheduled = false;

  @override
  void initState() {
    super.initState();
    // Start favourite verification after the first Flutter frame instead of
    // waiting until HomePage is created. When the splash page is enabled this
    // overlaps its one-second animation; when it is disabled the first frame
    // still wins over network/JSON work. The controller already publishes the
    // settled room snapshot as one transaction, so cards do not reshuffle as
    // individual requests finish.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && Get.isRegistered<FavoriteController>()) {
        Get.find<FavoriteController>();
      }
      // 打开 App 后在后台静默检测直播源：不给任何提示，检测完成后由 runner
      // 刷新热门 / 分区列表，并让房间卡片显示检测分类。
      // 该功能目前整体隐藏，见 SourceCheckFeature.enabled。
      if (SourceCheckFeature.enabled) {
        SourceCheckAutoRunner.instance.schedule();
      }
    });
    if (PlatformUtils.isDesktop) {
      DesktopManager.initializeListeners(this);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(DesktopManager.updateTrayWhenLocalized());
      });
    }
    unawaited(initSharedMediaListener());
    unawaited(initGlobalPlayer());
  }

  Future<void> initGlobalPlayer() async {
    final String savedKey = SettingsService.to.player.videoPlayerKey.v;
    final String validKey = normalizeVideoPlayerKeyForPlatform(savedKey, defaultTargetPlatform);
    final PlayerEngine targetEngine = PlayerConsts.engines[validKey]!;
    final PlayerEngine defaultEngine;

    if (PlatformUtils.isDesktop) {
      defaultEngine = PlayerEngine.mediaKit;
    } else {
      defaultEngine = targetEngine;
    }
    await GlobalPlayerService.instance.initialize(defaultEngine: defaultEngine);

    // A wallpaper and a live stream cannot share the decoder, so the background
    // hands its player over for as long as playback runs. The engine is the
    // source of truth here rather than the route stack: playback continues after
    // the room page is popped and inside the floating window, where a route
    // observer would never see it.
    _wallpaperHandoffSub = GlobalPlayerService.instance.player.onPlaying.listen((playing) {
      unawaited(BackgroundController.to.setPlaybackActive(playing));
    });
  }

  StreamSubscription<bool>? _wallpaperHandoffSub;

  @override
  void dispose() {
    if (PlatformUtils.isDesktop) {
      DesktopManager.disposeListeners();
    }
    final receiver = _sharedMediaReceiver;
    if (receiver != null) unawaited(receiver.dispose());
    unawaited(_wallpaperHandoffSub?.cancel());
    _wallpaperHandoffSub = null;
    unawaited(GlobalPlayerService.instance.dispose());
    super.dispose();
  }

  Future<void> initSharedMediaListener() async {
    if (!Platform.isAndroid) return;

    final handler = ShareHandler.instance;
    final intake = SharedMediaIntake(
      isRoomCommand: ShareCommandHandler.isUsableCommand,
      consumeRoomCommand: handleIncomingShareCommand,
      importPlaylist: (path) => IptvImportManager().importFromSharedMedia(SharedMedia(content: path)),
      importEpg: (path) => EpgImportManager().importFromSharedMedia(SharedMedia(content: path)),
      releaseAttachment: (path) async {
        await FileUtils.cleanupOwnedSharedMediaFile(File(path));
      },
      notifyUnsupported: (key) => ToastUtil.show(i18n(key)),
      isLiveLink: SharedLiveLinkOpener.containsLiveLink,
      openLiveLink: SharedLiveLinkOpener(waitForNavigator: waitForShareNavigator).open,
      reportError: (error, stackTrace) => debugPrint('Shared media receiver failed: $error\n$stackTrace'),
    );
    final receiver = SharedMediaReceiver(
      readInitialMedia: handler.getInitialSharedMedia,
      resetInitialMedia: handler.resetInitialSharedMedia,
      mediaStream: handler.sharedMediaStream,
      intake: intake,
      reportError: (error, stackTrace) => debugPrint('Shared media channel failed: $error\n$stackTrace'),
    );
    _sharedMediaReceiver = receiver;
    await receiver.start();
  }

  /// Pushes the platform-derived colour scheme into GetX.
  ///
  /// Only meaningful when dynamic colour is on: that scheme comes from the
  /// platform callback, so it cannot be produced by the settings controller.
  /// Every other case is already pushed by the controller itself, and pushing
  /// it again from here restarted `AnimatedTheme` on each frame - which is why
  /// switching palettes snapped instead of fading.
  void _applyDynamicTheme(material.ColorScheme? lightDynamic, material.ColorScheme? darkDynamic) {
    if (SettingsService.to.theme.isNightHall ||
        !SettingsService.to.theme.enableDynamicTheme.v ||
        lightDynamic == null ||
        darkDynamic == null) {
      return;
    }
    if (_dynamicThemeChangeScheduled) {
      return;
    }

    _dynamicThemeChangeScheduled = true;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _dynamicThemeChangeScheduled = false;

      if (!mounted) {
        return;
      }

      final brightness = Theme.of(context).brightness;
      final scheme = brightness == Brightness.dark
          ? toFlutterColorScheme(darkDynamic)
          : toFlutterColorScheme(lightDynamic);
      final theme = MyTheme(colorScheme: scheme);

      Get.changeTheme(brightness == Brightness.dark ? theme.darkThemeData : theme.lightThemeData);
    });
  }

  @override
  Widget build(BuildContext context) {
    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        // Theme changes deliberately do NOT go through this Obx.
        //
        // GetX reads the theme from `GetRootState.config`, which it assigns once
        // in `initState` (its `didUpdateWidget` is commented out in the vendored
        // copy), and `ThemeSettingsController` pushes every change there with
        // `Get.changeTheme`. Rebuilding GetMaterialApp here as well would rework
        // the same subtree a second time and restart `AnimatedTheme`, so the
        // palette change would land as a flash instead of a fade. The initial
        // pair below only seeds the first frame; the dynamic-colour callback
        // then takes over through `_applyDynamicTheme`.
        final themeColor = SettingsService.to.theme.themeColor;
        final AppThemePreset? themePreset = SettingsService.to.theme.themePreset;

        ThemeData lightTheme;
        ThemeData darkTheme;

        if (SettingsService.to.theme.isNightHall) {
          // 「夜场放映厅」页面设计固定使用夜场色板（深色），与用户保存的主题模式/预设解耦。
          lightTheme = MyTheme(nightHall: true).lightThemeData;
          darkTheme = MyTheme(nightHall: true).darkThemeData;
        } else if (SettingsService.to.theme.enableDynamicTheme.v && lightDynamic != null && darkDynamic != null) {
          lightTheme = MyTheme(colorScheme: toFlutterColorScheme(lightDynamic)).lightThemeData;
          darkTheme = MyTheme(colorScheme: toFlutterColorScheme(darkDynamic)).darkThemeData;
        } else if (themePreset != null) {
          // A designed palette owns surfaces, text and borders together, so
          // switching theme actually changes the page rather than tinting a
          // single accent over the same grey canvas.
          lightTheme = MyTheme(preset: themePreset).lightThemeData;
          darkTheme = MyTheme(preset: themePreset).darkThemeData;
        } else {
          lightTheme = MyTheme(primaryColor: themeColor).lightThemeData;
          darkTheme = MyTheme(primaryColor: themeColor).darkThemeData;
        }
        _applyDynamicTheme(lightDynamic, darkDynamic);

        return Obx(() {
          final currentFactor = SettingsService.to.font.textScaleFactor.v;
          final followSystem = SettingsService.to.font.followSystemTextScale.v;
          // BUG-J: this MediaQuery used to pin the scaler to the in-app factor,
          // so a larger system font size had no effect anywhere in the app.
          // When the user opts in, the system factor multiplies the in-app one
          // and the product is clamped: the system may go up to ~3.2x, which
          // blows out compact layouts such as 3x3 cells and badges.
          final resolvedFactor = resolveTextScaleFactor(
            inAppFactor: currentFactor,
            systemFactor: SystemTextScale.factor.v,
            followSystem: followSystem,
          );

          // A wallpaper is painted behind the navigator by [AppBackgroundLayer].
          // The pages are made transparent by [WallpaperCanvasTransparency] in
          // the builder below, not by the theme: GetX reads `theme:` only once,
          // at startup, so a runtime change here never reaches a page.
          final wallpaperOwnsCanvas = BackgroundController.to.occupiesCanvas.value;
          final ThemeData seededLight = wallpaperOwnsCanvas
              ? lightTheme.copyWith(scaffoldBackgroundColor: Colors.transparent)
              : lightTheme;
          final ThemeData seededDark = wallpaperOwnsCanvas
              ? darkTheme.copyWith(scaffoldBackgroundColor: Colors.transparent)
              : darkTheme;

          return GetMaterialApp(
            // The localized title is rendered by CustomTitleBar. A stable
            // application title avoids asking EasyLocalization for a key
            // before its delegate has completed the first load.
            title: i18n('app_name'),
            navigatorKey: appNavigatorKey,
            scrollBehavior: MyCustomScrollBehavior(),
            debugShowCheckedModeBanner: false,
            themeMode: SettingsService.to.theme.effectiveThemeMode,
            theme: seededLight.copyWith(
              appBarTheme: seededLight.appBarTheme.copyWith(surfaceTintColor: Colors.transparent),
              pageTransitionsTheme: appPageTransitionsTheme,
            ),
            darkTheme: seededDark.copyWith(
              appBarTheme: seededDark.appBarTheme.copyWith(surfaceTintColor: Colors.transparent),
              pageTransitionsTheme: appPageTransitionsTheme,
            ),
            locale: context.locale,
            navigatorObservers: [FlutterSmartDialog.observer, LiveRouteObserver(), PopupRouteTracker.instance],
            builder: FlutterSmartDialog.init(
              builder: (context, child) {
                Widget resultWidget = child ?? const SizedBox.shrink();
                if (Platform.isAndroid || PlatformUtils.isOhos) {
                  resultWidget = AdaptiveRefreshRateScope(
                    mode: SettingsService.to.app.refreshRateMode,
                    child: resultWidget,
                  );
                }
                // The wallpaper layer wraps the desktop title bar as well, so the
                // picture reaches the top edge of the window; the chrome keeps a
                // translucent wash of its own colour for readability. The canvas
                // transparency stays inside the title bar: the chrome reads the
                // real theme colours.
                resultWidget = WallpaperCanvasTransparency(
                  child: CompactAppBarSpacing(child: MaterialUiThemeBridge(child: resultWidget)),
                );
                if (PlatformUtils.isDesktopNotMac) {
                  resultWidget = DesktopManager.buildWithTitleBar(resultWidget);
                }
                resultWidget = AppBackgroundLayer(child: resultWidget);
                if (PlatformUtils.isMacOS) {
                  // macOS hides the title bar but keeps the native traffic lights
                  // floating over the content, so pages reserve that band
                  // themselves (Windows/Linux get a real title bar row instead,
                  // see buildWithTitleBar above).
                  resultWidget = MacosTrafficLightInset(child: resultWidget);
                }
                return MediaQuery(
                  data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(resolvedFactor)),
                  child: resultWidget,
                );
              },
            ),
            supportedLocales: context.supportedLocales,
            localizationsDelegates: [
              ...context.localizationDelegates,
              // flex_color_picker 4.x and cached_network_image 4.x use the
              // decoupled Material library. Its localization type is distinct
              // from flutter/material.dart and must be registered alongside it.
              material.GlobalMaterialLocalizations.delegate,
            ],
            // 冷启动直接进 Home：启动动画由鸿蒙原生启动层承担，Flutter 侧不再
            // 有 splash 路由（见 main() 里的 _dismissLaunchOverlay）。
            initialRoute: RoutePath.kInitial,
            defaultTransition: Transition.native,
            routingCallback: (routing) {
              if (routing != null) {
                RouteObserverController.to.updateRoute(routing.current);
              }
            },
            getPages: AppPages.routes,
          );
        });
      },
    );
  }
}
