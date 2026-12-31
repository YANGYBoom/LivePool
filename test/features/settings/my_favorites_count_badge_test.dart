import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:livepool/core/config/danmaku_settings_controller.dart';
import 'package:livepool/core/config/font_settings_controller.dart';
import 'package:livepool/core/config/player_settings_controller.dart';
import 'package:livepool/core/config/settings_service.dart';
import 'package:livepool/core/config/theme_settings_controller.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/data/history_controller.dart';
import 'package:livepool/features/settings/settings_page.dart' show MyPage;
import 'package:livepool/get/get.dart';

/// 身份卡顶部的三格计数必须扛得住窄屏、大字体和长数字。
///
/// 计数从「行内徽标」搬到头部数据条之后，失败模式变了：三格并排 + 数字用
/// `FittedBox` 缩放，窄屏或 2 倍字体下最容易出的是 RenderFlex 溢出，而不是
/// 找不到组件。这里断言整页渲染不抛异常，并且三个格子都真的渲染了。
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

  /// 幂等注册页面依赖的服务。
  ///
  /// GetMaterialApp 卸载时会清掉非 permanent 实例，所以放在 pump 里而不是
  /// setUp 里，每个用例进去前都重新确认一遍。
  void ensureServices() {
    // AppTextStyles 读 SettingsService.font（FontSettingsController），后者
    // 初始化时依赖 DanmakuSettingsController，顺序不能颠倒。
    if (!Get.isRegistered<SettingsService>()) Get.put(SettingsService(), permanent: true);
    if (!Get.isRegistered<AppSettingsController>()) Get.put(AppSettingsController(), permanent: true);
    if (!Get.isRegistered<PlayerSettingsController>()) Get.put(PlayerSettingsController(), permanent: true);
    if (!Get.isRegistered<ThemeSettingsController>()) Get.put(ThemeSettingsController(), permanent: true);
    if (!Get.isRegistered<DanmakuSettingsController>()) {
      Get.put(DanmakuSettingsController(), permanent: true);
    }
    if (!Get.isRegistered<FontSettingsController>()) Get.put(FontSettingsController(), permanent: true);
    // 计数格只读已经注册的控制器；这两个不注册，格子会退化成「-」。
    if (!Get.isRegistered<FavoriteRoomController>()) Get.put(FavoriteRoomController(), permanent: true);
    if (!Get.isRegistered<HistoryController>()) Get.put(HistoryController(), permanent: true);
  }

  Future<void> pumpMyPage(WidgetTester tester, {required Size size}) async {
    await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
    await HivePrefUtil.remove('mySettingsCategory');
    ensureServices();

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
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
          home: MediaQuery(
            data: MediaQueryData(size: size, textScaler: const TextScaler.linear(2)),
            child: const MyPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('320 宽 + 2 倍字体：三格计数全部渲染且不溢出', (tester) async {
    await pumpMyPage(tester, size: const Size(320, 640));

    // 控制器都已注册且列表为空，三格都应显示 0；显示「-」说明注册判断走了兜底。
    expect(find.text('0'), findsNWidgets(3), reason: '三个计数格没有全部渲染');
    expect(find.text('-'), findsNothing, reason: '控制器已注册，不该退化成占位符');
    expect(tester.takeException(), isNull);
  });

  testWidgets('四位数计数在 360 宽下不溢出', (tester) async {
    await pumpMyPage(tester, size: const Size(360, 800));

    // 硬塞 1234 条关注，模拟重度用户。三格并排时四位数最容易把数字挤破宽，
    // 这里验证 FittedBox 把数字缩进格内、页面不抛 RenderFlex 溢出。
    final FavoriteRoomController favorites = Get.find<FavoriteRoomController>();
    favorites.favoriteRooms.value = List<LiveRoom>.generate(
      1234,
      (int index) => LiveRoom(roomId: 'room-$index', platform: 'bilibili'),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull, reason: '四位数计数导致布局溢出');
    expect(find.text('1234'), findsOneWidget, reason: '关注数没有按四位数渲染');
  });
}
