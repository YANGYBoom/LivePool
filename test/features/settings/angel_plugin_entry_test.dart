import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:livepool/core/config/danmaku_settings_controller.dart';
import 'package:livepool/core/config/font_settings_controller.dart';
import 'package:livepool/core/config/player_settings_controller.dart';
import 'package:livepool/core/config/theme_settings_controller.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/data/history_controller.dart';
import 'package:livepool/features/about/about_page.dart';
import 'package:livepool/features/settings/pages/platform_settings_page.dart';
import 'package:livepool/features/settings/settings_page.dart' show MyPage;
import 'package:livepool/plugins/angel/model/loaded_plugin.dart';
import 'package:livepool/plugins/angel/model/plugin_manifest.dart';
import 'package:livepool/plugins/angel/site/plugin_site_catalog.dart';
import 'package:remixicon/remixicon.dart';

AngelPluginSiteHandle _xiaoxinxinHandle() {
  final LoadedPlugin plugin = LoadedPlugin(
    manifest: AngelPluginManifest(
      pluginId: 'xiaoxinxin',
      version: '1.0.0',
      apiVersion: 1,
      liveTypes: const <String>['1'],
      entry: 'index.js',
      displayName: '小心心直播',
    ),
    root: Directory.systemTemp,
  );
  return AngelPluginSiteHandle(plugin: plugin, invoker: (String function, Map<String, Object?> payload) async => '{}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Box<dynamic> box;

  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/shared_preferences'),
      (call) async => call.method == 'getAll' ? <String, Object>{} : true,
    );
    await EasyLocalization.ensureInitialized();
    Get.testMode = true;
  });

  setUp(() async {
    box = await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
    AngelPluginCatalog.instance.replaceAll(<AngelPluginSiteHandle>[_xiaoxinxinHandle()]);
  });

  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    AngelPluginCatalog.instance.clear();
    Get.reset();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await box.clear();
    await box.close();
  });

  void registerServices() {
    if (!Get.isRegistered<SettingsService>()) Get.put(SettingsService(), permanent: true);
    if (!Get.isRegistered<AppSettingsController>()) Get.put(AppSettingsController(), permanent: true);
    if (!Get.isRegistered<PlayerSettingsController>()) Get.put(PlayerSettingsController(), permanent: true);
    if (!Get.isRegistered<ThemeSettingsController>()) Get.put(ThemeSettingsController(), permanent: true);
    if (!Get.isRegistered<DanmakuSettingsController>()) {
      Get.put(DanmakuSettingsController(), permanent: true);
    }
    if (!Get.isRegistered<FontSettingsController>()) Get.put(FontSettingsController(), permanent: true);
    if (!Get.isRegistered<FavoriteRoomController>()) Get.put(FavoriteRoomController(), permanent: true);
    if (!Get.isRegistered<HistoryController>()) Get.put(HistoryController(), permanent: true);
  }

  Future<void> pumpPage(WidgetTester tester, Widget home) async {
    registerServices();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 900);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const <Locale>[Locale('zh'), Locale('en')],
        path: 'assets/translations',
        fallbackLocale: const Locale('zh'),
        startLocale: const Locale('zh'),
        child: GetMaterialApp(
          locale: const Locale('zh'),
          theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal)),
          home: home,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('我的页应用名称连续点击 7 次才解锁 Angel 插件入口', (tester) async {
    await pumpPage(tester, const MyPage());
    final AppSettingsController app = Get.find<AppSettingsController>();
    final Finder trigger = find.byKey(const ValueKey('app-name-angel-unlock'));
    expect(trigger, findsOneWidget);
    expect(app.angelPluginOptionVisible.value, isFalse);

    for (int i = 0; i < AppSettingsController.angelPluginUnlockTapCount - 1; i++) {
      await tester.tap(trigger);
      await tester.pump();
    }
    expect(app.angelPluginOptionVisible.value, isFalse, reason: '只点 6 次不能解锁');

    await tester.tap(trigger);
    await tester.pumpAndSettle();
    expect(app.angelPluginOptionVisible.value, isTrue);
    expect(HivePrefUtil.getBool(AppSettingsController.angelPluginOptionStorageKey), isTrue);

    // 解锁后入口保持显示，再点击不会改回隐藏。
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    expect(app.angelPluginOptionVisible.value, isTrue);

    // 不需要重启 App，当前运行中直接进入平台设置就能看到入口。
    Get.to<void>(() => const PlatformSettingsPage());
    await tester.pumpAndSettle();
    expect(find.byIcon(Remix.puzzle_line), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('关于页应用名称连续点击 7 次也会立即解锁 Angel 插件入口', (tester) async {
    await pumpPage(tester, const AboutPage());
    final AppSettingsController app = Get.find<AppSettingsController>();
    final Finder trigger = find.byKey(const ValueKey('about-app-name-angel-unlock'));
    expect(trigger, findsOneWidget);
    expect(app.angelPluginOptionVisible.value, isFalse);

    for (int i = 0; i < AppSettingsController.angelPluginUnlockTapCount - 1; i++) {
      await tester.tap(trigger);
      await tester.pump();
    }
    expect(app.angelPluginOptionVisible.value, isFalse);

    await tester.tap(trigger);
    await tester.pumpAndSettle();
    expect(app.angelPluginOptionVisible.value, isTrue);

    Get.to<void>(() => const PlatformSettingsPage());
    await tester.pumpAndSettle();
    expect(find.byIcon(Remix.puzzle_line), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('平台显示与授权里的 Angel 插件选项在解锁后才出现', (tester) async {
    await pumpPage(tester, const PlatformSettingsPage());
    final AppSettingsController app = Get.find<AppSettingsController>();

    expect(find.byIcon(Remix.puzzle_line), findsNothing);
    app.revealAngelPluginOption();
    await tester.pumpAndSettle();
    expect(find.byIcon(Remix.puzzle_line), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('首选直播平台在解锁前不包含 Angel 平台，解锁后出现', (tester) async {
    final FavoriteRoomController favorites = FavoriteRoomController();
    Get.put<FavoriteRoomController>(favorites);
    favorites.hotAreasList.assignAll(<String>['bilibili', 'huya', 'angel_xiaoxinxin']);
    await pumpPage(tester, const PlatformSettingsPage());

    await tester.tap(find.text(i18n('prefer_platform')));
    await tester.pumpAndSettle();
    expect(find.text('小心心直播'), findsNothing);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();

    Get.find<AppSettingsController>().revealAngelPluginOption();
    await tester.pumpAndSettle();
    await tester.tap(find.text(i18n('prefer_platform')));
    await tester.pumpAndSettle();
    expect(find.text('小心心直播'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
