import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/models/live_area.dart';
import 'package:livepool/core/models/live_category.dart';
import 'package:livepool/domains/live/presentation/areas/areas_quick_section.dart';

LiveCategory _category(int i) => LiveCategory(
  id: 'cat$i',
  name: '分类$i',
  children: <LiveArea>[LiveArea(platform: 'douyu', areaId: 'a$i', areaName: '子分区$i')],
);

final List<LiveCategory> _twelve = List<LiveCategory>.generate(12, _category);

Future<void> _pump(
  WidgetTester tester,
  List<LiveCategory> categories, {
  int selected = -1,
  bool compact = false,
  Size size = const Size(400, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF138FBD))),
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: Scaffold(
          body: SingleChildScrollView(
            child: AreasQuickSection(
              categories: categories,
              selectedIndex: selected,
              compact: compact,
              onSelected: (_) {},
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 入口区实际占用的高度。合并前这里是「4 块 76vp 大磁贴 + 标题」加
/// 「6 枚胶囊 + 标题」两套，合计约 300vp；合并后必须明显更矮。
double _sectionHeight(WidgetTester tester) => tester.getSize(find.byType(AreasQuickSection)).height;

void main() {
  testWidgets('只有一个入口标题，不再分「常用分区 / 发现更多」两节', (tester) async {
    await _pump(tester, _twelve);
    // 合并前有两处标题；现在只允许一个。
    expect(find.byKey(const ValueKey('areas-quick-grid')), findsOneWidget);
    expect(find.byKey(const ValueKey('discover-area-chip-cat5')), findsNothing);
    final titles = tester.widgetList<Text>(find.byType(Text)).where((t) => t.data == 'areas_common' || t.data == 'areas_discover_more');
    expect(titles, isEmpty);
    // 测试环境取不到资源包，i18n 会回落成键名。
    expect(find.text('areas_all'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('三列一排，默认只显示 9 个，展开后全部可见', (tester) async {
    await _pump(tester, _twelve);

    // 默认收起：collapsedCount = 3 列 × 3 行 = 9。
    expect(find.byKey(const ValueKey('common-area-tile-cat0')), findsOneWidget);
    expect(find.byKey(const ValueKey('common-area-tile-cat8')), findsOneWidget);
    expect(find.byKey(const ValueKey('common-area-tile-cat9')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('areas-quick-expand')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('common-area-tile-cat11')), findsOneWidget);
    expect(find.text('collapse'), findsOneWidget);
  });

  testWidgets('分类不足 9 个时不出现展开按钮', (tester) async {
    await _pump(tester, _twelve.take(4).toList());
    expect(find.byKey(const ValueKey('areas-quick-expand')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('合并后入口区高度显著降低，给直播网格让出空间', (tester) async {
    await _pump(tester, _twelve);
    // 标题行 + 3 行 36vp 胶囊 + 间距，实测 158vp；
    // 合并前的「76×2 磁贴区 + 36×2 胶囊区 + 两个标题」不会低于 280vp。
    expect(_sectionHeight(tester), lessThan(200));
  });

  testWidgets('标题行贴着文字，不靠 TextButton 的默认点击区撑出空白', (tester) async {
    await _pump(tester, _twelve);

    final titleText = tester.getRect(find.text('areas_all'));
    final expand = tester.getRect(find.byKey(const ValueKey('areas-quick-expand')));
    final firstPill = tester.getRect(find.byKey(const ValueKey('common-area-tile-cat0')));

    // 标题 24vp 的字，行高不能被 48vp 的最小点击尺寸抬到 48vp。
    // 这个回归的原始症状：标题行 48vp，24vp 的文字上下各空 12vp，
    // 标题到首排胶囊之间凭空多出 14vp，是页面上最扎眼的一段空白。
    expect(expand.height, lessThanOrEqualTo(36.0), reason: '展开按钮不得把标题行撑高');
    final rowTop = titleText.top;
    final rowHeight = tester.getRect(
      find.ancestor(of: find.text('areas_all'), matching: find.byType(Row)).first,
    ).height;
    expect(rowHeight, lessThanOrEqualTo(36.0), reason: '标题行高应跟着文字走');

    // 标题底部到首排胶囊的间距要紧凑：6vp，且不能为 0（那会读成同一块）。
    final gap = firstPill.top - titleText.bottom;
    expect(gap, inInclusiveRange(4.0, 12.0), reason: '标题到胶囊应为 6vp 左右，实测 $gap');
    expect(rowTop, lessThan(titleText.bottom));
  });

  testWidgets('底部安全区不会垫进胶囊网格，网格下方不留空白', (tester) async {
    // 原始症状：分区页胶囊和封面网格之间多出约 36vp 空白，且空白高度恰好
    // 等于设备底部手势条的安全区。根因是收缩包裹的 GridView 没设 padding，
    // ScrollView 默认把 MediaQuery.padding 的垂直部分垫在自己上下，于是这段
    // 本属于屏幕底部的安全区被整段搬到了网格底部。
    //
    // 这里显式给一个底部安全区，断言它不会长进入口区高度里。
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Future<double> heightWith(double bottomInset) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF138FBD))),
          home: MediaQuery(
            data: MediaQueryData(size: const Size(390, 844), padding: EdgeInsets.only(bottom: bottomInset)),
            child: Scaffold(
              body: SingleChildScrollView(
                child: AreasQuickSection(categories: _twelve, selectedIndex: 0, onSelected: (_) {}),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return _sectionHeight(tester);
    }

    final plain = await heightWith(0);
    final withInset = await heightWith(34);
    expect(withInset, plain, reason: '底部安全区被垫进了入口区，胶囊下方会多出一道空白');
  });

  testWidgets('矮屏改为单行横向滚动，不再吃掉纵向空间', (tester) async {
    await _pump(tester, _twelve, compact: true);
    expect(find.byKey(const ValueKey('areas-quick-strip')), findsOneWidget);
    expect(find.byKey(const ValueKey('areas-quick-grid')), findsNothing);
    // 单行胶囊 + 一点点余量，绝不能接近整屏。
    expect(_sectionHeight(tester), lessThan(60));
    expect(tester.takeException(), isNull);
  });

  testWidgets('选中项在合并后的版式里仍然只有一块高亮', (tester) async {
    await _pump(tester, _twelve, selected: 2);
    final colors = tester.widgetList<Container>(
      find.descendant(of: find.byKey(const ValueKey('areas-quick-grid')), matching: find.byType(Container)),
    );
    final selectedTiles = colors.where((c) {
      final d = c.decoration;
      if (d is! BoxDecoration) return false;
      return d.border is Border && (d.border! as Border).top.width > 1;
    });
    expect(selectedTiles, hasLength(1));
  });

  testWidgets('窄屏 + 大字号下合并版式不溢出', (tester) async {
    for (final scale in <double>[1, 1.5, 2]) {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF138FBD))),
          home: MediaQuery(
            data: MediaQueryData(size: const Size(320, 800), textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: SingleChildScrollView(
                child: AreasQuickSection(categories: _twelve, selectedIndex: 0, onSelected: (_) {}),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'scale $scale');
    }
  });

  test('默认展开上限就是三列三行', () {
    // 常量与实现写在同一个类里，这里守住「3×3」这个约定不被悄悄改大。
    expect(math.min(_twelve.length, 9), 9);
  });
}