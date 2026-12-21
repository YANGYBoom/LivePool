import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/models/live_area.dart';
import 'package:livepool/core/models/live_category.dart';
import 'package:livepool/domains/live/presentation/areas/areas_quick_section.dart';

LiveCategory _category(String id, String name) => LiveCategory(
  id: id,
  name: name,
  children: <LiveArea>[
    LiveArea(platform: 'douyu', areaId: '${id}_1', areaName: '$name 子分区一'),
    LiveArea(platform: 'douyu', areaId: '${id}_2', areaName: '$name 子分区二'),
  ],
);

void main() {
  final ColorScheme light = ColorScheme.fromSeed(seedColor: const Color(0xFF138FBD));
  final ColorScheme dark = ColorScheme.fromSeed(
    seedColor: const Color(0xFF138FBD),
    brightness: Brightness.dark,
  );

  test('未选中的常用分区磁贴共用同一个底色', () {
    // 这条守的是「四格四色」那个回归：色相轮转会让四块底色各不相同，
    // 整屏像调色板而不是分区入口。
    final colors = <Color>{
      for (var i = 0; i < 4; i++) commonAreaTileBackground(light, selected: false),
    };
    expect(colors, hasLength(1));
  });

  test('选中的磁贴才使用 primaryContainer', () {
    expect(commonAreaTileBackground(light, selected: true), light.primaryContainer);
    expect(commonAreaTileForeground(light, selected: true), light.onPrimaryContainer);
  });

  test('未选中的磁贴不能是 primaryContainer，否则选中态看不出来', () {
    expect(commonAreaTileBackground(light, selected: false), isNot(light.primaryContainer));
    expect(commonAreaTileBackground(dark, selected: false), isNot(dark.primaryContainer));
  });

  test('未选中底色与页面底表面可区分，但不刺眼', () {
    // 磁贴要能从「发现更多」胶囊和页面底色里浮出来一点，又不能变成色块。
    for (final scheme in <ColorScheme>[light, dark]) {
      final tile = commonAreaTileBackground(scheme, selected: false);
      final canvas = scheme.surfaceContainerLow;
      final delta = <double>[
        (tile.r - canvas.r).abs(),
        (tile.g - canvas.g).abs(),
        (tile.b - canvas.b).abs(),
      ].reduce((a, b) => a > b ? a : b);
      expect(delta, greaterThan(0.0));
      expect(delta, lessThan(0.12));
    }
  });

  test('磁贴文字对底色对比度达到可读标准', () {
    for (final scheme in <ColorScheme>[light, dark]) {
      for (final selected in <bool>[true, false]) {
        final ratio = _contrastRatio(
          commonAreaTileForeground(scheme, selected: selected),
          commonAreaTileBackground(scheme, selected: selected),
        );
        expect(ratio, greaterThanOrEqualTo(4.5));
      }
    }
  });

  testWidgets('四块磁贴渲染后底色一致', (tester) async {
    final categories = <LiveCategory>[
      _category('a', '网游竞技'),
      _category('b', '娱乐天地'),
      _category('c', '颜值'),
      _category('d', '手游休闲'),
      _category('e', '科技文化'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorScheme: light),
        home: Scaffold(
          body: SingleChildScrollView(
            child: AreasQuickSection(
              categories: categories,
              selectedIndex: -1,
              onSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final decorations = tester
        .widgetList<DecoratedBox>(
          find.descendant(of: find.byType(AreasQuickSection), matching: find.byType(DecoratedBox)),
        )
        .map((box) => (box.decoration as BoxDecoration).color)
        .whereType<Color>()
        .toList();

    expect(decorations.length, greaterThanOrEqualTo(4));
    // The first four decorative tiles must all share one colour.
    expect(decorations.take(4).toSet(), hasLength(1));
    expect(tester.takeException(), isNull);
  });
}

/// WCAG relative-luminance contrast ratio.
double _contrastRatio(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  final lighter = la > lb ? la : lb;
  final darker = la > lb ? lb : la;
  return (lighter + 0.05) / (darker + 0.05);
}

double _luminance(Color color) {
  double channel(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(color.r) + 0.7152 * channel(color.g) + 0.0722 * channel(color.b);
}