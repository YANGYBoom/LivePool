import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/config/danmaku_settings_controller.dart';
import 'package:livepool/core/config/font_settings_controller.dart';
import 'package:livepool/core/config/settings_service.dart';
import 'package:livepool/core/config/theme_settings_controller.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/core/widgets/app_status_view.dart';
import 'package:livepool/get/get.dart';

void _ensureControllers() {
  Get.delete<SettingsService>(force: true);
  Get.delete<FontSettingsController>(force: true);
  Get.delete<ThemeSettingsController>(force: true);
  Get.put(SettingsService(), permanent: true);
  if (!Get.isRegistered<DanmakuSettingsController>()) {
    Get.put(DanmakuSettingsController(), permanent: true);
  }
  Get.put(FontSettingsController(), permanent: true);
  final themeSettings = Get.put(ThemeSettingsController(), permanent: true);
  // Default style may be a no-op SizedBox; pick one that always renders.
  themeSettings.loadingStyle.value = 'spinningCircle';
}

Future<void> _pumpLoading(WidgetTester tester, {required Brightness brightness, String? title}) async {
  _ensureControllers();
  await tester.pumpWidget(
    EasyLocalization(
      supportedLocales: const [Locale('zh'), Locale('en')],
      path: 'assets/translations',
      fallbackLocale: const Locale('zh'),
      startLocale: const Locale('zh'),
      child: GetMaterialApp(
        locale: const Locale('zh'),
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue, brightness: brightness),
        ),
        home: Scaffold(
          body: AppStatusView(type: AppStatusType.loading, title: title),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/shared_preferences'),
      (call) async => call.method == 'getAll' ? <String, Object>{} : true,
    );
    await EasyLocalization.ensureInitialized();
    await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
    Get.testMode = true;
  });

  tearDownAll(() async {
    await Hive.close();
  });

  for (final brightness in Brightness.values) {
    testWidgets('loading status exposes a screen-reader label in ${brightness.name} theme', (tester) async {
      await _pumpLoading(tester, brightness: brightness);

      expect(find.bySemanticsLabel(RegExp(r'.+')), findsWidgets);
      expect(find.bySemanticsLabel('status_retry_button'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('loading status uses the caller label when provided', (tester) async {
    await _pumpLoading(tester, brightness: Brightness.light, title: '正在搜索直播间');

    expect(find.bySemanticsLabel('正在搜索直播间'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('empty and error status messages remain scrollable at 3x text on a narrow screen', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 420);
    addTearDown(tester.view.reset);
    var retried = 0;

    for (final brightness in Brightness.values) {
      for (final type in [AppStatusType.empty, AppStatusType.error]) {
        _ensureControllers();
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('zh'), Locale('en')],
            path: 'assets/translations',
            fallbackLocale: const Locale('zh'),
            startLocale: const Locale('zh'),
            child: GetMaterialApp(
              locale: const Locale('zh'),
              theme: ThemeData(
                colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue, brightness: brightness),
              ),
              home: MediaQuery(
                data: const MediaQueryData(size: Size(320, 420), textScaler: TextScaler.linear(3)),
                child: Scaffold(
                  body: SingleChildScrollView(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 420),
                      child: AppStatusView(
                        type: type,
                        title: '当前平台暂时没有找到符合条件的直播间',
                        subtitle: '请检查网络连接与平台状态，稍后重试或切换到其他已启用的平台继续搜索。',
                        buttonText: '重新连接并加载搜索结果',
                        onButtonPressed: () => retried++,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.text('重新连接并加载搜索结果'));
        await tester.tap(find.text('重新连接并加载搜索结果'));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }

    expect(retried, 4);
  });
}
