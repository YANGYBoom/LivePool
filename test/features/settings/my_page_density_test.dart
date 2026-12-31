import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:livepool/core/config/danmaku_settings_controller.dart';
import 'package:livepool/core/config/font_settings_controller.dart';
import 'package:livepool/core/config/player_settings_controller.dart';
import 'package:livepool/core/config/settings_service.dart';
import 'package:livepool/core/config/theme_settings_controller.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/data/history_controller.dart';
import 'package:livepool/features/settings/settings_page.dart' show MyPage;
import 'package:livepool/get/get.dart';

/// 「我的」页的版面约束。
///
/// 断言一律按 key 定位，不按文案：测试环境里 easy_localization 的资源包不会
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

  void ensureServices() {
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

  testWidgets('身份卡、搜索框与 3×2 分类标签在 800 高的屏幕首屏内完整可见', (tester) async {
    await pumpMyPage(tester);

    final Finder brand = find.text('LivePool', findRichText: true);
    expect(brand, findsOneWidget);
    expect(find.text('0'), findsNWidgets(3), reason: '三格计数没有全部渲染');
    expect(tester.getRect(brand).bottom, lessThan(800 - 40), reason: '身份卡被挤出首屏');

    expect(find.byKey(const ValueKey<String>('my-search-field')), findsOneWidget);
    for (final String id in <String>['playback', 'appearance', 'platform', 'interaction', 'data', 'system']) {
      final Finder tab = find.byKey(ValueKey<String>('my-category-$id'));
      expect(tab, findsOneWidget, reason: '分类标签 $id 没渲染');
      expect(tester.getRect(tab).bottom, lessThan(800), reason: '分类标签 $id 被挤出首屏');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('分类标签排成 3×2：同一行三个、第二行在下方', (tester) async {
    await pumpMyPage(tester);

    Rect rect(String id) => tester.getRect(find.byKey(ValueKey<String>('my-category-$id')));
    expect(rect('playback').top, closeTo(rect('appearance').top, 0.5));
    expect(rect('appearance').top, closeTo(rect('platform').top, 0.5));
    expect(rect('interaction').top, greaterThan(rect('playback').bottom));
    expect(rect('data').top, closeTo(rect('interaction').top, 0.5));
    expect(rect('system').top, closeTo(rect('interaction').top, 0.5));

    expect(tester.takeException(), isNull);
  });

  testWidgets('默认分类的条目紧跟在分类标题下方，且不使用 ListTile', (tester) async {
    await pumpMyPage(tester);

    expect(find.byType(ListTile), findsNothing, reason: '「我的」页条目不再使用 ListTile');
    expect(find.byKey(const ValueKey('my-page')), findsOneWidget);

    final double lastTabBottom = tester.getRect(find.byKey(const ValueKey<String>('my-category-system'))).bottom;
    final double firstEntryTop = tester.getRect(find.byKey(const ValueKey<String>('my-entry-video'))).top;
    expect(firstEntryTop, greaterThan(lastTabBottom), reason: '设置列表没有排在分类标签下方');
    expect(firstEntryTop - lastTabBottom, lessThan(120), reason: '分类标题与列表之间空得太多');

    expect(tester.takeException(), isNull);
  });
}
