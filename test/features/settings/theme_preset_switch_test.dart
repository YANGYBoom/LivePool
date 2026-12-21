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
import 'package:livepool/get/get.dart';

/// Contract for the appearance screen's palette switching.
///
/// These assert the three things a "theme switcher" can silently get wrong:
/// the palette actually reaches the rendered tree, the change is animated
/// rather than snapped, and choosing a hand-picked accent clears the palette
/// so the two sources of colour never fight.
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

  void ensureServices() {
    if (!Get.isRegistered<SettingsService>()) Get.put(SettingsService(), permanent: true);
    if (!Get.isRegistered<DanmakuSettingsController>()) {
      Get.put(DanmakuSettingsController(), permanent: true);
    }
    if (!Get.isRegistered<FontSettingsController>()) Get.put(FontSettingsController(), permanent: true);
    // SettingsService.theme resolves this lazily; the widget tree never mounts
    // the page that would register it, so the test has to.
    if (!Get.isRegistered<ThemeSettingsController>()) {
      Get.put(ThemeSettingsController(), permanent: true);
    }
  }

  /// Pumps an app that reports the canvas colour of whatever theme is live.
  Future<void> pumpProbe(WidgetTester tester, AppThemePreset preset) async {
    await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
    ensureServices();

    final MyTheme initial = MyTheme(preset: preset);
    await tester.pumpWidget(
      GetMaterialApp(
        theme: initial.lightThemeData,
        darkTheme: initial.darkThemeData,
        themeMode: ThemeMode.light,
        home: Builder(
          builder: (context) => ColoredBox(
            key: const ValueKey('canvas-probe'),
            color: Theme.of(context).colorScheme.surface,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Color canvas(WidgetTester tester) =>
      tester.widget<ColoredBox>(find.byKey(const ValueKey('canvas-probe'))).color;

  testWidgets('切换预设后画布底色确实改变', (tester) async {
    await pumpProbe(tester, AppThemePresets.aurora);
    final Color before = canvas(tester);

    Get.find<SettingsService>().theme.changeThemePreset('rose');
    await tester.pumpAndSettle();

    final Color after = canvas(tester);
    expect(after, isNot(before), reason: '换套预设必须换掉画布底色，否则等于没换');
    // Rose's light canvas is #FCF8F9 - warm, unlike aurora's neutral #F6F7F8.
    expect(after, AppThemePresets.rose.light.surface);
  });

  testWidgets('切换预设存在中间过渡帧，不是硬切', (tester) async {
    await pumpProbe(tester, AppThemePresets.aurora);
    final Color before = canvas(tester);

    Get.find<SettingsService>().theme.changeThemePreset('indigo');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final Color mid = canvas(tester);
    await tester.pumpAndSettle();
    final Color after = canvas(tester);

    expect(after, isNot(before));
    // A hard cut would make the 90ms frame already equal to the final value.
    expect(mid, isNot(after), reason: '切换应当有渐变过渡，而不是一帧跳到底');
  });

  testWidgets('预览取色对未启用预设的场景回退到当前主题', (tester) async {
    const ColorScheme scheme = ColorScheme.light(primary: Color(0xFF123456), surface: Color(0xFFABCDEF));
    final AppThemeColors resolved = AppThemePresets.resolve('', Brightness.light, fallback: scheme);

    expect(resolved.primary, scheme.primary);
    expect(resolved.surface, scheme.surface);
  });

  testWidgets('选自定义主色会清掉预设，反过来也一样', (tester) async {
    await pumpProbe(tester, AppThemePresets.aurora);
    final SettingsService settings = Get.find<SettingsService>();

    settings.theme.changeThemePreset('forest');
    await tester.pumpAndSettle();
    expect(settings.theme.resolvedThemePresetName, 'forest');

    settings.theme.changeThemeColorSwitch('E91E63');
    await tester.pumpAndSettle();
    expect(settings.theme.resolvedThemePresetName, isEmpty, reason: '手工挑色后必须放弃预设，否则两套颜色会互相覆盖');

    settings.theme.changeThemePreset('mono');
    await tester.pumpAndSettle();
    expect(settings.theme.themePreset, AppThemePresets.mono);
  });

  testWidgets('未知预设 id 退化为「未启用」而不是第一套', (tester) async {
    await pumpProbe(tester, AppThemePresets.aurora);
    final SettingsService settings = Get.find<SettingsService>();

    settings.theme.changeThemePreset('not-a-real-palette');
    await tester.pumpAndSettle();

    expect(settings.theme.resolvedThemePresetName, isEmpty);
    expect(settings.theme.themePreset, isNull);
  });
}