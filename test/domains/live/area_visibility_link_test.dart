import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/models/live_area.dart';
import 'package:livepool/core/models/live_category.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/data/area_visibility_store.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/areas/area_display_config.dart';
import 'package:livepool/domains/live/presentation/areas/areas_list_controller.dart';
import 'package:livepool/get/get.dart';
import 'package:livepool/shared/platforms/live_site.dart';

/// 返回固定目录的假平台：两个一级分类，共 [areaCount] 个二级分区。
///
/// 目录会随 [excluded] 和 [failNextFetch] 变化，用来模拟真实世界里的两种
/// 情况：插件平台复查目录 / 网络抖动导致目录少几个分区，以及目录请求失败。
class _FakeSite extends LiveSite {
  _FakeSite({this.areaCount = 30}) {
    id = 'douyu';
    name = 'douyu';
  }

  final int areaCount;

  /// 这些分区 id 不会出现在目录里。
  final Set<String> excluded = <String>{};

  /// 下一次目录请求直接失败。
  bool failNextFetch = false;

  @override
  Future<List<LiveCategory>> getCategores(int page, int pageSize) async {
    if (failNextFetch) {
      failNextFetch = false;
      throw Exception('directory request failed');
    }
    return <LiveCategory>[
      LiveCategory(id: 'g1', name: '游戏', children: <LiveArea>[
        for (int i = 0; i < areaCount; i++)
          if (!excluded.contains('a$i'))
            LiveArea(platform: 'douyu', areaType: 'g1', areaId: 'a$i', areaName: 'A$i', typeName: '游戏'),
      ]),
      LiveCategory(id: 'g2', name: '娱乐', children: <LiveArea>[
        LiveArea(platform: 'douyu', areaType: 'g2', areaId: 'b0', areaName: 'B0', typeName: '娱乐'),
      ]),
    ];
  }
}

List<String> _areaNames(AreasListController controller) => <String>[
      for (final AppLiveCategory category in controller.categories)
        for (final LiveArea area in category.children) area.areaName ?? '',
    ];

