import 'dart:typed_data';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:livepool/core/config/danmaku_settings_controller.dart';
import 'package:livepool/core/config/font_settings_controller.dart';
import 'package:livepool/core/config/settings_service.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/presentation/area_rooms/area_rooms_list_tail.dart';
import 'package:livepool/get/get.dart';

/// 分区直播间列表到底之后必须给一句提示，不能只留一块空白。
///
/// 之前「还有更多」这个状态只留在分页控制器里，控制器一旦停在「还有更多」却
/// 再也拿不到新房间，列表底部就既没有转圈也没有文案，看起来像卡住了。
///
/// 文案本体由语言包一致性测试保证键存在；这里锁住三种可见状态的分支，
/// 所以按稳定 Key 断言，不依赖测试环境里的语言包加载。
Future<void> _pumpTail(
  WidgetTester tester, {
  required bool hasRooms,
  required bool loading,
  required bool hasMore,
}) async {
  await tester.pumpWidget(
    EasyLocalization(
      supportedLocales: const [Locale('zh'), Locale('en')],
      path: 'assets/translations',
      fallbackLocale: const Locale('zh'),
      startLocale: const Locale('zh'),
      child: GetMaterialApp(
        home: Scaffold(
          body: AreaRoomsListTail(hasRooms: hasRooms, loading: loading, hasMore: hasMore),
        ),
      ),
    ),
  );
  // GetRoot 会排一个零时长定时器，多推一帧让它落地，否则测试结束会报残留定时器。
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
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
    Get.put(SettingsService(), permanent: true);
    Get.put(AppSettingsController(), permanent: true);
    Get.put(DanmakuSettingsController(), permanent: true);
    Get.put(FontSettingsController(), permanent: true);
  });

  tearDownAll(() async {
    await Hive.close();
  });

  testWidgets('到底时画出「没有更多」提示', (WidgetTester tester) async {
    await _pumpTail(tester, hasRooms: true, loading: false, hasMore: false);
    expect(find.byKey(AreaRoomsListTail.endHintKey), findsOneWidget);
    expect(find.byKey(AreaRoomsListTail.loadingKey), findsNothing);
  });

  testWidgets('还有下一页时不提前说没有更多', (WidgetTester tester) async {
    await _pumpTail(tester, hasRooms: true, loading: false, hasMore: true);
    expect(find.byKey(AreaRoomsListTail.endHintKey), findsNothing);
    expect(find.byKey(AreaRoomsListTail.loadingKey), findsNothing);
  });

  testWidgets('续页中显示转圈而不是文案', (WidgetTester tester) async {
    await _pumpTail(tester, hasRooms: true, loading: true, hasMore: true);
    expect(find.byKey(AreaRoomsListTail.loadingKey), findsOneWidget);
    expect(find.byKey(AreaRoomsListTail.endHintKey), findsNothing);
  });

  testWidgets('空列表交给空态，不画收尾文案', (WidgetTester tester) async {
    await _pumpTail(tester, hasRooms: false, loading: false, hasMore: false);
    expect(find.byKey(AreaRoomsListTail.endHintKey), findsNothing);
    expect(find.byKey(AreaRoomsListTail.loadingKey), findsNothing);
  });
}
