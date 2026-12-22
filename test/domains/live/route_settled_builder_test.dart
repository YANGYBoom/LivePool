import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/route_settled_builder.dart';

/// 网页播放的平台视图必须等播放页推入转场结束再创建；否则 ArkWeb 在转场期间
/// 同步创建会冻住整段动画，表现就是「点击后卡顿一下再进入播放页」。
void main() {
  testWidgets('转场进行中只显示占位，转场结束后才构建子页面', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (BuildContext context) {
            return Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      PageRouteBuilder<void>(
                        transitionDuration: const Duration(milliseconds: 400),
                        pageBuilder: (BuildContext context, _, _) {
                          return RouteSettledBuilder(
                            placeholder: const Text('loading'),
                            builder: (BuildContext context) => const Text('web'),
                          );
                        },
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            );
          },
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump();
    expect(find.text('loading'), findsOneWidget);
    expect(find.text('web'), findsNothing);

    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('loading'), findsOneWidget, reason: '转场尚未结束时不能创建平台视图');
    expect(find.text('web'), findsNothing);

    await tester.pumpAndSettle();
    expect(find.text('loading'), findsNothing);
    expect(find.text('web'), findsOneWidget);
  });

  testWidgets('没有转场的首屏也至少等一帧，骨架先上屏再创建子页面', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: RouteSettledBuilder(placeholder: Text('loading'), builder: _buildWeb),
      ),
    );
    expect(find.text('loading'), findsOneWidget);
    expect(find.text('web'), findsNothing);

    await tester.pump();
    expect(find.text('loading'), findsNothing);
    expect(find.text('web'), findsOneWidget);
  });

  testWidgets('RouteSettledCallback 在转场结束后只回调一次', (WidgetTester tester) async {
    int calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (BuildContext context) {
            return Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      PageRouteBuilder<void>(
                        transitionDuration: const Duration(milliseconds: 400),
                        pageBuilder: (BuildContext context, _, _) {
                          return RouteSettledCallback(onSettled: () => calls++, child: const Text('page'));
                        },
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            );
          },
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump();
    expect(find.text('page'), findsOneWidget);
    expect(calls, 0, reason: '转场尚未结束时不能启动房间初始化');

    await tester.pump(const Duration(milliseconds: 200));
    expect(calls, 0);

    await tester.pumpAndSettle();
    expect(calls, 1);

    await tester.pump(const Duration(milliseconds: 100));
    expect(calls, 1, reason: '回调只能触发一次');
  });
}

Widget _buildWeb(BuildContext context) => const Text('web');
