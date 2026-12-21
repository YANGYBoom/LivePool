import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/platform/glass_nav_bar.dart';
import 'package:livepool/core/widgets/toast_util.dart';

void main() {
  group('底部提示给原生底栏让位', () {
    test('鸿蒙上底部提示抬到胶囊上沿之上，其它平台不动', () {
      final inset = resolveNoticeBottomInset();
      expect(inset, greaterThan(GlassNavBar.barHeight));
      expect(inset, GlassNavBar.noticeInset);
      expect(resolveNoticeBottomInset(supported: false), 0);
    });

    test('noticeInset 比列表用的 contentInset 更贴身，但仍越过胶囊上沿', () {
      // contentInset 里含 16vp 滚动余量，提示不需要那么多；
      // 但两者都必须超过 barHeight + bottomMargin。
      final barTop = GlassNavBar.bottomMargin + GlassNavBar.barHeight;
      expect(GlassNavBar.noticeInset, greaterThan(barTop));
      expect(GlassNavBar.noticeInset, lessThan(GlassNavBar.contentInset));
    });
  });

  group('ToastBubble 布局', () {
    Future<void> pumpBubble(
      WidgetTester tester, {
      required Alignment alignment,
      required double bottomInset,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal)),
          home: Scaffold(
            body: Align(
              alignment: alignment,
              child: ToastBubble(msg: '先关注这位主播', alignment: alignment, bottomInset: bottomInset),
            ),
          ),
        ),
      );
    }

    testWidgets('底部提示按传入的让位高度留白，顶部提示不受影响', (tester) async {
      await pumpBubble(tester, alignment: Alignment.bottomCenter, bottomInset: GlassNavBar.noticeInset);
      final bottom = tester.widget<Padding>(find.byType(Padding).first).padding as EdgeInsets;
      // 第一层 Padding 就是 ToastBubble 自己的容器。
      expect(bottom.bottom, GlassNavBar.noticeInset);

      await pumpBubble(tester, alignment: Alignment.topCenter, bottomInset: GlassNavBar.noticeInset);
      final top = tester.widget<Padding>(find.byType(Padding).first).padding as EdgeInsets;
      expect(top.bottom, 12);
    });

    testWidgets('气泡按主题取反色，深浅两套都可读且不溢出', (tester) async {
      for (final brightness in Brightness.values) {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal, brightness: brightness),
            ),
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: const ToastBubble(msg: '已设为重点关注'),
              ),
            ),
          ),
        );
        expect(find.text('已设为重点关注'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('长文本在窄屏 + 大字号下换行不溢出', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal)),
          home: MediaQuery(
            data: const MediaQueryData(size: Size(320, 640), textScaler: TextScaler.linear(2)),
            child: const Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: ToastBubble(msg: '先关注这位主播，才能设为重点关注'),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('错误语气用错误容器色，默认语气仍是反色', (tester) async {
      Future<Color?> backgroundOf(ToastTone tone) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal)),
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: ToastBubble(msg: '缓存操作失败', tone: tone),
              ),
            ),
          ),
        );
        final box = tester.widget<DecoratedBox>(find.byType(DecoratedBox).first);
        return (box.decoration as BoxDecoration).color;
      }

      final colors = ColorScheme.fromSeed(seedColor: Colors.teal);
      expect(await backgroundOf(ToastTone.neutral), colors.inverseSurface);
      expect(await backgroundOf(ToastTone.error), colors.errorContainer);
    });

    testWidgets('错误语气的文字色不落在背景上（对比度可分）', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal)),
          home: const Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ToastBubble(msg: '缓存操作失败', tone: ToastTone.error),
            ),
          ),
        ),
      );
      final text = tester.widget<Text>(find.text('缓存操作失败'));
      final colors = ColorScheme.fromSeed(seedColor: Colors.teal);
      expect(text.style?.color, colors.onErrorContainer);
    });
  });
}