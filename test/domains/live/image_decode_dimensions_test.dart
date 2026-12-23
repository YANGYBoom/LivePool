import 'package:cached_network_image/cached_network_image.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:livepool/core/config/cache_controller.dart';
import 'package:livepool/core/config/danmaku_settings_controller.dart';
import 'package:livepool/core/config/font_settings_controller.dart';
import 'package:livepool/core/config/refresh_config_controller.dart';
import 'package:livepool/core/config/room_card_settings_controller.dart';
import 'package:livepool/core/config/settings_service.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/presentation/favorite/favorite_room_list_row.dart';
import 'package:livepool/domains/live/presentation/widgets/room_card.dart';
import 'package:livepool/get/get.dart';

void _ensureControllers() {
  Get.delete<SettingsService>(force: true);
  Get.delete<RoomCardSettingsController>(force: true);
  Get.delete<FontSettingsController>(force: true);
  Get.put(SettingsService(), permanent: true);
  Get.put(AppSettingsController(), permanent: true);
  Get.put(RefreshConfigController(), permanent: true);
  Get.put(CacheController(), permanent: true);
  Get.put(FavoriteRoomController(), permanent: true);
  if (!Get.isRegistered<DanmakuSettingsController>()) {
    Get.put(DanmakuSettingsController(), permanent: true);
  }
  Get.put(RoomCardSettingsController(), permanent: true);
  Get.put(FontSettingsController(), permanent: true);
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

  testWidgets('房间卡片封面按显示宽度解码并保持原图宽高比', (tester) async {
    tester.view.devicePixelRatio = 2.0;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.reset);

    _ensureControllers();
    final room = LiveRoom(
      platform: 'huya',
      roomId: '1',
      title: '测试直播',
      nick: '主播',
      cover: 'https://example.com/cover.jpg',
    );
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
              child: SizedBox(width: 320, height: 300, child: RoomCard(room: room)),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final image = tester.widget<CachedNetworkImage>(
      find.descendant(of: find.byType(RoomCard), matching: find.byType(CachedNetworkImage)),
    );
    expect(image.memCacheWidth, 640);
    expect(image.memCacheHeight, isNull, reason: '同时限制宽高会触发 BoxFit.fill 拉伸原图');
  });

  testWidgets('关注列表行缩略图按显示宽度解码并保持原图宽高比', (tester) async {
    tester.view.devicePixelRatio = 2.0;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.reset);

    _ensureControllers();
    final room = LiveRoom(
      platform: 'huya',
      roomId: '1',
      title: '测试直播',
      nick: '主播',
      cover: 'https://example.com/cover.jpg',
    );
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
              child: SizedBox(width: 360, height: 120, child: FavoriteRoomListRow(room: room)),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final image = tester.widget<CachedNetworkImage>(
      find.descendant(of: find.byType(FavoriteRoomListRow), matching: find.byType(CachedNetworkImage)),
    );
    expect(image.memCacheWidth, 224);
    expect(image.memCacheHeight, isNull, reason: '同时限制宽高会触发 BoxFit.fill 拉伸原图');
  });
}
