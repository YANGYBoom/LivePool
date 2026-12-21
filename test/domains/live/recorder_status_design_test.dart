import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/domains/recorder/presentation/widgets/recorder_bounded_scroll.dart';

void main() {
  testWidgets('recorder filters respond to selection in both themes and large text', (tester) async {
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.green, brightness: brightness)),
          home: MediaQuery(
            data: const MediaQueryData(size: Size(360, 800), textScaler: TextScaler.linear(2)),
            child: const DefaultTabController(
              length: 9,
              child: Scaffold(
                body: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: 320,
                    child: RecorderStatusSelector(labels: [
                      '全部', '录制中', '等待开播', '排队中', '重连中', '处理中', '已完成', '失败', '已停止',
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('recorder-status-1')));
      await tester.pumpAndSettle();
      expect(DefaultTabController.of(tester.element(find.byType(RecorderStatusSelector))).index, 1);
      final selectedMaterial = tester.widget<Material>(find.ancestor(
        of: find.byKey(const ValueKey('recorder-status-1')),
        matching: find.byType(Material),
      ).first);
      final colors = Theme.of(tester.element(find.byType(RecorderStatusSelector))).colorScheme;
      expect(selectedMaterial.color, colors.primaryContainer);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
}
