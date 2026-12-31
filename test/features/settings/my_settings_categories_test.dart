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

/// 「我的」页的分类标签、搜索与设置归属。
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
    await HivePrefUtil.remove('mySettingsCategory');
    ensureServices();

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 1600);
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

  Finder tab(String id) => find.byKey(ValueKey<String>('my-category-$id'));
  Finder entry(String id) => find.byKey(ValueKey<String>('my-entry-$id'));

  testWidgets('六个分类标签全部平铺可见，默认落在「播放体验」', (tester) async {
    await pumpMyPage(tester);

    for (final String id in <String>['playback', 'appearance', 'platform', 'interaction', 'data', 'system']) {
      expect(tab(id), findsOneWidget, reason: '分类标签 $id 不见了');
    }
    // 默认分类「播放体验」下的设置项直接列出。
    for (final String id in <String>['video', 'player_kernel', 'portrait_live', 'audience_metric']) {
      expect(entry(id), findsOneWidget, reason: '播放体验缺少 $id');
    }
    // 其他分类的条目不在当前列表里。
    expect(entry('theme'), findsNothing);
    expect(find.byType(ListTile), findsNothing, reason: '「我的」页不再使用 ListTile 列表');
    expect(tester.takeException(), isNull);
  });

  testWidgets('重复点击/切换分类：列表换内容，并记住上次分类', (tester) async {
    await pumpMyPage(tester);

    await tester.tap(tab('appearance'));
    await tester.pumpAndSettle();
    for (final String id in <String>['theme', 'background', 'navigation', 'pages_cards']) {
      expect(entry(id), findsOneWidget, reason: '外观与布局缺少 $id');
    }
    expect(entry('video'), findsNothing);
    expect(HivePrefUtil.getString('mySettingsCategory'), 'appearance');

    await tester.tap(tab('data'));
    await tester.pumpAndSettle();
    for (final String id in <String>['network_proxy', 'cache', 'history', 'backup']) {
      expect(entry(id), findsOneWidget, reason: '网络与数据缺少 $id');
    }

    await tester.tap(tab('system'));
    await tester.pumpAndSettle();
    expect(entry('system'), findsOneWidget);
    expect(entry('about'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('其余分类的条目归属正确', (tester) async {
    await pumpMyPage(tester);

    await tester.tap(tab('platform'));
    await tester.pumpAndSettle();
    for (final String id in <String>['platform', 'area_visibility', 'area_cover', 'refresh']) {
      expect(entry(id), findsOneWidget, reason: '平台与内容缺少 $id');
    }

    await tester.tap(tab('interaction'));
    await tester.pumpAndSettle();
    for (final String id in <String>['local_interaction', 'third_party_auth', 'open_link']) {
      expect(entry(id), findsOneWidget, reason: '互动与通知缺少 $id');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('搜索跨全部分类过滤，清空后回到当前分类', (tester) async {
    await pumpMyPage(tester);

    await tester.enterText(find.byKey(const ValueKey<String>('my-search-field')), 'proxy');
    await tester.pumpAndSettle();

    expect(entry('network_proxy'), findsOneWidget, reason: '搜索没有命中其他分类的条目');
    expect(entry('video'), findsNothing, reason: '不相关条目没有被过滤掉');

    await tester.tap(find.byKey(const ValueKey<String>('my-search-clear')));
    await tester.pumpAndSettle();

    expect(entry('video'), findsOneWidget, reason: '清空搜索后没有回到分类列表');
    expect(entry('network_proxy'), findsNothing);

    await tester.enterText(find.byKey(const ValueKey<String>('my-search-field')), 'zzz-不存在');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('my-search-empty')), findsOneWidget);
    expect(entry('video'), findsNothing);

    expect(tester.takeException(), isNull);
  });

  testWidgets('每行右侧值标签随设置切换即时刷新', (tester) async {
    await pumpMyPage(tester);

    final AppSettingsController app = Get.find<AppSettingsController>();
    app.enableAsmrSleepMode.value = false;
    await tester.tap(tab('appearance'));
    await tester.pumpAndSettle();
    final ThemeSettingsController theme = Get.find<ThemeSettingsController>();
    String? shown() {
      final Finder row = entry('theme');
      if (row.evaluate().isEmpty) return null;
      final Iterable<Text> texts = tester.widgetList<Text>(find.descendant(of: row, matching: find.byType(Text)));
      return texts.map((Text t) => t.data ?? '').join('|');
    }

    final String? before = shown();
    expect(before, isNotNull);
    theme.themeModeName.value = 'Dark';
    await tester.pumpAndSettle();
    expect(shown(), isNot(equals(before)), reason: '切换主题后「主题与外观」的值标签没有刷新');

    expect(tester.takeException(), isNull);
  });
}
