import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/features/settings/pages/font_family_manager_page.dart' show FontUninstallConfirmationDialog;

void main() {
  for (final locale in const [Locale('zh'), Locale('en')]) {
    for (final brightness in Brightness.values) {
      testWidgets('font confirmation handles long text at narrow width in ${locale.languageCode}/${brightness.name}', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 420);
        addTearDown(tester.view.reset);
        var decision = -1;
        final isChinese = locale.languageCode == 'zh';
        final message = isChinese
            ? '将删除“Test Font”字体文件；如果应用或弹幕正在使用，将恢复对应的系统默认字体。此操作不会影响其他已下载字库。'
            : 'This removes the “Test Font” font files. If the app or danmaku uses it, that setting returns to the system default. Other downloaded fonts are not affected.';

        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            theme: ThemeData(
              colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal, brightness: brightness),
            ),
            home: MediaQuery(
              data: const MediaQueryData(size: Size(320, 420), textScaler: TextScaler.linear(2)),
              child: Builder(
                builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => FontUninstallConfirmationDialog(
                        title: isChinese ? '删除已下载字体？' : 'Delete downloaded font?',
                        message: message,
                        cancelLabel: isChinese ? '取消' : 'Cancel',
                        confirmLabel: isChinese ? '删除' : 'Delete',
                        onCancel: () {
                          decision = 0;
                          Navigator.of(context, rootNavigator: true).pop();
                        },
                        onConfirm: () {
                          decision = 1;
                          Navigator.of(context, rootNavigator: true).pop();
                        },
                      ),
                    ),
                    child: const Text('Open confirmation'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open confirmation'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('font-uninstall-confirmation')), findsOneWidget);
        expect(find.textContaining('Test Font'), findsOneWidget);
        expect(tester.getSize(find.byKey(const ValueKey('font-uninstall-cancel'))).height, greaterThanOrEqualTo(48));
        expect(tester.getSize(find.byKey(const ValueKey('font-uninstall-confirm'))).height, greaterThanOrEqualTo(48));
        expect(tester.takeException(), isNull);

        await tester.tap(find.byKey(const ValueKey('font-uninstall-cancel')));
        await tester.pumpAndSettle();
        expect(decision, 0);

        await tester.tap(find.text('Open confirmation'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const ValueKey('font-uninstall-confirm')));
        await tester.tap(find.byKey(const ValueKey('font-uninstall-confirm')));
        await tester.pumpAndSettle();
        expect(decision, 1);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
