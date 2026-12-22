import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:livepool/core/config/danmaku_settings_controller.dart';
import 'package:livepool/core/config/font_settings_controller.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/presentation/favorite/room_grid_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/shared_preferences'),
      (call) async => call.method == 'getAll' ? <String, Object>{} : true,
    );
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

  testWidgets('关注分组标题点击可切换展开和收起，箭头随状态旋转', (tester) async {
    var expanded = true;
    var toggles = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              return FavoriteSectionHeader(
                label: '已开播',
                count: 3,
                liveNow: true,
                expanded: expanded,
                onToggle: () {
                  toggles++;
                  setState(() => expanded = !expanded);
                },
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('已开播'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    // 展开时箭头朝上；收起时回到朝下的初始方向。
    expect(tester.widget<AnimatedRotation>(find.byType(AnimatedRotation)).turns, 0.5);

    await tester.tap(find.byType(FavoriteSectionHeader));
    await tester.pumpAndSettle();

    expect(toggles, 1);
    expect(expanded, isFalse);
    expect(tester.widget<AnimatedRotation>(find.byType(AnimatedRotation)).turns, 0);

    await tester.tap(find.byType(FavoriteSectionHeader));
    await tester.pumpAndSettle();

    expect(toggles, 2);
    expect(expanded, isTrue);
    expect(tester.widget<AnimatedRotation>(find.byType(AnimatedRotation)).turns, 0.5);
    expect(tester.takeException(), isNull);
  });
}