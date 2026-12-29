import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/config/danmaku_settings_controller.dart';
import 'package:livepool/core/config/font_settings_controller.dart';
import 'package:livepool/core/config/settings_service.dart';
import 'package:livepool/core/config/theme_settings_controller.dart';
import 'package:livepool/core/consts/app_consts.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/data/history_controller.dart';
import 'package:livepool/features/settings/settings_page.dart' show MyPage;
import 'package:livepool/get/get.dart';
import 'package:remixicon/remixicon.dart';

/// 「我的」页的版面约束。
///
/// 断言一律按图标定位，不按文案：测试环境里 easy_localization 的资源包不会
/// 加载（`tr` 直接回显 key），按文案断言会误报。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/shared_preferences'),
      (call) async => call.method == 'getAll' ? <String, Object>{} : true,
    );
    await EasyLocalization.ensureInitialized();
    Get.testMode = true;
  });

  tearDownAll(() async {
    await Hive.close();
  });

  /// 幂等注册页面依赖的服务。
  ///
  /// GetMaterialApp 卸载时会清掉非 permanent 实例，所以这一步放在 pump 里
  /// 而不是 setUp 里，每个用例进去前都重新确认一遍。
  void ensureServices() {
    // 标题和入口行都经 AppTextStyles 取字号，它读 SettingsService.font
    // （FontSettingsController）；后者初始化时又依赖 DanmakuSettingsController。
    if (!Get.isRegistered<SettingsService>()) Get.put(SettingsService(), permanent: true);
    if (!Get.isRegistered<DanmakuSettingsController>()) {
      Get.put(DanmakuSettingsController(), permanent: true);
    }
    if (!Get.isRegistered<FontSettingsController>()) Get.put(FontSettingsController(), permanent: true);
    if (!Get.isRegistered<FavoriteRoomController>()) Get.put(FavoriteRoomController(), permanent: true);
    if (!Get.isRegistered<HistoryController>()) Get.put(HistoryController(), permanent: true);
  }

  Future<void> pumpMyPage(WidgetTester tester) async {
    await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
    ensureServices();

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('zh'), Locale('en')],
        path: 'assets/translations',
        fallbackLocale: const Locale('zh'),
        startLocale: const Locale('zh'),
        child: GetMaterialApp(
          locale: const Locale('zh'),
          theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal)),
          home: const MyPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('身份卡和三格计数在 800 高的屏幕首屏内完整可见', (tester) async {
    await pumpMyPage(tester);

    expect(find.text('LivePool'), findsOneWidget);

    // 三格计数是「关注 / 分区 / 历史」，三个 0 说明三格都渲染了，没有退化成占位符。
    expect(find.text('0'), findsNWidgets(3), reason: '三格计数没有全部渲染');
    expect(tester.getRect(find.text('LivePool')).bottom, lessThan(800 - 40), reason: '身份卡被挤出首屏');

    expect(tester.takeException(), isNull);
  });

  testWidgets('「常用工具」用三列宫格，不再堆五行列表', (tester) async {
    await pumpMyPage(tester);

    // 宫格里的图标不再包在 ListTile 里；用 ListTile 定位会找不到。
    for (final IconData icon in <IconData>[Remix.settings_4_fill, Remix.links_fill, Remix.cloud_fill]) {
      expect(
        find.descendant(of: find.byType(InkWell), matching: find.byIcon(icon)),
        findsWidgets,
        reason: '宫格里缺少图标 $icon',
      );
    }

    // 工具入口不应该再出现在列表行里（AppBar 那个设置图标是 IconButton，不是 ListTile）。
    expect(
      find.descendant(of: find.byType(ListTile), matching: find.byIcon(Remix.cloud_fill)),
      findsNothing,
      reason: '工具入口还在用列表行',
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets('列表入口行不再保留副标题', (tester) async {
    await pumpMyPage(tester);

    final Iterable<Element> rows = find.byType(ListTile).evaluate();
    expect(rows, isNotEmpty, reason: '平台与网络分组应该还有列表行');
    for (final Element element in rows) {
      final ListTile tile = element.widget as ListTile;
      expect(tile.subtitle, isNull, reason: '入口行不该再带副标题');
    }

    expect(tester.takeException(), isNull);
  });

  testWidgets('平台配置排在身份卡之后、常用工具之前', (tester) async {
    await pumpMyPage(tester);

    double topOfIcon(IconData icon) {
      // AppBar 右上角也有一个设置图标，限定在列表行里找。
      final Finder entry = find.descendant(of: find.byType(ListTile), matching: find.byIcon(icon));
      expect(entry, findsOneWidget, reason: '缺少入口 $icon');
      return tester.getRect(entry).top;
    }

    final double identity = tester.getRect(find.text('LivePool')).bottom;
    final double firstPlatform = topOfIcon(Remix.apps_2_fill);
    expect(identity, lessThan(firstPlatform), reason: '平台配置没有排在身份卡之后');

    // 三条平台入口相邻成组，中间不能夹进别的分组。
    for (final IconData icon in <IconData>[Remix.layout_grid_fill, Remix.image_2_fill]) {
      expect(topOfIcon(icon), greaterThan(firstPlatform), reason: '平台分组被打断了');
    }

    // 宫格在平台分组之后。ListView 懒渲染，先把宫格滚进来再比坐标。
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();

    final Finder gridTool = find.descendant(of: find.byType(InkWell), matching: find.byIcon(Remix.cloud_fill));
    expect(gridTool, findsWidgets, reason: '宫格没有渲染');
    expect(tester.getRect(gridTool.first).top, greaterThan(0), reason: '宫格被滚出了视口');

    expect(tester.takeException(), isNull);
  });
  testWidgets('页面设计在夜场与经典之间切换时我的页立即重建', (tester) async {
    await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
    ensureServices();
    if (!Get.isRegistered<ThemeSettingsController>()) {
      Get.put(ThemeSettingsController(), permanent: true);
    }
    final ThemeSettingsController theme = Get.find<ThemeSettingsController>();
    theme.pageDesign.value = AppConsts.pageDesignNightHall;
    addTearDown(() => theme.pageDesign.value = AppConsts.pageDesignClassic);

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('zh'), Locale('en')],
        path: 'assets/translations',
        fallbackLocale: const Locale('zh'),
        startLocale: const Locale('zh'),
        child: GetMaterialApp(
          locale: const Locale('zh'),
          theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal)),
          home: const MyPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('my-page-night-hall')), findsOneWidget);

    theme.pageDesign.value = AppConsts.pageDesignClassic;
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('my-page-night-hall')), findsNothing);
    expect(find.byIcon(Remix.play_fill), findsOneWidget);
  });
}
