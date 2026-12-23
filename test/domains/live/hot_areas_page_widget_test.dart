import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/config/danmaku_settings_controller.dart';
import 'package:livepool/core/config/font_settings_controller.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/presentation/hot_areas/hot_areas_controller.dart';
import 'package:livepool/domains/live/presentation/hot_areas/hot_areas_page.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';

Future<void> _pump(WidgetTester tester, {Key? pageKey}) async {
  await tester.pumpWidget(
    EasyLocalization(
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      path: 'assets/translations',
      fallbackLocale: const Locale('zh', 'CN'),
      // AppTextStyles 从 GetMaterialApp 装的 GetRoot 取全局 context；
      // 裸 MaterialApp 会抛 "GetRoot is not part of the three"。
      child: GetMaterialApp(
        home: Scaffold(body: HotAreasPage(key: pageKey)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _outerScrollable() =>
    find.descendant(of: find.byKey(const ValueKey('platform-display-list')), matching: find.byType(Scrollable)).first;

Future<void> _scrollToKey(WidgetTester tester, Key key) async {
  await tester.scrollUntilVisible(find.byKey(key), 300, scrollable: _outerScrollable());
  await tester.pumpAndSettle();
}

Future<void> _scrollToTop(WidgetTester tester) async {
  await tester.drag(find.byKey(const ValueKey('platform-display-list')), const Offset(0, 5000));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Box<dynamic> box;
  late FavoriteRoomController favorites;

  setUpAll(() async {
    // easy_localization 存语言偏好用 shared_preferences；测试里给个空实现即可。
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

    // GetMaterialApp 卸载时会清掉依赖，每个用例都要重新登记。
    if (!Get.isRegistered<SettingsService>()) Get.put(SettingsService(), permanent: true);
    if (!Get.isRegistered<DanmakuSettingsController>()) {
      Get.put(DanmakuSettingsController(), permanent: true);
    }
    if (!Get.isRegistered<FontSettingsController>()) Get.put(FontSettingsController(), permanent: true);

    favorites = FavoriteRoomController();
    Get.put<FavoriteRoomController>(favorites);
    favorites.hotAreasList.assignAll(<String>['douyu', 'bilibili', 'huya']);
    Get.put<HotAreasController>(HotAreasController());
  });

  tearDown(() async {
    Get.reset();
    await box.clear();
    await box.close();
  });

  testWidgets('平台显示开关会更新 hotAreasList', (WidgetTester tester) async {
    await _pump(tester);

    expect(tester.widgetList<Switch>(find.byType(Switch)).length, greaterThanOrEqualTo(3));
    final Switch before = tester.widget<Switch>(find.byType(Switch).first);
    expect(before.value, isTrue);

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(favorites.hotAreasList.length, 2);
    expect(favorites.hotAreasList, isNot(contains('douyu')));
  });

  testWidgets('一键置顶把目标平台移到列表最前面', (WidgetTester tester) async {
    await _pump(tester);

    final Finder topButton = find.byKey(const ValueKey('platform-top-huya'));
    expect(topButton, findsOneWidget);
    await tester.tap(topButton);
    await tester.pumpAndSettle();

    expect(favorites.hotAreasList.first, 'huya');
    expect(favorites.hotAreasList, <String>['huya', 'douyu', 'bilibili']);
    // 置顶后第一个平台不再显示置顶按钮。
    expect(find.byKey(const ValueKey('platform-top-huya')), findsNothing);
  });

  group('已隐藏的平台', () {
    testWidgets('关掉的平台进入独立的「已隐藏」区块，并排在平台显示下面', (tester) async {
      // 关掉之前这里没有任何入口：平台显示页只按 hotAreasList 排，关掉的平台
      // 被排到 34 个平台的最后，要滚到底才看得见 —— 用户基本找不到恢复位置。
      await _pump(tester);
      final HotAreasController controller = Get.find<HotAreasController>();
      // 只保留三个平台，让两个区块都落在测试视口内，便于比较上下位置。
      controller.sites.assignAll(
        controller.sites.where((site) => <String>['douyu', 'bilibili', 'huya'].contains(site.id)).toList(),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('platform-hidden-list')), findsNothing);

      favorites.setPlatformShown('huya', shown: false);
      await tester.pumpAndSettle();

      expect(favorites.hiddenPlatformIds, contains('huya'));
      expect(find.byKey(const ValueKey('platform-hidden-list')), findsOneWidget);
      expect(find.text(i18n('platform_hidden_section')), findsOneWidget);

      // 该平台出现在已隐藏区块里，并且处于关闭状态。
      final Finder huyaSwitch = find.byKey(const ValueKey('platform-switch-huya'));
      expect(huyaSwitch, findsOneWidget);
      expect(tester.widget<Switch>(huyaSwitch).value, isFalse);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('platform-title-douyu'))).dy,
        lessThan(tester.getTopLeft(find.byKey(const ValueKey('platform-title-huya'))).dy),
        reason: '平台显示在前，已隐藏的平台放在平台显示的下面',
      );
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('platform-visible-section-header'))).dy,
        lessThan(tester.getTopLeft(find.byKey(const ValueKey('platform-title-douyu'))).dy),
      );
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('platform-hidden-section-header'))).dy,
        lessThan(tester.getTopLeft(find.byKey(const ValueKey('platform-title-huya'))).dy),
      );
    });

    testWidgets('未打开的平台自动归入已隐藏区块，而不是留在平台显示里', (tester) async {
      await _pump(tester);
      final HotAreasController controller = Get.find<HotAreasController>();
      // hotAreasList 只打开了三个平台，其余平台开关为关，必须全部在已隐藏区块。
      expect(
        controller.visibleSites.map((Site site) => site.id),
        <String>['douyu', 'bilibili', 'huya'],
      );
      expect(controller.hiddenSites.map((Site site) => site.id), contains('douyin'));
      expect(controller.hiddenSites.map((Site site) => site.id), isNot(contains('douyu')));
      await _scrollToKey(tester, const ValueKey('platform-title-douyin'));
      expect(tester.widget<Switch>(find.byKey(const ValueKey('platform-switch-douyin'))).value, isFalse);
      expect(find.byKey(const ValueKey('platform-hidden-list')), findsOneWidget);
    });

    testWidgets('在已隐藏区块里打开开关即可恢复，区块随之消失', (tester) async {
      await _pump(tester);
      final HotAreasController controller = Get.find<HotAreasController>();
      controller.sites.assignAll(
        controller.sites.where((Site site) => <String>['douyu', 'bilibili', 'huya'].contains(site.id)).toList(),
      );
      favorites.setPlatformShown('huya', shown: false);
      await tester.pumpAndSettle();
      await _scrollToKey(tester, const ValueKey('platform-switch-huya'));

      await tester.tap(find.byKey(const ValueKey('platform-switch-huya')));
      await tester.pumpAndSettle();

      expect(favorites.hotAreasList, contains('huya'));
      expect(favorites.hiddenPlatformIds, isNot(contains('huya')));
      expect(find.byKey(const ValueKey('platform-hidden-list')), findsNothing);
      // 重新打开后回到可见列表，拖拽把手也要回来。
      await _scrollToTop(tester);
      expect(find.byKey(const ValueKey('platform-drag-huya')), findsOneWidget);
    });

    testWidgets('已隐藏区块不提供拖拽把手：它们不参与首页顺序', (tester) async {
      await _pump(tester);
      favorites.setPlatformShown('huya', shown: false);
      await tester.pumpAndSettle();
      await _scrollToKey(tester, const ValueKey('platform-title-huya'));

      expect(find.byKey(const ValueKey('platform-drag-huya')), findsNothing);
      expect(find.byKey(const ValueKey('platform-top-huya')), findsNothing);
      // 可见平台的把手不受影响。
      await _scrollToTop(tester);
      expect(find.byKey(const ValueKey('platform-drag-douyu')), findsOneWidget);
    });

    testWidgets('隐藏平台夹在中间时，拖拽下标不会错位到别的平台', (tester) async {
      // 页面渲染的是 visibleSites，而 controller.sites 里还夹着隐藏平台。
      // 早先用 sites[oldIndex] 定位被拖条目，只要隐藏平台在中间就会整错一格。
      await _pump(tester);
      favorites.setPlatformShown('douyu', shown: false);
      await tester.pumpAndSettle();

      final HotAreasController controller = Get.find<HotAreasController>();
      // visibleSites 只剩开关为开的 [bilibili, huya]（douyu 及从未启用的平台都在隐藏区）。
      expect(controller.visibleSites.map((Site site) => site.id), <String>['bilibili', 'huya']);
      controller.onReorder(1, 0);
      await tester.pumpAndSettle();

      expect(favorites.hotAreasList, <String>['huya', 'bilibili']);
      expect(controller.visibleSites.map((Site site) => site.id), <String>['huya', 'bilibili']);
      expect(controller.hiddenSites.map((Site site) => site.id), contains('douyu'));
      expect(controller.hiddenSites.map((Site site) => site.id), contains('douyin'));
      // 被隐藏的平台没有借这次拖动偷溜回首页顺序。
      expect(favorites.hotAreasList, isNot(contains('douyu')));
    });
  });

  group('分区展开与收起', () {
    testWidgets('平台显示分区可以收起并重新展开', (tester) async {
      await _pump(tester);
      final Finder header = find.byKey(const ValueKey('platform-visible-section-header'));
      expect(header, findsOneWidget);
      expect(find.byKey(const ValueKey('platform-title-douyu')), findsOneWidget);

      await tester.tap(header);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('platform-title-douyu')), findsNothing);
      expect(find.byKey(const ValueKey('platform-title-bilibili')), findsNothing);
      expect(header, findsOneWidget);
      expect(HivePrefUtil.getBool(HotAreasController.visibleSectionExpandedKey), isFalse);

      await tester.tap(header);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('platform-title-douyu')), findsOneWidget);
      expect(HivePrefUtil.getBool(HotAreasController.visibleSectionExpandedKey), isTrue);
    });

    testWidgets('拖拽把手不挂 Tooltip：展开收起与开关切换都不会弹出拖拽提示', (tester) async {
      await _pump(tester);
      // 顶部说明条常驻同一句提示，把手不应再挂 Tooltip，避免列表重建时反复弹出。
      expect(find.byTooltip(i18n('drag_to_sort_tip')), findsNothing);

      final Finder header = find.byKey(const ValueKey('platform-visible-section-header'));
      await tester.tap(header);
      await tester.pumpAndSettle();
      await tester.tap(header);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('platform-switch-huya')));
      await tester.pumpAndSettle();

      expect(find.byTooltip(i18n('drag_to_sort_tip')), findsNothing);
      expect(find.byKey(const ValueKey('platform-drag-douyu')), findsOneWidget);
    });

    testWidgets('已隐藏的平台分区可以收起并重新展开', (tester) async {
      await _pump(tester);
      favorites.setPlatformShown('huya', shown: false);
      await tester.pumpAndSettle();

      final Finder header = find.byKey(const ValueKey('platform-hidden-section-header'));
      await _scrollToKey(tester, const ValueKey('platform-hidden-section-header'));
      expect(header, findsOneWidget);
      expect(find.byKey(const ValueKey('platform-hidden-list')), findsOneWidget);

      await tester.tap(header);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('platform-hidden-list')), findsNothing);
      expect(find.text(i18n('platform_hidden_section_desc')), findsNothing);
      expect(header, findsOneWidget);
      expect(HivePrefUtil.getBool(HotAreasController.hiddenSectionExpandedKey), isFalse);

      await tester.tap(header);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('platform-hidden-list')), findsOneWidget);
      expect(HivePrefUtil.getBool(HotAreasController.hiddenSectionExpandedKey), isTrue);
    });

    testWidgets('收起状态落盘，下次进入页面按上次状态展示', (tester) async {
      await _pump(tester);
      favorites.setPlatformShown('huya', shown: false);
      await tester.pumpAndSettle();

      // 收起「平台显示」后，已隐藏的平台区块上移到视口内，再把它也收起。
      await tester.tap(find.byKey(const ValueKey('platform-visible-section-header')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('platform-hidden-section-header')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('platform-title-douyu')), findsNothing);
      expect(find.byKey(const ValueKey('platform-hidden-list')), findsNothing);

      // 模拟下次进入 App：控制器重新创建，从持久化偏好恢复状态。
      Get.delete<HotAreasController>();
      final HotAreasController restored = HotAreasController();
      Get.put<HotAreasController>(restored);
      await _pump(tester, pageKey: UniqueKey());

      expect(restored.visibleSectionExpanded.value, isFalse);
      expect(restored.hiddenSectionExpanded.value, isFalse);
      expect(find.byKey(const ValueKey('platform-title-douyu')), findsNothing);
      expect(find.byKey(const ValueKey('platform-hidden-list')), findsNothing);
      expect(find.byKey(const ValueKey('platform-visible-section-header')), findsOneWidget);
      expect(find.byKey(const ValueKey('platform-hidden-section-header')), findsOneWidget);
    });
  });
}
