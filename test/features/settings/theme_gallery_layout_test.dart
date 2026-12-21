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
import 'package:livepool/core/theme/theme.dart';
import 'package:livepool/features/settings/pages/theme_gallery_page.dart';
import 'package:livepool/get/get.dart';

/// Layout guard for the appearance screen once the palette count passed six.
///
/// Twelve tiles in two columns is a long scroll, and each tile draws a
/// miniature with fixed paddings - the exact shape that overflows silently.
/// This pumps the real page at the narrowest common width and fails on any
/// RenderFlex overflow.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/shared_preferences'),
      (call) async => call.method == 'getAll' ? <String, Object>{} : true,
    );
    await EasyLocalization.ensureInitialized();
    Get.testMode = true;
  });

  tearDownAll(() async {
    await Hive.close();
  });

  testWidgets('360dp 下 12 套配色卡全部渲染且无溢出', (tester) async {
    await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();

    if (!Get.isRegistered<SettingsService>()) Get.put(SettingsService(), permanent: true);
    if (!Get.isRegistered<DanmakuSettingsController>()) Get.put(DanmakuSettingsController(), permanent: true);
    if (!Get.isRegistered<FontSettingsController>()) Get.put(FontSettingsController(), permanent: true);
    if (!Get.isRegistered<ThemeSettingsController>()) Get.put(ThemeSettingsController(), permanent: true);

    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final List<FlutterErrorDetails> errors = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = errors.add;

    final MyTheme initial = MyTheme(preset: AppThemePresets.aurora);
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const <Locale>[Locale('zh'), Locale('en')],
        path: 'assets/translations',
        fallbackLocale: const Locale('zh'),
        assetLoader: const RootBundleAssetLoader(),
        child: GetMaterialApp(
          locale: const Locale('zh'),
          theme: initial.lightThemeData,
          themeMode: ThemeMode.light,
          home: const ThemeGalleryPage(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    // Scroll the whole page so every tile gets laid out at least once. The
    // ListView recycles off-screen children, so collect labels as we go rather
    // than checking the final frame - it would only ever hold the last row.
    final Set<String> seenLabels = <String>{};
    void collect() {
      for (final AppThemePreset preset in AppThemePresets.all) {
        // EasyLocalization's asset loader does not run in widget tests, so
        // `i18n` echoes the key. Match either form.
        if (find.text(preset.labelKey).evaluate().isNotEmpty ||
            find.text(_zhName(preset.id)).evaluate().isNotEmpty) {
          seenLabels.add(preset.id);
        }
      }
    }

    collect();
    for (int i = 0; i < 14; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -260));
      await tester.pump(const Duration(milliseconds: 16));
      collect();
    }
    await tester.pumpAndSettle();

    // Restore before asserting: a throwing expect() while the handler is still
    // overridden makes the binding fail with "_pendingExceptionDetails != null"
    // and buries the real message.
    FlutterError.onError = previous;

    final List<String> overflows = errors
        .where((FlutterErrorDetails e) => e.exception.toString().contains('overflowed'))
        .map((FlutterErrorDetails e) => e.exception.toString())
        .toList();
    expect(overflows, isEmpty, reason: '360dp 下有布局溢出：\n${overflows.join('\n')}');

    // Every preset's label has to have been laid out at some point, otherwise
    // the grid silently dropped tiles.
    // Hard-coded on purpose: comparing against AppThemePresets.all would make
    // this check pass no matter how many entries the list has.
    expect(seenLabels, _expectedIds, reason: '有配色卡没有出现在页面里');
  });
}

const Set<String> _expectedIds = <String>{
  'aurora', 'amber', 'indigo', 'forest', 'rose', 'mono',
  'crimson', 'violet', 'cobalt', 'mint', 'mocha', 'olive',
};

String _zhName(String id) => const <String, String>{
      'aurora': '极光青',
      'amber': '暖砂橙',
      'indigo': '深海靛',
      'forest': '林野绿',
      'rose': '雾玫红',
      'mono': '素墨灰',
      'crimson': '朱砂红',
      'violet': '藤萝紫',
      'cobalt': '湛空蓝',
      'mint': '青薄荷',
      'mocha': '咖啡棕',
      'olive': '橄榄绿',
    }[id]!;