import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/widgets/scrollable_tab_bar.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_dropdown_selector.dart';

/// The areas page stacks a search entry and a platform strip. Both must start
/// on the same vertical line, otherwise the strip reads as pushed right.
///
/// The regression this guards: the page wrapped the strip in its own
/// `Padding(horizontal: 16)` on top of the 16 px gutter the strip already
/// applies inside its `TabBar`, so the first chip landed at 32 px against the
/// search box's 16 px.
void main() {
  /// The selected chip of the platform strip: the first rounded container
  /// inside the `TabBar`. Measuring the `TabBar` itself is useless because it
  /// always spans the full width.
  Finder firstChip() => find
      .descendant(of: find.byType(TabBar), matching: find.byType(Container))
      .first;

  List<Site> fixtureSites() => [
    Site(id: Sites.douyuSite, liveSite: Sites.of(Sites.douyuSite).liveSite, logo: '', name: '斗鱼'),
    Site(id: Sites.huyaSite, liveSite: Sites.of(Sites.huyaSite).liveSite, logo: '', name: '虎牙'),
  ];

  testWidgets('chip aligns with the page gutter when the caller adds no inset', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    final sites = fixtureSites();
    final controller = TabController(length: sites.length, vsync: tester);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue)),
        home: Scaffold(
          body: Column(
            children: [
              // Stands in for the search entry, which the areas page insets by
              // 16 via its own Padding.
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: SizedBox(key: ValueKey('search-block'), height: 40, width: double.infinity),
              ),
              // vertical spacing only - no horizontal inset, matching areas_page.
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 8, 0, 0),
                child: PlatformDropdownSelector(sites: sites, controller: controller),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final searchLeft = tester.getRect(find.byKey(const ValueKey('search-block'))).left;
    final chipLeft = tester.getRect(firstChip()).left;

    expect(searchLeft, 16.0);
    // The strip's own gutter is the page's gutter. They must be identical.
    expect(chipLeft, searchLeft);
    expect(PlatformDropdownSelector.contentInset, 16.0);

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  testWidgets('the strip still applies its gutter when dropped in bare', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    final sites = fixtureSites();
    final controller = TabController(length: sites.length, vsync: tester);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PlatformDropdownSelector(sites: sites, controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    // popular_page / favorite_page / favorite_areas_page rely on this: they
    // drop the strip in with no wrapper and would hug the edge without it.
    expect(tester.getRect(firstChip()).left, PlatformDropdownSelector.contentInset);

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  testWidgets('wide layout keeps the same single gutter', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 800);
    addTearDown(tester.view.reset);

    final sites = fixtureSites();
    final controller = TabController(length: sites.length, vsync: tester);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PlatformDropdownSelector(sites: sites, controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.getRect(firstChip()).left, 16.0);
    expect(find.byType(ScrollableTabBar), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });
}