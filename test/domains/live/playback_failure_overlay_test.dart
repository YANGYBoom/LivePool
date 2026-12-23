import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/playback_failure_overlay.dart';

Widget _host(Widget child, {double height = 180}) => MaterialApp(
  home: Scaffold(
    body: SizedBox(width: 320, height: height, child: child),
  ),
);

void main() {
  testWidgets('自动恢复期间显示进度提示且不显示终局失败浮层', (tester) async {
    await tester.pumpWidget(
      _host(
        PlaybackFailureOverlay(
          hasError: false,
          onRetry: () async {},
          recoveringMessage: '网络不稳定，正在切换备用线路（1/2 次）…',
          child: const ColoredBox(color: Colors.black),
        ),
      ),
    );

    expect(find.text('网络不稳定，正在切换备用线路（1/2 次）…'), findsOneWidget);
    expect(find.text('Playback interrupted'), findsNothing);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('终局失败显示具体原因并可手动重试', (tester) async {
    var retries = 0;
    await tester.pumpWidget(
      _host(
        PlaybackFailureOverlay(
          hasError: true,
          failureReason: '播放源已失效，已尝试备用线路和低清晰度（已重试 2 次）',
          recoveringMessage: '不应显示',
          onRetry: () async {
            retries++;
          },
          child: const ColoredBox(color: Colors.black),
        ),
        height: 420,
      ),
    );

    expect(find.text('播放源已失效，已尝试备用线路和低清晰度（已重试 2 次）'), findsOneWidget);
    expect(find.text('不应显示'), findsNothing);
    await tester.ensureVisible(find.text('Retry'));
    await tester.pump();
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(retries, 1);
  });
}
