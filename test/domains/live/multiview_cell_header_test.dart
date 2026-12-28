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
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/get/get.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/domains/live/presentation/multiview/models/multiview_models.dart';
import 'package:livepool/domains/live/presentation/multiview/widgets/multiview_cell_header.dart';

/// 真机 3×3 单格逻辑宽度约 130dp（1320 物理 px / 3.25）。这里复现该约束，
/// 保证「房间名 + 声音来源」同排时不出现 RenderFlex overflow。
Widget _app(Widget child) => EasyLocalization(
  supportedLocales: const [Locale('zh'), Locale('en')],
  path: 'assets/translations',
  fallbackLocale: const Locale('zh'),
  startLocale: const Locale('zh'),
  child: GetMaterialApp(locale: const Locale('zh'), home: Scaffold(body: Center(child: child))),
);

Widget _row(Widget child, {double width = 130, Widget? trailing}) => _app(
  SizedBox(
    width: width,
    child: Row(
      mainAxisSize: MainAxisSize.max,
      children: [Flexible(child: child), if (trailing != null) ...[const SizedBox(width: 6), Flexible(child: trailing)]],
    ),
  ),
);

MultiviewCellState _state({String nick = 'Ck-景兮【唱跳】', String platform = 'huya'}) =>
    MultiviewCellState.empty(0).copyWith(room: LiveRoom(nick: nick, platform: platform, roomId: '1'));

void _ensureControllers() {
  Get.testMode = true;
  if (!Get.isRegistered<SettingsService>()) Get.put(SettingsService(), permanent: true);
  if (!Get.isRegistered<AppSettingsController>()) Get.put(AppSettingsController(), permanent: true);
  if (!Get.isRegistered<DanmakuSettingsController>()) Get.put(DanmakuSettingsController(), permanent: true);
  if (!Get.isRegistered<FontSettingsController>()) Get.put(FontSettingsController(), permanent: true);
  if (!Get.isRegistered<RoomCardSettingsController>()) Get.put(RoomCardSettingsController(), permanent: true);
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

  setUp(() {
    _ensureControllers();
  });

  tearDownAll(() async {
    await Hive.close();
  });

  testWidgets('3×3 窄格（130dp）房间名不溢出', (tester) async {
    await tester.pumpWidget(_row(MultiviewRoomNameChip(state: _state())));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Ck-景兮【唱跳】'), findsOneWidget);
  });

  testWidgets('极窄格（80dp）仍然不溢出', (tester) async {
    await tester.pumpWidget(_row(MultiviewRoomNameChip(state: _state(nick: '一个非常非常长的直播间名字测试溢出')), width: 80));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('房间名 + 声音来源同排 130dp 不溢出', (tester) async {
    await tester.pumpWidget(_row(MultiviewRoomNameChip(state: _state(nick: '热舞伊真-JM 正在直播')), trailing: const MultiviewAudioFocusBadge()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}