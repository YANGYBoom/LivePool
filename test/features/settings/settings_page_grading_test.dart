import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/config/danmaku_settings_controller.dart';
import 'package:livepool/core/config/font_settings_controller.dart';
import 'package:livepool/core/config/settings_service.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/features/settings/settings_page.dart' show SettingsPage;
import 'package:livepool/get/get.dart';

/// 设置页「基础 / 高级」分级与搜索。
///
/// 断言一律按 key 定位，不按文案：测试环境里 easy_localization 的资源包不会
/// 加载（`tr` 直接回显 key），按文案断言会误报。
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
  }

  Future<void> pumpSettings(WidgetTester tester) async {
    await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
    ensureServices();

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 1600);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('zh'), Locale('en')],
        path: 'assets/translations',
        fallbackLocale: const Locale('zh'),
        startLocale: const Locale('zh'),
        child: GetMaterialApp(
          locale: const Locale('zh'),
          theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal)),
          home: const SettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder entry(String id) => find.byKey(ValueKey<String>('settings-entry-$id'));

  testWidgets('默认只展示基础项，高级项折叠在「高级设置」里', (tester) async {
    await pumpSettings(tester);

    // 基础项：主题、视频、通用、缓存、历史、备份、关于。
    for (final String id in <String>['theme', 'video', 'general', 'cache', 'history', 'backup', 'about']) {
      expect(entry(id), findsOneWidget, reason: '基础项 $id 不见了');
    }
    // 高级项默认不渲染，避免把常用项挤出首屏。
    expect(find.byKey(const ValueKey<String>('settings-advanced-toggle')), findsOneWidget);
    for (final String id in <String>['background', 'refresh', 'player_kernel', 'network_proxy']) {
      expect(entry(id), findsNothing, reason: '高级项 $id 在折叠状态下被渲染了');
    }

    expect(tester.takeException(), isNull);
  });

  testWidgets('点开高级设置后展开高级项，再点收起，展开状态落盘', (tester) async {
    await pumpSettings(tester);

    await tester.tap(find.byKey(const ValueKey<String>('settings-advanced-toggle')));
    await tester.pumpAndSettle();

    for (final String id in <String>['background', 'refresh', 'player_kernel', 'local_interaction', 'navigation', 'network_proxy']) {
      expect(entry(id), findsOneWidget, reason: '展开后缺少高级项 $id');
    }
    expect(HivePrefUtil.getBool('settingsAdvancedExpanded'), isTrue, reason: '展开状态没有落盘');

    await tester.tap(find.byKey(const ValueKey<String>('settings-advanced-toggle')));
    await tester.pumpAndSettle();

    expect(entry('player_kernel'), findsNothing, reason: '再次点击没有收起');
    expect(HivePrefUtil.getBool('settingsAdvancedExpanded'), isFalse);

    expect(tester.takeException(), isNull);
  });

  testWidgets('搜索命中折叠中的高级项，且结果按分组展示', (tester) async {
    await pumpSettings(tester);

    // 测试环境不加载翻译资源，条目文案回显 key，所以用 key 里的英文词命中；
    // 真实中文界面里用户输入「代理」同样命中（同一条 title 字段）。
    await tester.enterText(find.byKey(const ValueKey<String>('settings-search-field')), 'proxy');
    await tester.pumpAndSettle();

    expect(entry('network_proxy'), findsOneWidget, reason: '搜索没有穿透折叠层');
    expect(entry('player_kernel'), findsNothing, reason: '不相关的条目没有被过滤掉');
    // 基础项也没被关键词命中，应该一起消失。
    expect(entry('theme'), findsNothing);

    await tester.tap(find.byKey(const ValueKey<String>('settings-search-clear')));
    await tester.pumpAndSettle();

    expect(entry('theme'), findsOneWidget, reason: '清空搜索后没有回到完整列表');
    expect(entry('network_proxy'), findsNothing, reason: '清空搜索后高级项应该重新折叠');

    expect(tester.takeException(), isNull);
  });

  testWidgets('搜索无命中时给出空状态', (tester) async {
    await pumpSettings(tester);

    await tester.enterText(find.byKey(const ValueKey<String>('settings-search-field')), 'zzz-不存在');
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('settings-search-empty')), findsOneWidget);
    expect(entry('theme'), findsNothing);

    expect(tester.takeException(), isNull);
  });

  testWidgets('「关于」排在高级设置下方，展开的高级项缩进显示为子级', (tester) async {
    await pumpSettings(tester);

    final Finder toggle = find.byKey(const ValueKey<String>('settings-advanced-toggle'));
    final double toggleY = tester.getCenter(toggle).dy;
    // 「关于」不再夹在「应用与数据」里，而是整页最后一个入口。
    expect(
      tester.getCenter(entry('about')).dy,
      greaterThan(toggleY),
      reason: '「关于」应排在高级设置下方',
    );

    // 末段两处间距要跟同组卡片一致，别一处 8 一处 12 看着不齐。
    double gapBetween(String upper, String lower) =>
        tester.getTopLeft(entry(lower)).dy - tester.getBottomLeft(entry(upper)).dy;
    final double cardGap = gapBetween('cache', 'history');
    final double gapAbove = tester.getTopLeft(toggle).dy - tester.getBottomLeft(entry('backup')).dy;
    final double gapBelow = tester.getTopLeft(entry('about')).dy - tester.getBottomLeft(toggle).dy;
    expect(gapAbove, closeTo(cardGap, 1), reason: '高级设置和上一节的间距与同组卡片不一致');
    expect(gapBelow, closeTo(cardGap, 1), reason: '「关于」和高级设置的间距与同组卡片不一致');

    await tester.tap(toggle);
    await tester.pumpAndSettle();

    // 展开后的高级项整体右缩进，和上方标题卡不左对齐，避免看起来是同级入口。
    expect(
      tester.getTopLeft(entry('background')).dx,
      greaterThan(tester.getTopLeft(toggle).dx),
      reason: '高级项应缩进在标题卡右侧',
    );
    expect(
      tester.getCenter(entry('background')).dy,
      greaterThan(toggleY),
      reason: '高级项应排在标题卡下方',
    );
    // 「关于」仍然在展开后的高级项之后。
    expect(
      tester.getCenter(entry('about')).dy,
      greaterThan(tester.getCenter(entry('network_proxy')).dy),
      reason: '展开后「关于」不能跑到高级项中间',
    );

    expect(tester.takeException(), isNull);
  });
}