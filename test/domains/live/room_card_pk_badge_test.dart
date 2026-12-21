import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:livepool/core/config/danmaku_settings_controller.dart';
import 'package:livepool/core/config/font_settings_controller.dart';
import 'package:livepool/core/config/room_card_settings_controller.dart';
import 'package:livepool/core/config/settings_service.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/presentation/widgets/room_card.dart';
import 'package:livepool/get/get.dart';

/// PK 标签在封面布局下的落位。
///
/// 这里用真实渲染而不是读源码常量，因为要挡的 bug 是「两个 Positioned 各自
/// right: 8 叠在一起」—— 只有拿到实际 Rect 才能发现。
void _ensureControllers() {
  Get.delete<SettingsService>(force: true);
  Get.delete<AppSettingsController>(force: true);
  Get.delete<RoomCardSettingsController>(force: true);
  Get.delete<FontSettingsController>(force: true);
  Get.put(SettingsService(), permanent: true);
  Get.put(AppSettingsController(), permanent: true);
  if (!Get.isRegistered<DanmakuSettingsController>()) {
    Get.put(DanmakuSettingsController(), permanent: true);
  }
  Get.put(RoomCardSettingsController(), permanent: true);
  Get.put(FontSettingsController(), permanent: true);
}

Future<void> _pumpCard(WidgetTester tester, LiveRoom room, {bool showDelete = false}) async {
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
                room: room,
                showDelete: showDelete,
                onDelete: showDelete ? () {} : null,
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

  testWidgets('PK 房间在封面右上角出现标签，且靠右边缘', (tester) async {
    await _pumpCard(tester, LiveRoom(platform: 'bilibili', roomId: '1', title: '对战', nick: '主播', liveStatus: LiveStatus.live, isPk: true));

    final Finder badge = find.byKey(const ValueKey('room-card-pk-badge'));
    expect(badge, findsOneWidget);

    final Finder cover = find.byType(AspectRatio).first;
    final Rect coverRect = tester.getRect(cover);
    final Rect badgeRect = tester.getRect(badge);

    // 右上角：贴合封面上沿，且在右半边。
    expect(badgeRect.top, closeTo(coverRect.top + 8, 2));
    expect(badgeRect.right, closeTo(coverRect.right - 8, 2));
    expect(badgeRect.center.dx, greaterThan(coverRect.center.dx));
    expect(tester.takeException(), isNull);
  });

  testWidgets('不在 PK 的房间不出现标签', (tester) async {
    await _pumpCard(tester, LiveRoom(platform: 'bilibili', roomId: '1', title: '单播', nick: '主播', liveStatus: LiveStatus.live, isPk: false));
    expect(find.byKey(const ValueKey('room-card-pk-badge')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('平台没说（null）时不出现标签', (tester) async {
    await _pumpCard(tester, LiveRoom(platform: 'huya', roomId: '1', title: '单播', nick: '主播', liveStatus: LiveStatus.live));
    expect(find.byKey(const ValueKey('room-card-pk-badge')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('删除按钮存在时 PK 标签让位，两者不重叠', (tester) async {
    await _pumpCard(
      tester,
      LiveRoom(platform: 'bilibili', roomId: '1', title: '对战', nick: '主播', liveStatus: LiveStatus.live, isPk: true),
      showDelete: true,
    );

    final Rect badgeRect = tester.getRect(find.byKey(const ValueKey('room-card-pk-badge')));
    final Finder deleteFinder = find.byKey(const ValueKey('room-card-delete'));
    expect(deleteFinder, findsOneWidget);
    final Rect deleteRect = tester.getRect(deleteFinder);

    // 删除按钮占最右侧，PK 标签必须整体在它左边。
    expect(badgeRect.right, lessThan(deleteRect.left));
    expect(tester.takeException(), isNull);
  });

  /// 回放房间不会同时挂 PK：`isRecord == true` 会让 effectiveLiveStatus 恒为
  /// replay，PK 标签要求 isLiveNow，两者互斥。这条测试把互斥钉住，否则将来
  /// 有人给回放房间补 PK 状态，右上角就会真的叠两个徽章。
  testWidgets('回放房间不显示 PK 标签', (tester) async {
    await _pumpCard(
      tester,
      LiveRoom(
        platform: 'bilibili',
        roomId: '1',
        title: '对战回放',
        nick: '主播',
        liveStatus: LiveStatus.live,
        isPk: true,
        isRecord: true,
      ),
    );

    expect(find.byKey(const ValueKey('room-card-pk-badge')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}