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
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/split_region.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/split_region_picker.dart';
import 'package:livepool/get/get.dart';

/// 小心心（网页播放）的 PK 分屏面板要和虎牙等原生房间的 [SplitRegionPicker]
/// 同一张卡：标题、提示、关闭按钮、画面缩略图、底部「整幅画面」按钮。
/// 这里盯住面板的数据驱动部分：格子按上报位置画、点格子回调索引、底部按钮
/// 只在单人视角时可用、没有格子位置时退回按名字平铺。
void ensureControllers() {
  Get.delete<SettingsService>(force: true);
  Get.delete<AppSettingsController>(force: true);
  Get.delete<FontSettingsController>(force: true);
  Get.put(SettingsService(), permanent: true);
  Get.put(AppSettingsController(), permanent: true);
  if (!Get.isRegistered<DanmakuSettingsController>()) {
    Get.put(DanmakuSettingsController(), permanent: true);
  }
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
    ensureControllers();
  });

  tearDownAll(() async {
    await Hive.close();
  });

  const List<String> names = <String>['UU禧', '小福气_舞'];
  const List<SplitRegion> sideBySide = <SplitRegion>[
    SplitRegion(left: 0, top: 0, width: 0.5, height: 1),
    SplitRegion(left: 0.5, top: 0, width: 0.5, height: 1),
  ];

  Future<void> pumpPicker(WidgetTester tester, Widget child) async {
    ensureControllers();
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('zh'), Locale('en')],
        path: 'assets/translations',
        fallbackLocale: const Locale('zh'),
        startLocale: const Locale('zh'),
        child: GetMaterialApp(
          locale: const Locale('zh'),
          home: Scaffold(body: Center(child: child)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('有格子位置时按真实排布画出每格的主播名', (WidgetTester tester) async {
    await pumpPicker(
      tester,
      WebSplitPicker(
        names: names,
        cells: sideBySide,
        focused: -1,
        aspectRatio: 16 / 9,
        onSelected: (_) {},
        onShowAll: () {},
      ),
    );

    expect(find.byKey(const ValueKey('web-split-panel')), findsOneWidget);
    expect(find.text('只看一个主播'), findsOneWidget);
    expect(find.text('已经认出画面里的位置，点一格只看那一个人'), findsOneWidget);
    expect(find.text('UU禧'), findsOneWidget);
    expect(find.text('小福气_舞'), findsOneWidget);
    expect(find.byKey(const ValueKey('split-region-close')), findsOneWidget);

    // 两格分别落在画面左半与右半，不是挤在同一侧。
    final Offset left = tester.getCenter(find.byKey(const ValueKey('web-split-cell-0')));
    final Offset right = tester.getCenter(find.byKey(const ValueKey('web-split-cell-1')));
    expect(right.dx, greaterThan(left.dx));
    expect((right.dy - left.dy).abs(), lessThan(1));

    // 没进单人视角时「整幅画面」禁用。
    final FilledButton button = tester.widget<FilledButton>(find.byKey(const ValueKey('web-split-show-all')));
    expect(button.onPressed, isNull);
  });

  testWidgets('点某一格回调其索引', (WidgetTester tester) async {
    final List<int> picked = <int>[];
    await pumpPicker(
      tester,
      WebSplitPicker(
        names: names,
        cells: sideBySide,
        focused: -1,
        aspectRatio: 16 / 9,
        onSelected: picked.add,
        onShowAll: () {},
      ),
    );

    await tester.tap(find.byKey(const ValueKey('web-split-cell-1')));
    expect(picked, <int>[1]);
  });

  testWidgets('单人视角下「整幅画面」可点并回调', (WidgetTester tester) async {
    var shownAll = 0;
    await pumpPicker(
      tester,
      WebSplitPicker(
        names: names,
        cells: sideBySide,
        focused: 1,
        aspectRatio: 16 / 9,
        onSelected: (_) {},
        onShowAll: () => shownAll += 1,
      ),
    );

    final FilledButton button = tester.widget<FilledButton>(find.byKey(const ValueKey('web-split-show-all')));
    expect(button.onPressed, isNotNull);

    await tester.tap(find.byKey(const ValueKey('web-split-show-all')));
    expect(shownAll, 1);
  });

  testWidgets('页面还没量出格子位置：退回按名字平铺，仍然可点', (WidgetTester tester) async {
    final List<int> picked = <int>[];
    await pumpPicker(
      tester,
      WebSplitPicker(
        names: names,
        cells: const <SplitRegion>[],
        focused: -1,
        aspectRatio: 0,
        onSelected: picked.add,
        onShowAll: () {},
      ),
    );

    expect(find.text('画面里那个人在哪个位置，就选哪一块'), findsOneWidget);
    expect(find.text('UU禧'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('web-split-cell-0')));
    expect(picked, <int>[0]);
  });

  testWidgets('空主播名显示占位「主播」', (WidgetTester tester) async {
    await pumpPicker(
      tester,
      WebSplitPicker(
        names: const <String>['', 'B'],
        cells: sideBySide,
        focused: -1,
        aspectRatio: 16 / 9,
        onSelected: (_) {},
        onShowAll: () {},
      ),
    );

    expect(find.text('主播'), findsOneWidget);
  });

  // 真机（HUAWEI Pura X View，1320×2232）上碰到的：识别出两块上下排布的格子、
  // 画面又是竖屏比例时，缩略图按宽度铺开算出来的高度超过面板可用高度，底部
  // 「恢复整幅画面」被顶出屏幕（debug 是黄黑条纹，release 是按钮看不见）。
  // 缩略图必须按比例缩到上限里，而不是按宽度硬铺。
  testWidgets('竖屏比例 + 上下两格时缩略图不把面板顶出屏幕', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1320, 2232);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    const List<SplitRegion> stacked = <SplitRegion>[
      SplitRegion(left: 0, top: 0, width: 1, height: 0.54),
      SplitRegion(left: 0, top: 0.54, width: 1, height: 0.46),
    ];
    await pumpPicker(
      tester,
      WebSplitPicker(
        names: const <String>['A', 'B'],
        cells: stacked,
        focused: -1,
        // 竖屏画面的宽高比：宽度铺开时高度会是宽度的近两倍。
        aspectRatio: 0.56,
        onSelected: (_) {},
        onShowAll: () {},
      ),
    );

    // 布局溢出在测试里会以异常形式抛出来，走到这里说明没有被顶出屏幕。
    expect(tester.takeException(), isNull);
    final Rect panel = tester.getRect(find.byKey(const ValueKey('web-split-panel')));
    final Rect button = tester.getRect(find.byKey(const ValueKey('web-split-show-all')));
    expect(panel.contains(button.center), isTrue);
    final Rect cell0 = tester.getRect(find.byKey(const ValueKey('web-split-cell-0')));
    final Rect cell1 = tester.getRect(find.byKey(const ValueKey('web-split-cell-1')));
    // 缩略图变小了，但两格的上下关系与真实画面一致。
    expect(cell1.top, greaterThan(cell0.center.dy));
  });
}
