import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/domains/live/data/area_visibility_store.dart';
import 'package:livepool/domains/live/presentation/popular/popular_grid_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
  });

  tearDownAll(() async {
    await Hive.close();
  });

  final AreaVisibilityStore store = AreaVisibilityStore.instance;

  setUp(() async {
    await store.showAllPlatforms(<String>['douyu', 'huya']);
  });

  test('hideAll 一次性写入该平台全部分区，并触发一次刷新通知', () async {
    final int before = store.revision.value;
    await store.hideAll('douyu', <String>['douyu|a', 'douyu|b', 'douyu|c']);

    expect(store.hiddenFor('douyu'), <String>{'douyu|a', 'douyu|b', 'douyu|c'});
    expect(store.revision.value, before + 1);

    // 重复写入相同集合不再触发通知。
    await store.hideAll('douyu', <String>['douyu|c', 'douyu|a', 'douyu|b']);
    expect(store.revision.value, before + 1);
  });

  test('hideAll 不会丢掉之前隐藏的分区', () async {
    await store.setHidden('huya', 'huya|old', hidden: true);
    await store.hideAll('huya', <String>['huya|x', 'huya|y']);

    // 「关闭所有」只增不减：之前手动关掉的分区不能因为这次目录不全被放出来。
    expect(store.hiddenFor('huya'), <String>{'huya|old', 'huya|x', 'huya|y'});
  });

  test('「关闭所有」时目录里没出现的分区也保持关闭', () async {
    // 用户之前手动关掉了 a1。
    await store.setHidden('huya', 'huya|a1', hidden: true);

    // 管理页这次拿到的目录里没有 a1（插件平台复查目录会把它剔除）。
    await store.hideAll('huya', <String>['huya|a0', 'huya|a2']);

    // a1 的隐藏标记必须还在，否则它下次回到目录里又会显示在分区页。
    expect(store.hiddenFor('huya'), contains('huya|a1'));
    expect(store.hiddenFor('huya'), containsAll(<String>['huya|a0', 'huya|a2']));
  });

  test('showAllPlatforms 一次性清空多个平台的隐藏记录', () async {
    await store.hideAll('douyu', <String>['douyu|a']);
    await store.hideAll('huya', <String>['huya|b']);
    final int before = store.revision.value;

    await store.showAllPlatforms(<String>['douyu', 'huya', 'bilibili']);

    expect(store.hiddenFor('douyu'), isEmpty);
    expect(store.hiddenFor('huya'), isEmpty);
    expect(store.revision.value, before + 1);
  });

  test('关闭所有后目录里新冒出来的分区会被自动补进隐藏列表', () async {
    await store.hideAll('huya', <String>['huya|a', 'huya|b']);
    final int before = store.revision.value;

    // 目录刷新：b 这次没返回，c 是新出现的分区。
    await store.reconcile('huya', <String>['huya|a', 'huya|c']);

    // b 不能因为这次目录缺项就被抹掉，否则它下次回到目录里又会显示出来。
    expect(store.hiddenFor('huya'), <String>{'huya|a', 'huya|b', 'huya|c'});
    // 校准发生在目录刷新流程里，不能触发刷新通知，否则会死循环。
    expect(store.revision.value, before);
  });

  test('关闭所有后手动打开的分区，目录刷新时仍然保持可见', () async {
    await store.hideAll('huya', <String>['huya|a', 'huya|b', 'huya|c']);
    await store.setHidden('huya', 'huya|b', hidden: false);

    // 目录刷新：多了一个 d，白名单里的 b 仍然要放行。
    await store.reconcile('huya', <String>['huya|a', 'huya|b', 'huya|c', 'huya|d']);

    expect(store.hiddenFor('huya'), <String>{'huya|a', 'huya|c', 'huya|d'});
  });

  test('关闭所有后再次关闭某个已打开的分区，会从白名单移除', () async {
    await store.hideAll('huya', <String>['huya|a', 'huya|b']);
    await store.setHidden('huya', 'huya|b', hidden: false);
    await store.setHidden('huya', 'huya|b', hidden: true);

    await store.reconcile('huya', <String>['huya|a', 'huya|b', 'huya|c']);
    expect(store.hiddenFor('huya'), <String>{'huya|a', 'huya|b', 'huya|c'});
  });

  test('打开所有之后新分区不再被自动隐藏', () async {
    await store.hideAll('huya', <String>['huya|a']);
    await store.showAll('huya');

    await store.reconcile('huya', <String>['huya|a', 'huya|b']);
    expect(store.hiddenFor('huya'), isEmpty);
  });

  test('整体关闭分区后，推荐列表不再露出该平台房间', () async {
    final List<LiveRoom> rooms = <LiveRoom>[
      LiveRoom(roomId: '1', platform: 'angel_stripchat', title: 'a'),
      LiveRoom(roomId: '2', platform: 'bilibili', title: 'b'),
    ];
    expect(store.isPlatformAreasAllHidden('angel_stripchat'), isFalse);
    expect(visibleRoomsForAreaSettings('angel_stripchat', rooms), hasLength(2));

    await store.hideAll('angel_stripchat', <String>['angel_stripchat|girls']);
    expect(store.isPlatformAreasAllHidden('angel_stripchat'), isTrue);
    expect(visibleRoomsForAreaSettings('angel_stripchat', rooms).map((room) => room.roomId), <String>['2']);

    await store.setHidden('angel_stripchat', 'angel_stripchat|girls', hidden: false);
    expect(store.isPlatformAreasAllHidden('angel_stripchat'), isFalse);
    expect(visibleRoomsForAreaSettings('angel_stripchat', rooms), hasLength(2));
    await store.showAll('angel_stripchat');
  });
}
