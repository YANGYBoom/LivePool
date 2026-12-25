import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/core/widgets/livepool_scroll_physics.dart';
import 'package:livepool/core/widgets/refresh_indicators.dart';
import 'package:livepool/domains/live/presentation/popular/favorite_room_rail.dart';

/// The refresh header used to print "上拉刷新" plus "上次加载时间 10:10" inside
/// the pull area. A short pull covered the first rows with copy, so these tests
/// pin the indicators to icons only and pin the horizontal strips to their own
/// physics so they can never drag the vertical header out sideways.
void main() {
  group('app refresh indicators', () {
    testWidgets('header and footer carry no status text', (tester) async {
      late ClassicHeader header;
      late ClassicFooter footer;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              final indicators = appRefreshIndicators(context);
              header = indicators.header;
              footer = indicators.footer;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(header.showText, isFalse);
      expect(header.showMessage, isFalse);
      expect(footer.showText, isFalse);
      expect(footer.showMessage, isFalse);
      // Icon-only means the pull area no longer reserves room for two text
      // lines; 70 px was the two-line minimum.
      expect(header.triggerOffset, lessThan(70));
      expect(footer.triggerOffset, lessThan(70));
    });

    testWidgets('pulling the list shows an arrow and no copy', (tester) async {
      late ClassicHeader header;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                header = appRefreshIndicators(context).header;
                return EasyRefresh(
                  header: header,
                  triggerAxis: Axis.vertical,
                  onRefresh: () async {},
                  onLoad: null,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: const [SizedBox(height: 600, key: Key('row'))],
                  ),
                );
              },
            ),
          ),
        ),
      );

      // Pull less than the trigger offset so the header stays in its drag
      // state: the arrow is visible, but no refresh task is ever queued (a
      // running task would spin the app status view and its service graph).
      final gesture = await tester.startGesture(const Offset(200, 200));
      await gesture.moveBy(const Offset(0, 50));
      await tester.pump();

      expect(find.byIcon(Icons.arrow_downward_rounded), findsOneWidget);
      // Test builds have no loaded asset bundle, so tr() falls back to the raw
      // key. Either form counts as copy in the pull area, and the old header
      // rendered both the status text and the "last updated" message.
      expect(find.textContaining('refresh_pull_up_to_refresh'), findsNothing);
      expect(find.textContaining('refresh_last_updated_at'), findsNothing);
      expect(find.textContaining('刷新'), findsNothing);
      expect(find.textContaining('加载时间'), findsNothing);

      expect(tester.takeException(), isNull);
      await gesture.up();
      await tester.pumpAndSettle();
    });
  });

  group('footer pull icon', () {
    testWidgets('no more leaves no arrow parked at the bottom', (tester) async {
      final controller = EasyRefreshController(controlFinishLoad: true);
      addTearDown(controller.dispose);
      late ClassicFooter footer;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                footer = appRefreshIndicators(context).footer;
                return EasyRefresh(
                  controller: controller,
                  footer: footer,
                  onLoad: null,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: const [SizedBox(height: 200)],
                  ),
                );
              },
            ),
          ),
        ),
      );

      final context = tester.element(find.byType(EasyRefresh));
      // 拉动时箭头仍要给：它告诉用户「再往上就有内容」。
      final idleIcon = footer.pullIconBuilder!(context, controller.footerState!, 0);
      expect(idleIcon, isA<RotationTransition>());

      // 到底后页脚会按 triggerOffset 常驻展开，此时不能再画那支箭头，
      // 否则列表末尾会多出一个看着像按钮的图标。
      controller.finishLoad(IndicatorResult.noMore);
      // 到底后的收尾动画与 linger 定时器要跑完，否则测试框架会在结尾报
      // 「A Timer is still pending」。这里用长时 pump 把它们清掉。
      await tester.pump(const Duration(seconds: 6));
      final noMoreState = controller.footerState!;
      expect(noMoreState.result, IndicatorResult.noMore);
      final endIcon = footer.pullIconBuilder!(context, noMoreState, 0);
      expect(endIcon, isA<SizedBox>());
      expect((endIcon as SizedBox).child, isNull);
    });
  });

  group('horizontal strips inside a vertical refresh owner', () {
    testWidgets('favourite rail keeps its own bounded physics', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FavoriteRoomRail(
              rooms: [LiveRoom(platform: 'huya', roomId: '1', nick: '主播')],
              onRoomTap: (_) {},
            ),
          ),
        ),
      );

      final list = tester.widget<ListView>(find.byType(ListView));
      expect(list.scrollDirection, Axis.horizontal);
      // Inheriting the refresh physics would let a sideways slide move the
      // vertical header and paint it as a rotated strip of text on the left.
      expect(list.physics, isA<LivePoolBoundedScrollPhysics>());
    });
  });
}