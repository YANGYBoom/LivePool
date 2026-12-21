// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:easy_localization/easy_localization.dart';
import 'package:easy_localization/src/localization.dart' show Localization;
import 'package:easy_localization/src/translations.dart' as el;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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

/// Writes real renders of the appearance page to `docs/screenshots/`.
///
/// Purpose is visual review, not assertion: a palette grid is judged by eye, so
/// a test that only checks "some pixels are non-transparent" would still pass on
/// an ugly screen. Run with:
/// `flutter test test/tools/theme_gallery_shot.dart`
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/shared_preferences'),
      (call) async => call.method == 'getAll' ? <String, Object>{} : true,
    );
    final FontLoader loader = FontLoader('MI_Sans_Regular')
      ..addFont(rootBundle.load('assets/fonts/MiSans-Regular.ttf'));
    await loader.load();
    await EasyLocalization.ensureInitialized();
    Get.testMode = true;
  });

  tearDownAll(() async {
    await Hive.close();
  });

  for (final Brightness brightness in <Brightness>[Brightness.light, Brightness.dark]) {
    testWidgets('导出主题外观页截图 (${brightness.name})', (tester) async {
      await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
      await HivePrefUtil.init();

      if (!Get.isRegistered<SettingsService>()) Get.put(SettingsService(), permanent: true);
      if (!Get.isRegistered<DanmakuSettingsController>()) Get.put(DanmakuSettingsController(), permanent: true);
      if (!Get.isRegistered<FontSettingsController>()) Get.put(FontSettingsController(), permanent: true);
      if (!Get.isRegistered<ThemeSettingsController>()) Get.put(ThemeSettingsController(), permanent: true);

      // One tall viewport instead of scrolling: the capture comes from a
      // RepaintBoundary, and a boundary taken mid-scroll races the scroll
      // simulation. 360 x 2900 fits the whole page, palette grid included.
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(360, 2900);
      addTearDown(tester.view.reset);

      final Directory outDir = Directory('docs/screenshots')..createSync(recursive: true);

      // EasyLocalization's asset loader resolves through the engine bundle,
      // which does not exist under flutter test. `i18n()` goes through
      // Localization.instance, so seeding that instance with the on-disk map is
      // enough to get real Chinese labels - and label width is what drives the
      // card layout.
      final Map<String, dynamic> zh =
          json.decode(File('assets/translations/zh.json').readAsStringSync()) as Map<String, dynamic>;
      Localization.load(const Locale('zh'), translations: el.Translations(zh));

      final MyTheme theme = MyTheme(preset: AppThemePresets.cobalt);
      await tester.pumpWidget(
        EasyLocalization(
          supportedLocales: const <Locale>[Locale('zh'), Locale('en')],
          path: 'assets/translations',
          fallbackLocale: const Locale('zh'),
          assetLoader: const _DiskAssetLoader(),
          child: GetMaterialApp(
            locale: const Locale('zh'),
            theme: theme.lightThemeData,
            darkTheme: theme.darkThemeData,
            themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
            home: const RepaintBoundary(key: _shotKey, child: ThemeGalleryPage()),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      Localization.load(const Locale('zh'), translations: el.Translations(zh));
      await tester.pump(const Duration(milliseconds: 300));

      await _shot(tester, outDir, 'theme_gallery_${brightness.name}');
    });
  }
}

const Key _shotKey = ValueKey('gallery-shot');

class _DiskAssetLoader extends AssetLoader {
  const _DiskAssetLoader();

  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async {
    final File file = File('$path/${locale.languageCode}.json');
    final String raw = await file.readAsString();
    return json.decode(raw) as Map<String, dynamic>;
  }
}

Future<void> _shot(WidgetTester tester, Directory dir, String name) async {
  final RenderRepaintBoundary boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_shotKey));
  final ui.Image image = await boundary.toImage(pixelRatio: 2.0);
  final ByteData? data = await image.toByteData(format: ui.ImageByteFormat.png);
  // Read the size before disposing: attribute access on a disposed image throws
  // and kills the run after the first screenshot.
  final int width = image.width;
  final int height = image.height;
  image.dispose();
  if (data == null) return;
  final File file = File('${dir.path}/$name.png');
  file.writeAsBytesSync(data.buffer.asUint8List());
  print('wrote ${file.path} (${width}x$height)');
}