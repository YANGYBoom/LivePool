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
import 'package:livepool/core/consts/app_consts.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/features/home/home_bottom_nav.dart';
import 'package:livepool/features/home/mobile_view.dart';
import 'package:livepool/get/get.dart';

void main() {
  group('底部导航样式解析', () {
    test('三种新样式可识别，经典与未知值回退为 null', () {
      expect(homeBottomNavStyleFromKey('minimal'), HomeBottomNavStyle.minimal);
      expect(homeBottomNavStyleFromKey('capsule'), HomeBottomNavStyle.capsule);
      expect(homeBottomNavStyleFromKey('liquid'), HomeBottomNavStyle.liquid);
      expect(homeBottomNavStyleFromKey('nightDock'), HomeBottomNavStyle.nightDock);
      expect(homeBottomNavStyleFromKey('classic'), isNull);
      expect(homeBottomNavStyleFromKey('nope'), isNull);
      expect(AppConsts.bottomNavStyleKeys, containsAll(<String>['classic', 'minimal', 'capsule', 'liquid']));
    });
  });

  group('HomeBottomNavBar', () {
    const List<HomeNavEntry> entries = <HomeNavEntry>[
      HomeNavEntry(key: 'popular', icon: Icons.home_outlined, selectedIcon: Icons.home, label: '首页'),
      HomeNavEntry(key: 'areas', icon: Icons.apps_outlined, selectedIcon: Icons.apps, label: '分区'),
      HomeNavEntry(key: 'favorites', icon: Icons.favorite_border, selectedIcon: Icons.favorite, label: '关注'),
      HomeNavEntry(key: 'settings', icon: Icons.person_outline, selectedIcon: Icons.person, label: '我的'),
    ];

    Future<void> pumpBar(
      WidgetTester tester,
      HomeBottomNavStyle style, {
      required List<HomeNavEntry> items,
      ValueChanged<int>? onSelected,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: <Widget>[
                const SizedBox.expand(),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: HomeBottomNavBar(
                    style: style,
                    entries: items,
                    selectedIndex: 0,
                    onSelected: onSelected ?? (_) {},
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    for (final HomeBottomNavStyle style in HomeBottomNavStyle.values) {
      testWidgets('$style 渲染全部栏目并能回传点击', (WidgetTester tester) async {
        int? tapped;
        await pumpBar(tester, style, items: entries, onSelected: (int index) => tapped = index);
        // 选中项始终带文字标签，未选中项至少能看到图标（液态玻璃只留图标）。
        expect(find.text('首页'), findsOneWidget);
        // 极简文字没有图标，其余样式图标在；点选未选中的「分区」应回传索引 1。
        final Finder target = find.text('分区').evaluate().isNotEmpty
            ? find.text('分区')
            : find.byIcon(Icons.apps_outlined);
        await tester.tap(target);
        expect(tapped, 1);
      });
    }

    testWidgets('细胶囊与夜场 dock 不再显示多画面悬浮按钮', (WidgetTester tester) async {
      for (final HomeBottomNavStyle style in <HomeBottomNavStyle>[
        HomeBottomNavStyle.capsule,
        HomeBottomNavStyle.nightDock,
      ]) {
        await pumpBar(tester, style, items: entries);
        expect(find.byIcon(Icons.grid_view_rounded), findsNothing, reason: '$style 仍有多画面悬浮按钮');
        for (final String label in <String>['首页', '分区', '关注', '我的']) {
          expect(find.text(label), findsOneWidget, reason: '$style 缺少栏目 $label');
        }
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('夜场 dock 五个栏目均分底栏且都能点击', (WidgetTester tester) async {
      int? tapped;
      const List<HomeNavEntry> fiveEntries = <HomeNavEntry>[
        HomeNavEntry(key: 'popular', icon: Icons.home_outlined, selectedIcon: Icons.home, label: '首页'),
        HomeNavEntry(key: 'areas', icon: Icons.apps_outlined, selectedIcon: Icons.apps, label: '分区'),
        HomeNavEntry(key: 'favorites', icon: Icons.favorite_border, selectedIcon: Icons.favorite, label: '关注'),
        HomeNavEntry(key: 'browser', icon: Icons.explore_outlined, selectedIcon: Icons.explore, label: '站点'),
        HomeNavEntry(key: 'settings', icon: Icons.person_outline, selectedIcon: Icons.person, label: '我的'),
      ];
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(420, 900);
      addTearDown(tester.view.reset);
      await pumpBar(
        tester,
        HomeBottomNavStyle.nightDock,
        items: fiveEntries,
        onSelected: (int index) => tapped = index,
      );

      expect(find.byIcon(Icons.grid_view_rounded), findsNothing);
      for (final String label in <String>['首页', '分区', '关注', '站点', '我的']) {
        expect(find.text(label), findsOneWidget, reason: '缺少栏目 $label');
      }
      await tester.tap(find.text('站点'));
      expect(tapped, 3);
      expect(tester.takeException(), isNull);
    });
  });

  group('HomeMobileView 底栏固定', () {
    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/shared_preferences'),
        (call) async => call.method == 'getAll' ? <String, Object>{} : true,
      );
      Get.testMode = true;
    });

    tearDownAll(() async {
      Get.reset();
      await Hive.close();
    });

    testWidgets('键盘弹出时自定义底栏仍固定在屏幕底部，不被顶到键盘上方', (WidgetTester tester) async {
      final Box<dynamic> box = await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
      await HivePrefUtil.init();
      await box.clear();
      if (!Get.isRegistered<SettingsService>()) Get.put(SettingsService(), permanent: true);
      if (!Get.isRegistered<AppSettingsController>()) Get.put(AppSettingsController(), permanent: true);
      if (!Get.isRegistered<PlayerSettingsController>()) Get.put(PlayerSettingsController(), permanent: true);
      if (!Get.isRegistered<ThemeSettingsController>()) Get.put(ThemeSettingsController(), permanent: true);
      if (!Get.isRegistered<DanmakuSettingsController>()) Get.put(DanmakuSettingsController(), permanent: true);
      if (!Get.isRegistered<FontSettingsController>()) Get.put(FontSettingsController(), permanent: true);
      SettingsService.to.theme.bottomNavStyle.value = 'capsule';

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.reset);

      Future<void> pumpWithKeyboard(double keyboardHeight) async {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: const Size(400, 800),
                viewInsets: EdgeInsets.only(bottom: keyboardHeight),
              ),
              child: HomeMobileView(body: const SizedBox.expand(), index: 0, onDestinationSelected: (_) {}),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await pumpWithKeyboard(0);
      expect(find.byType(HomeBottomNavBar), findsOneWidget);
      expect(tester.getBottomLeft(find.byType(HomeBottomNavBar)).dy, 800);

      await pumpWithKeyboard(300);
      // Scaffold 的 body 被压到 500 高，但底栏应仍贴在 800 的屏幕底部（被键盘挡住）。
      expect(tester.getBottomLeft(find.byType(HomeBottomNavBar)).dy, 800);
      expect(tester.getTopLeft(find.byType(HomeBottomNavBar)).dy, greaterThan(500));
      expect(tester.takeException(), isNull);
    });
  });
}