List<String> _visibleNames(AreasListController controller) =>
    controller.list.map((LiveArea area) => area.areaName ?? '').toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
  });

  tearDownAll(() async {
    await Hive.close();
  });

  setUp(() async {
    Get.testMode = true;
    await AreaVisibilityStore.instance.showAllPlatforms(<String>['douyu']);
  });

  tearDown(() async {
    // Get.reset() 不会调用 onClose，留在 revision 上的监听器会继续用旧目录
    // 校准隐藏列表，污染下一个用例。显式删除控制器，让 onClose 跑起来。
    if (Get.isRegistered<AreasListController>(tag: 'douyu')) {
      Get.delete<AreasListController>(tag: 'douyu', force: true);
    }
    Get.reset();
  });

  testWidgets('管理页关闭分区后，分区页立刻不再展示该分区', (WidgetTester tester) async {
    final Site site = Site(id: 'douyu', name: 'douyu', logo: '', liveSite: _FakeSite());
    Get.put(AreasListController(site), tag: 'douyu');
    final AreasListController controller = Get.find<AreasListController>(tag: 'douyu');

    await controller.loadData();
    await tester.pump();
    expect(_areaNames(controller), contains('A0'));

    final String key = controller.categories.first.children.first.identityKey!;
    await AreaVisibilityStore.instance.setHidden('douyu', key, hidden: true);
    await tester.pump();

    expect(_areaNames(controller), isNot(contains('A0')), reason: '隐藏的分区仍然显示在分区页');
    expect(_areaNames(controller), contains('A1'));
  });

  testWidgets('重新打开分区后，分区页恢复展示', (WidgetTester tester) async {
    final Site site = Site(id: 'douyu', name: 'douyu', logo: '', liveSite: _FakeSite());
    Get.put(AreasListController(site), tag: 'douyu');
    final AreasListController controller = Get.find<AreasListController>(tag: 'douyu');

    await controller.loadData();
    await tester.pump();

    final String key = controller.categories.first.children.first.identityKey!;
    await AreaVisibilityStore.instance.setHidden('douyu', key, hidden: true);
    await tester.pump();
    expect(_areaNames(controller), isNot(contains('A0')));

    await AreaVisibilityStore.instance.setHidden('douyu', key, hidden: false);
    await tester.pump();
    expect(_areaNames(controller), contains('A0'));
  });

  testWidgets('宽屏分页后原始目录仍然完整，显隐变更不会吃掉第二页的分区', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final Site site = Site(id: 'douyu', name: 'douyu', logo: '', liveSite: _FakeSite(areaCount: 60));
    Get.put(AreasListController(site), tag: 'douyu');
    final AreasListController controller = Get.find<AreasListController>(tag: 'douyu');

    await controller.loadData();
    await tester.pump();
    expect(controller.usesDesktopPagination, isTrue);
    // 第一页只渲染前若干个分区。
    expect(controller.list.length, lessThan(60));
    expect(controller.localItemCount, 60);

    // 隐藏一个在第一页里的分区：重新投影必须基于完整目录，
    // 否则第二页之后的分区会跟着消失。
    final String key = controller.categories.first.children.first.identityKey!;
    await AreaVisibilityStore.instance.setHidden('douyu', key, hidden: true);
    await tester.pump();

    expect(_areaNames(controller), isNot(contains('A0')));
    expect(controller.localItemCount, 59, reason: '隐藏一个分区后目录总数应该只少一个');
    expect(controller.list.length, lessThan(59));

    // 翻到最后一页，被隐藏的只是第一个分区，其余分区都还在。
    final int lastPage = (controller.localItemCount / controller.pageSize.value).ceil();
    await controller.goToPage(lastPage);
    await tester.pump();
    expect(_visibleNames(controller), contains('A59'), reason: '原始目录被分页截断了，第二页的分区丢失');
  });

  testWidgets('隐藏状态不依赖网络刷新：目录请求失败时分区页仍保持隐藏', (WidgetTester tester) async {
    final _FakeSite fake = _FakeSite();
    final Site site = Site(id: 'douyu', name: 'douyu', logo: '', liveSite: fake);
    Get.put(AreasListController(site), tag: 'douyu');
    final AreasListController controller = Get.find<AreasListController>(tag: 'douyu');

    await controller.loadData();
    await tester.pump();
    expect(_areaNames(controller), contains('A0'));

    // 目录请求失败时，设置也要立刻在分区页生效：显隐是本地投影，
    // 不能等网络回来。
    fake.failNextFetch = true;
    final String key = controller.categories.first.children.first.identityKey!;
    await AreaVisibilityStore.instance.setHidden('douyu', key, hidden: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(_areaNames(controller), isNot(contains('A0')), reason: '目录请求失败时，被关闭的分区又出现了');
  });

  testWidgets('目录在两次拉取之间变化时，关闭的分区也不会回来', (WidgetTester tester) async {
    final _FakeSite fake = _FakeSite();
    final Site site = Site(id: 'douyu', name: 'douyu', logo: '', liveSite: fake);
    Get.put(AreasListController(site), tag: 'douyu');
    final AreasListController controller = Get.find<AreasListController>(tag: 'douyu');

    await controller.loadData();
    await tester.pump();

    final String key = controller.categories.first.children.first.identityKey!;
    await AreaVisibilityStore.instance.setHidden('douyu', key, hidden: true);
    await tester.pump();
    expect(_areaNames(controller), isNot(contains('A0')));

    // 目录变化：A0 这次没返回（插件平台复查目录、空分区被剔除）。
    fake.excluded.add('a0');
    await controller.refreshData();
    await tester.pump();
    expect(_areaNames(controller), isNot(contains('A0')));

    // 目录把 A0 带回来：它仍然是关闭的。
    fake.excluded.remove('a0');
    await controller.refreshData();
    await tester.pump();
    expect(_areaNames(controller), isNot(contains('A0')), reason: '目录补回来后，被关闭的分区又出现了');
  });

  test('关闭所有后新出现的分区自动隐藏，手动打开的分区保持可见', () async {
    final AreaVisibilityStore store = AreaVisibilityStore.instance;
    final Site site = Site(id: 'douyu', name: 'douyu', logo: '', liveSite: _FakeSite(areaCount: 3));

    final List<String> keys = <String>[
      for (final LiveCategory category in await site.liveSite.getCategores(1, 1000))
        for (final LiveArea area in category.children) area.identityKey!,
    ];
    await store.hideAll('douyu', keys);

    // 手动打开其中一个分区。
    await store.setHidden('douyu', keys.first, hidden: false);

    // 目录刷新：多了一个新分区，白名单里的分区仍然要放行。
    final List<String> nextKeys = <String>[...keys, '["douyu","","new"]'];
    await store.reconcile('douyu', nextKeys);

    expect(store.hiddenFor('douyu'), contains('["douyu","","new"]'));
    expect(store.hiddenFor('douyu'), isNot(contains(keys.first)));
  });
}
