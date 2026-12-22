import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/config/danmaku_settings_controller.dart';
import 'package:livepool/core/config/font_settings_controller.dart';
import 'package:livepool/core/config/theme_settings_controller.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/models/release_model.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/features/about/version_history.dart';

ReleaseModel _release(String version, String date, {String changelog = '修复已知问题，优化界面样式。'}) {
  return ReleaseModel(
    version: version,
    title: 'Release $version',
    date: date,
    github: 'https://github.com/YANGYBoom/LivePool/releases/tag/v$version',
    author: AuthorModel(name: 'LivePool', avatar: '', profile: ''),
    changelog: changelog,
    files: <ReleaseFileModel>[
      ReleaseFileModel(
        name: 'livepool-$version.hap',
        size: '68.64mb',
        downloads: 12,
        url: 'https://example.com/livepool-$version.hap',
      ),
    ],
  );
}

void _registerServices() {
  if (!Get.isRegistered<SettingsService>()) Get.put(SettingsService(), permanent: true);
  if (!Get.isRegistered<DanmakuSettingsController>()) {
    Get.put(DanmakuSettingsController(), permanent: true);
  }
  if (!Get.isRegistered<FontSettingsController>()) Get.put(FontSettingsController(), permanent: true);
  if (!Get.isRegistered<ThemeSettingsController>()) {
    Get.put(ThemeSettingsController(), permanent: true);
  }
}

Future<void> _pumpPage(WidgetTester tester, {required Size size}) async {
  _registerServices();
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    EasyLocalization(
      supportedLocales: const <Locale>[Locale('zh'), Locale('en')],
      path: 'assets/translations',
      assetLoader: const RootBundleAssetLoader(),
      fallbackLocale: const Locale('zh'),
      startLocale: const Locale('zh'),
      child: GetMaterialApp(
        locale: const Locale('zh'),
        theme: ThemeData(useMaterial3: true, colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal)),
        home: VersionHistoryPage(
          releaseLoader: () async => <ReleaseModel>[_release('1.0.1', '2026-12-21'), _release('1.0.0', '2026-12-21')],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Box<dynamic> box;

  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/shared_preferences'),
      (call) async => call.method == 'getAll' ? <String, Object>{} : true,
    );
    await EasyLocalization.ensureInitialized();
    Get.testMode = true;
  });

  setUp(() async {
    box = await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
  });

  tearDown(() async {
    Get.reset();
    await box.clear();
    await box.close();
  });

  testWidgets('移动端历史版本列表展示版本、日期与大小并打开详情弹窗', (tester) async {
    await _pumpPage(tester, size: const Size(400, 900));

    expect(find.byKey(const ValueKey('release-history-mobile-1.0.1')), findsOneWidget);
    expect(find.byKey(const ValueKey('release-history-mobile-1.0.0')), findsOneWidget);
    expect(find.text('v1.0.1'), findsOneWidget);
    expect(find.text(i18n('version_history_latest_badge')), findsOneWidget);
    expect(find.text(i18n('version_file_size', args: {'size': '68.64mb'})), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('release-history-mobile-1.0.1')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('release-history-detail-scroll')), findsOneWidget);
    expect(find.textContaining('修复已知问题'), findsOneWidget);
    expect(find.text('livepool-1.0.1.hap'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('release-history-close-details')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('release-history-detail-scroll')), findsNothing);
  });

  testWidgets('宽屏历史版本列表使用左右分栏布局', (tester) async {
    await _pumpPage(tester, size: const Size(1000, 800));

    expect(find.byKey(const ValueKey('release-history-desktop-layout')), findsOneWidget);
    expect(find.byKey(const ValueKey('release-history-desktop-1.0.1')), findsOneWidget);
    expect(find.byKey(const ValueKey('release-history-detail-1.0.1')), findsOneWidget);
  });
}
