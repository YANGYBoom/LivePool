import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/config/danmaku_settings_controller.dart';
import 'package:livepool/core/config/font_settings_controller.dart';
import 'package:livepool/core/config/room_card_settings_controller.dart';
import 'package:livepool/core/config/settings_service.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/core/models/live_area.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/core/widgets/app_status_view.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/popular/favorite_room_rail.dart';
import 'package:livepool/domains/live/presentation/areas/area_card.dart';
import 'package:livepool/domains/live/presentation/widgets/room_card.dart';
import 'package:livepool/get/get.dart';

void _ensureControllers() {
  Get.delete<SettingsService>(force: true);
  Get.delete<RoomCardSettingsController>(force: true);
  Get.delete<FontSettingsController>(force: true);
  Get.put(SettingsService(), permanent: true);
  // AppTextStyles 的字号来自 FontSettingsController，其 onInit 又会读弹幕设置。
  if (!Get.isRegistered<DanmakuSettingsController>()) {
    Get.put(DanmakuSettingsController(), permanent: true);
  }
  Get.put(RoomCardSettingsController(), permanent: true);
  Get.put(FontSettingsController(), permanent: true);
}

Future<void> _pump(WidgetTester tester, {required bool forceCoverPlatformBadge}) async {
  _ensureControllers();
  await tester.pumpWidget(
    EasyLocalization(
      supportedLocales: const [Locale('zh'), Locale('en')],
      path: 'assets/translations',
      fallbackLocale: const Locale('zh'),
      startLocale: const Locale('zh'),
      child: GetMaterialApp(
        locale: const Locale('zh'),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 360,
              height: 320,
              child: RoomCard(
                room: LiveRoom(platform: 'huya', roomId: '1', title: '测试直播', nick: '主播'),
                forceCoverPlatformBadge: forceCoverPlatformBadge,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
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

  testWidgets('关注页强制显示封面平台角标，即使卡片设置关闭了角标', (tester) async {
    await _pump(tester, forceCoverPlatformBadge: true);

    // standard 预设默认不在封面画平台角标；关注页的强制开关要盖过它。
    expect(SettingsService.to.roomCard.resolve().showPlatformBadge, isFalse);
    expect(find.byKey(const ValueKey('room-card-cover-platform-badge')), findsOneWidget);
    // 用生产代码同一个函数算期望值：测试环境的 asset bundle 不含翻译文件，
    // 硬编码「虎牙」会拿到 i18nOr 的 id fallback，故此处不写死中文文案。
    expect(find.text(platformDisplayName('huya')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('非关注页仍按卡片设置隐藏封面平台角标', (tester) async {
    await _pump(tester, forceCoverPlatformBadge: false);

    expect(find.byKey(const ValueKey('room-card-cover-platform-badge')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('缺少封面时使用主播名首字占位，标题和主播信息仍可见', (tester) async {
    await _pump(tester, forceCoverPlatformBadge: true);

    // 封面拿不到时不再画「加载失败」图标，改用主播名首字，避免整页看着像坏了。
    final Finder coverFallback = find.byKey(const ValueKey('room-card-cover-fallback'));
    expect(coverFallback, findsOneWidget);
    expect(find.descendant(of: coverFallback, matching: find.text('主')), findsOneWidget, reason: '占位用主播名首字');
    expect(find.byType(AppStatusView), findsNothing);
    expect(find.byKey(const ValueKey('room-card-title')), findsOneWidget);
    expect(find.byKey(const ValueKey('room-card-anchor-name')), findsOneWidget);
    expect(find.byKey(const ValueKey('room-card-cover-platform-badge')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('首页空状态在父滚动容器中保留关注与真实刷新按钮', (tester) async {
    _ensureControllers();
    var refreshed = false;
    final room = LiveRoom(platform: 'huya', roomId: '1', nick: '主播');
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 500),
              child: Center(
                child: FavoriteRailEmptyState(
                  rail: FavoriteRoomRail(rooms: [room], title: '关注', onRoomTap: (_) {}),
                  status: AppStatusView(
                    type: AppStatusType.empty,
                    title: '暂无直播',
                    subtitle: '请刷新',
                    buttonText: '刷新',
                    onButtonPressed: () => refreshed = true,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('主播'), findsOneWidget);
    await tester.ensureVisible(find.text('刷新'));
    await tester.tap(find.text('刷新'));
    expect(refreshed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('分区卡片在双主题和大字体下适配固定网格高度', (tester) async {
    for (final brightness in Brightness.values) {
      for (final scale in [1.0, 1.5, 2.0, 3.0]) {
        _ensureControllers();
        await tester.pumpWidget(
          GetMaterialApp(
            theme: ThemeData(
              colorScheme: ColorScheme.fromSeed(seedColor: Colors.green, brightness: brightness),
            ),
            home: MediaQuery(
              data: MediaQueryData(size: const Size(320, 640), textScaler: TextScaler.linear(scale)),
              child: Scaffold(
                body: Builder(
                  builder: (context) => Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: 140,
                      height: areaCardGridMainAxisExtent(context, 140),
                      child: AreaCard(
                        category: LiveArea(platform: '', areaName: 'zxq-fixture', typeName: '分类'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('zxq-fixture'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }
  });
}
