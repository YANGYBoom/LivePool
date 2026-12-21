import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/widgets/search_button.dart' show SearchEntryButton, searchEntryHeightFor;

void main() {
  testWidgets('shared search entry scales its touch target and remains readable in both themes', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    var opened = 0;

    for (final brightness in Brightness.values) {
      double? previousHeight;
      for (final scale in [1.0, 2.0]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal, brightness: brightness),
            ),
            home: MediaQuery(
              data: MediaQueryData(size: const Size(320, 640), textScaler: TextScaler.linear(scale)),
              child: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(16),
                  child: SearchEntryButton(label: '搜索主播、直播间或分区内容', onPressed: () => opened++),
                ),
              ),
            ),
          ),
        );

        final height = tester.getSize(find.byKey(const ValueKey('search-entry-button'))).height;
        expect(height, greaterThanOrEqualTo(searchEntryHeightFor(tester.element(find.byType(SearchEntryButton)))));
        expect(height, greaterThanOrEqualTo(48));
        if (previousHeight != null) expect(height, greaterThan(previousHeight));
        previousHeight = height;
        await tester.tap(find.byKey(const ValueKey('search-entry-button')));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }

    expect(opened, 4);
  });
}
