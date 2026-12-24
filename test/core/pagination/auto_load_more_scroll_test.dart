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
import 'package:livepool/core/pagination/base_page_scroll_bone.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/get/get.dart';

/// 分区直播间列表原来只能在「已经到底还继续往上拖出越界」时续页，
/// 触屏上经常拉不出越界，列表看起来就再也没有更多房间了。
///
/// 这里锁住新的判定：滚动到距底部一定距离就自动续页；续到源的末尾就停下，
/// 不会因为源一直报 hasMore 而把请求打成死循环。
class _FakePagingController extends BasePageScrollAndStateBone<int> {
  _FakePagingController({required this.pageSizeForTest, required this.maxItems, this.repeatingSource = false}) {
    autoLoadMoreOnScroll = true;
    canLoadMore.value = true;
    list.assignAll(List<int>.generate(pageSizeForTest, (int i) => i));
  }

  final int pageSizeForTest;
  final int maxItems;

  /// true 表示源一直在报 hasMore，但每次返回的都是已经在列表里的房间。
  final bool repeatingSource;
  int loadMoreCalls = 0;

  @override
  Future<void> loadData() async {}

  @override
  Future<void> refreshData() async {}

  @override
  Future<void> goToPage(int page) async {}

  @override
  void setPageSize(int? newSize) {}

  @override
  Future<void> loadMoreData() async {
    loadMoreCalls++;
    // 用微任务让出一次异步间隙，避免测试结束时留下未触发的 Timer。
    await Future<void>.microtask(() {});
    if (isClosed) return;
    if (repeatingSource) {
      // 重复返回同一批数据：列表不会再增长，但控制器仍停在「还有更多」。
      return;
    }
    final int start = list.isEmpty ? 0 : list.length;
    final int end = (start + pageSizeForTest).clamp(0, maxItems);
    list.addAll(List<int>.generate((end - start).clamp(0, pageSizeForTest), (int i) => start + i));
    canLoadMore.value = list.length < maxItems;
  }
}

Future<void> _pumpList(WidgetTester tester, _FakePagingController controller) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Obx(
          () => ListView.builder(
            controller: controller.scrollController,
            itemCount: controller.list.length,
            itemBuilder: (BuildContext context, int index) => SizedBox(height: 100, child: Text('row $index')),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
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

  testWidgets('滚动到接近底部就自动续页，不用再拉越界', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final controller = _FakePagingController(pageSizeForTest: 20, maxItems: 60);
    addTearDown(controller.onClose);
    await _pumpList(tester, controller);

    expect(controller.loadMoreCalls, 0);

    // 一次拖到列表底部：位置距离末尾已经小于触发阈值。
    await tester.drag(find.byType(ListView), const Offset(0, -4000));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(controller.loadMoreCalls, greaterThan(0), reason: '滑到底部应自动请求下一页');
    expect(controller.list.length, greaterThan(20));
  });

  testWidgets('续到源末尾后不再重复请求', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final controller = _FakePagingController(pageSizeForTest: 20, maxItems: 40);
    addTearDown(controller.onClose);
    await _pumpList(tester, controller);

    // 只剩一页：滑到底把剩余房间补齐后 canLoadMore 变 false。
    await tester.drag(find.byType(ListView), const Offset(0, -4000));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(controller.list.length, 40);
    expect(controller.canLoadMore.value, isFalse);

    final int callsAtEnd = controller.loadMoreCalls;
    await tester.drag(find.byType(ListView), const Offset(0, -4000));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(controller.loadMoreCalls, callsAtEnd, reason: '到底之后不应继续请求');
  });

  testWidgets('首屏不足一屏时不用滚动也会补齐', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    // 6 行 × 100 = 600，低于 800 的视口高度，没有可滚动空间。
    final controller = _FakePagingController(pageSizeForTest: 6, maxItems: 18);
    addTearDown(controller.onClose);
    await _pumpList(tester, controller);
    await tester.pump(const Duration(milliseconds: 50));

    expect(controller.loadMoreCalls, greaterThan(0), reason: '没占满视口时应主动补页');
  });

  testWidgets('源重复返回同一批房间时收起「还有更多」，底部才能给提示', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final controller = _FakePagingController(pageSizeForTest: 20, maxItems: 60, repeatingSource: true);
    addTearDown(controller.onClose);
    await _pumpList(tester, controller);
    expect(controller.canLoadMore.value, isTrue);

    await tester.drag(find.byType(ListView), const Offset(0, -4000));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(controller.loadMoreCalls, greaterThan(0));
    expect(controller.canLoadMore.value, isFalse, reason: '拿不到新房间就该收起「还有更多」，否则列表底部只剩一块空白');
  });
}
