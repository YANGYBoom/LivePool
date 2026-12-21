import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/widgets/menu_button.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/resolution_selector/playback_choice_button.dart';

void main() {
  testWidgets('quality and line actions keep readable themed touch targets at narrow widths', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    addTearDown(tester.view.reset);

    for (final brightness in Brightness.values) {
      var tapped = false;
      final theme = ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal, brightness: brightness),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: MediaQuery(
            data: const MediaQueryData(size: Size(320, 720), textScaler: TextScaler.linear(2)),
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 156,
                  child: PlaybackChoiceButton(
                    key: const ValueKey('playback-choice'),
                    icon: Icons.high_quality_rounded,
                    label: '蓝光 1080p',
                    tooltip: '选择画质',
                    onPressed: () => tapped = true,
                    showProgress: true,
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      final choice = find.byKey(const ValueKey('playback-choice'));
      // The chip paints one filled surface; the row around it stays the
      // tappable region, so the 44dp minimum holds even at 2x text.
      expect(tester.getSize(choice).height, greaterThanOrEqualTo(kMinInteractiveDimension));
      expect(find.byTooltip('选择画质'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(TextButton), findsNothing);

      final semantics = tester.getSemantics(choice);
      expect(semantics.label, '选择画质');
      expect(semantics.value, '蓝光 1080p');
      expect(semantics.flagsCollection.isButton, isTrue);

      await tester.tap(choice);
      expect(tapped, isTrue);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('disabled choice stays visible but stops responding', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 156,
              child: PlaybackChoiceButton(
                key: const ValueKey('playback-choice-disabled'),
                icon: Icons.route_rounded,
                label: '线路1',
                tooltip: '选择线路',
                onPressed: null,
              ),
            ),
          ),
        ),
      ),
    );

    final choice = find.byKey(const ValueKey('playback-choice-disabled'));
    expect(choice, findsOneWidget);
    expect(tester.getSize(choice).height, greaterThanOrEqualTo(kMinInteractiveDimension));
    expect(tester.getSemantics(choice).flagsCollection.isEnabled.toBoolOrNull(), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('choice chip wrapped in a popup menu opens the menu on tap', (tester) async {
    // PlaybackChoiceButton carries its own InkWell. Without IgnorePointer the
    // inner tap wins and the surrounding PopupMenuButton never opens — that
    // regression made the quality and line chips look dead on device.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PopupMenuButton<int>(
              key: const ValueKey('quality-popup'),
              itemBuilder: (_) => <PopupMenuEntry<int>>[
                const PopupMenuItem<int>(value: 0, child: Text('原画1080P60')),
              ],
              onSelected: (_) {},
              child: IgnorePointer(
                child: PlaybackChoiceButton(
                  key: ValueKey('quality-chip'),
                  icon: Icons.high_quality_rounded,
                  label: '原画1080P60',
                  tooltip: '选择画质',
                  onPressed: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );

    // 点击外层 PopupMenuButton：内层 chip 被 IgnorePointer 屏蔽命中是正常的。
    await tester.tap(find.byKey(const ValueKey('quality-popup')));
    await tester.pumpAndSettle();

    expect(find.byWidgetPredicate((widget) => widget is PopupMenuItem<int>), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('anchored menu constraints leave room above the bottom edge', () {
    const media = MediaQueryData(
      size: Size(390, 844),
      viewInsets: EdgeInsets.only(bottom: 300),
    );
    final constraints = anchoredMenuConstraintsFor(media);
    expect(constraints.maxHeight, 844 - 300 - kAnchoredMenuBottomClearance);
  });
}