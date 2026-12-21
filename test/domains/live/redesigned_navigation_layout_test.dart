import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/consts/app_consts.dart';
import 'package:livepool/core/config/room_card_settings_controller.dart';
import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:livepool/domains/live/presentation/widgets/room_card_layout.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/core/widgets/scrollable_tab_bar.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_dropdown_selector.dart';
import 'package:livepool/domains/live/presentation/search/search_platform_strip.dart';
import 'package:livepool/domains/live/presentation/favorite/favorite_page.dart';
import 'package:livepool/domains/live/presentation/tags/live_tag.dart';
import 'package:livepool/get/get.dart';

void main() {
  testWidgets('favorite tags preserve reactive selection in both themes', (tester) async {
    for (final brightness in Brightness.values) {
      final tags = <LiveTag>[LiveTag(id: 'fixture', name: '游戏')].obs;
      final selected = ''.obs;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(seedColor: Colors.green, brightness: brightness),
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: FavoriteTagStrip(
                tags: tags,
                selectedTagId: selected,
                allLabel: '全部',
                labelStyle: const TextStyle(fontSize: 12),
                onSelected: (id) => selected.value = id,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('favorite_tag_fixture')));
      await tester.pumpAndSettle();
      expect(selected.value, 'fixture');
      expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('favorite_tag_fixture'))).selected, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      tags.close();
      selected.close();
    }
  });

  testWidgets('favorite tags scroll and remain tappable on a narrow screen with very large text', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    final tags = <LiveTag>[
      LiveTag(id: 'music', name: '音乐现场与演出'),
      LiveTag(id: 'games', name: '游戏与电子竞技'),
      LiveTag(id: 'outdoor', name: '户外与旅行直播'),
    ].obs;
    final selected = ''.obs;

    for (final brightness in Brightness.values) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal, brightness: brightness),
          ),
          home: MediaQuery(
            data: const MediaQueryData(size: Size(320, 640), textScaler: TextScaler.linear(3)),
            child: Scaffold(
              body: SizedBox(
                width: 320,
                child: FavoriteTagStrip(
                  tags: tags,
                  selectedTagId: selected,
                  allLabel: '全部',
                  labelStyle: const TextStyle(fontSize: 12),
                  onSelected: (id) => selected.value = id,
                ),
              ),
            ),
          ),
        ),
      );

      expect(tester.getSize(find.byKey(const ValueKey('favorite_tag_strip'))).height, greaterThan(60));
      await tester.drag(find.byType(ListView), const Offset(-1600, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('favorite_tag_outdoor')));
      await tester.pumpAndSettle();
      expect(selected.value, 'outdoor');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }

    tags.close();
    selected.close();
  });

  testWidgets('search platform chips fit larger text and remain selectable in both themes', (tester) async {
    for (final brightness in Brightness.values) {
      var selected = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(seedColor: Colors.green, brightness: brightness),
          ),
          home: MediaQuery(
            data: const MediaQueryData(size: Size(360, 800), textScaler: TextScaler.linear(2)),
            child: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) => Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: 360,
                    child: SearchPlatformStrip(
                      labels: const ['全部', '斗鱼'],
                      logos: const ['', ''],
                      selectedIndex: selected,
                      onSelected: (index) => setState(() => selected = index),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.getSize(find.byType(SearchPlatformStrip)).height, greaterThan(searchPlatformStripHeight));
      await tester.tap(find.byKey(const ValueKey('search-platform-1')));
      await tester.pumpAndSettle();
      expect(selected, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('platform labels remain visible at startup and after selection in both themes', (tester) async {
    final sites = List.generate(
      8,
      (index) => Site(
        id: 'layout_fixture_$index',
        liveSite: Sites.of(Sites.bilibiliSite).liveSite,
        logo: '',
        name: ['哔哩哔哩', '斗鱼', '虎牙', '抖音', '快手', '网易CC', 'Twitch', 'SOOP'][index],
      ),
    );
    for (final brightness in Brightness.values) {
      for (final scale in [1.0, 2.0]) {
        final controller = TabController(length: 8, vsync: tester);
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              colorScheme: ColorScheme.fromSeed(seedColor: Colors.green, brightness: brightness),
            ),
            home: MediaQuery(
              data: MediaQueryData(size: const Size(360, 800), textScaler: TextScaler.linear(scale)),
              child: Scaffold(
                body: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: 360,
                    child: PlatformDropdownSelector(sites: sites, controller: controller),
                  ),
                ),
              ),
            ),
          ),
        );
        controller.index = 0;
        await tester.pumpAndSettle();
        final firstLabel = tester.getRect(find.text('哔哩哔哩'));
        expect(firstLabel.left, greaterThanOrEqualTo(16));
        expect(firstLabel.right, lessThanOrEqualTo(308));
        controller.animateTo(7);
        await tester.pumpAndSettle();
        final selected = tester.getRect(find.text('SOOP'));
        expect(selected.left, greaterThanOrEqualTo(16));
        expect(selected.right, lessThanOrEqualTo(312));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
      }
    }
  });

  testWidgets('platform tabs do not paint a second rectangular selected overlay', (tester) async {
    final sites = List.generate(
      3,
      (index) => Site(
        id: 'overlay_fixture_$index',
        liveSite: Sites.of(Sites.bilibiliSite).liveSite,
        logo: '',
        name: ['哔哩哔哩', '斗鱼', '虎牙'][index],
      ),
    );
    final controller = TabController(length: sites.length, vsync: tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlatformDropdownSelector(sites: sites, controller: controller),
        ),
      ),
    );

    final tabInkWells = tester.widgetList<InkWell>(
      find.descendant(of: find.byType(TabBar), matching: find.byType(InkWell)),
    );
    expect(tabInkWells, isNotEmpty);
    for (final ink in tabInkWells) {
      expect(ink.overlayColor?.resolve(<WidgetState>{WidgetState.selected}), Colors.transparent);
      expect(ink.splashFactory, same(NoSplash.splashFactory));
    }

    final chipDecorations = tester
        .widgetList<Container>(find.descendant(of: find.byType(TabBar), matching: find.byType(Container)))
        .map((container) => container.decoration)
        .whereType<BoxDecoration>()
        .toList();
    expect(chipDecorations, isNotEmpty);
    expect(chipDecorations.first.borderRadius, BorderRadius.circular(20));
    final colors = Theme.of(tester.element(find.byType(PlatformDropdownSelector))).colorScheme;
    expect(chipDecorations.first.color, colors.primaryContainer);
    expect(chipDecorations[1].color, colors.surfaceContainerLow);

    // Both self-drawn-selection tab strips (platform filter and area category)
    // share these helpers; a rectangular selected overlay must never appear.
    expect(ScrollableTabBar.noSelectionOverlay.resolve(<WidgetState>{WidgetState.selected}), Colors.transparent);
    expect(ScrollableTabBar.noSelectionSplash, same(NoSplash.splashFactory));

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  test('mobile navigation preserves custom order and legacy enum indexes', () {
    final legacy = ['favorites', 'record', 'areas', 'popular', 'settings'];
    expect(HomeMenu.mobileIds(legacy), ['favorites', 'areas', 'popular', 'settings']);
    expect(legacy, ['favorites', 'record', 'areas', 'popular', 'settings']);
    expect(HomeMenu.record.index, 3);
    expect(HomeMenu.settings.index, 4);
  });

  test('mobile navigation remains usable with recording-only or corrupt storage', () {
    expect(HomeMenu.mobileIds(['record', 'settings']), ['popular', 'settings']);
    expect(HomeMenu.mobileIds(['unknown', 'areas', 'areas', 'settings']), ['areas', 'settings']);
    expect(HomeMenu.mobileIds([]), ['popular', 'settings']);
  });

  test('browser navigation can be enabled, disabled, and reordered while My stays pinned', () {
    expect(HomeMenu.browser.isPinned, isFalse);
    expect(AppSettingsController.normalizeMenuIds(['browser', 'areas', 'settings']), ['browser', 'areas', 'settings']);
    expect(AppSettingsController.normalizeMenuIds(['areas', 'browser', 'settings']), ['areas', 'browser', 'settings']);
    expect(AppSettingsController.normalizeMenuIds(['areas', 'settings']), ['areas', 'settings']);
    expect(HomeMenu.mobileIds(['browser', 'areas', 'settings']), ['browser', 'areas', 'settings']);
  });

  test('cover grids reserve one title line at accessibility text scales', () {
    for (final dense in [true, false]) {
      for (final scale in [1.0, 1.5, 2.0, 3.0]) {
        const width = 160.0;
        final extent = RoomCardLayoutMetrics.gridMainAxisExtent(
          itemWidth: width,
          appearance: RoomCardAppearance.standard,
          dense: dense,
          textScaler: TextScaler.linear(scale),
        );
        final textHeight = (dense ? 13.5 : 15) * scale * 1.35 + (dense ? 12 : 13) * scale * 1.2;
        expect(extent - width * 9 / 16, greaterThanOrEqualTo(textHeight + 16));
      }
    }
  });

  test('compact layout keeps one title line and omits cover geometry', () {
    final extent = RoomCardLayoutMetrics.gridMainAxisExtent(
      itemWidth: 160,
      appearance: RoomCardAppearance.compact,
      dense: true,
      textScaler: TextScaler.linear(2),
    );
    expect(
      extent,
      RoomCardLayoutMetrics.compactHeight(
        appearance: RoomCardAppearance.compact,
        dense: true,
        textScaler: TextScaler.linear(2),
      ),
    );
    expect(extent, lessThan(100));
  });
}
