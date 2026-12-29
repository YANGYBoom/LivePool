import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/config/theme_settings_controller.dart';
import 'package:livepool/core/consts/app_consts.dart';
import 'package:livepool/features/home/home_bottom_nav.dart';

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

  group('页面设计设置', () {
    test('经典 / 夜场可识别，未知值回退经典', () {
      expect(ThemeSettingsController.normalizePageDesign('nightHall'), AppConsts.pageDesignNightHall);
      expect(ThemeSettingsController.normalizePageDesign('NIGHTHALL'), AppConsts.pageDesignNightHall);
      expect(ThemeSettingsController.normalizePageDesign('classic'), AppConsts.pageDesignClassic);
      expect(ThemeSettingsController.normalizePageDesign('nope'), AppConsts.pageDesignClassic);
      expect(AppConsts.pageDesignKeys, <String>['classic', 'nightHall']);
    });
  });

  group('HomeBottomNavBar', () {
    const List<HomeNavEntry> entries = <HomeNavEntry>[
      HomeNavEntry(key: 'popular', icon: Icons.home_outlined, selectedIcon: Icons.home, label: '首页'),
      HomeNavEntry(key: 'areas', icon: Icons.apps_outlined, selectedIcon: Icons.apps, label: '分区'),
      HomeNavEntry(key: 'favorites', icon: Icons.favorite_border, selectedIcon: Icons.favorite, label: '关注'),
      HomeNavEntry(key: 'settings', icon: Icons.person_outline, selectedIcon: Icons.person, label: '我的'),
    ];

    for (final HomeBottomNavStyle style in HomeBottomNavStyle.values) {
      testWidgets('$style 渲染全部栏目并能回传点击', (WidgetTester tester) async {
        int? tapped;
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
                      entries: entries,
                      selectedIndex: 0,
                      onSelected: (int index) => tapped = index,
                      onMultiview: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        // 选中项始终带文字标签，未选中项至少能看到图标（液态玻璃只留图标）。
        expect(find.text('首页'), findsOneWidget);
        // 极简文字没有图标，其余两种样式图标在；点选未选中的「分区」应回传索引 1。
        final Finder target = find.text('分区').evaluate().isNotEmpty
            ? find.text('分区')
            : find.byIcon(Icons.apps_outlined);
        await tester.tap(target);
        expect(tapped, 1);
      });
    }

    testWidgets('细胶囊样式在多画面关闭时不显示悬浮按钮', (WidgetTester tester) async {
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
                    style: HomeBottomNavStyle.capsule,
                    entries: entries,
                    selectedIndex: 0,
                    onSelected: (_) {},
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.byIcon(Icons.grid_view_rounded), findsNothing);
    });

    testWidgets('夜场 dock 居中按钮触发多画面入口', (WidgetTester tester) async {
      bool opened = false;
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
                    style: HomeBottomNavStyle.nightDock,
                    entries: entries,
                    selectedIndex: 0,
                    onSelected: (_) {},
                    onMultiview: () => opened = true,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.byIcon(Icons.grid_view_rounded));
      expect(opened, isTrue);
    });

    testWidgets('夜场 dock 五个栏目时多画面按钮不遮挡栏目', (WidgetTester tester) async {
      bool opened = false;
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
                    style: HomeBottomNavStyle.nightDock,
                    entries: fiveEntries,
                    selectedIndex: 0,
                    onSelected: (_) {},
                    onMultiview: () => opened = true,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      final Rect fab = tester.getRect(find.byIcon(Icons.grid_view_rounded));
      for (final String label in <String>['首页', '分区', '关注', '站点', '我的']) {
        final Rect item = tester.getRect(find.text(label));
        expect(item.overlaps(fab), isFalse, reason: '多画面按钮压住了「$label」');
      }
      await tester.tap(find.byIcon(Icons.grid_view_rounded));
      expect(opened, isTrue);
    });

    testWidgets('细胶囊样式的悬浮按钮触发多画面入口', (WidgetTester tester) async {
      bool opened = false;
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
                    style: HomeBottomNavStyle.capsule,
                    entries: entries,
                    selectedIndex: 0,
                    onSelected: (_) {},
                    onMultiview: () => opened = true,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.byIcon(Icons.grid_view_rounded));
      expect(opened, isTrue);
    });
  });
}
