import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/presentation/popular/favorite_room_rail.dart';

LiveRoom _room(String roomId, {String platform = 'huya', String? nick}) =>
    LiveRoom(platform: platform, roomId: roomId, nick: nick ?? '主播$roomId');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Box<dynamic> box;
  late FavoriteRoomController controller;

  setUp(() async {
    Get.testMode = true;
    box = await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    HivePrefUtil.init();
    controller = FavoriteRoomController();
    Get.put<FavoriteRoomController>(controller);
  });

  tearDown(() async {
    Get.reset();
    await box.clear();
    await box.close();
  });

  /// GetX delivers `ever()` notifications through a stream, so a persisted
  /// value is only readable after the queued write has drained.
  Future<List<String>?> persistedKeys() async {
    await Future<void>.delayed(Duration.zero);
    return HivePrefUtil.getStringList('importantRoomKeys');
  }

  test('重点关注只接受已关注的主播，未关注返回 null 且不落盘', () async {
    final followed = _room('1');
    final notFollowed = _room('2');
    controller.addRoom(followed);

    expect(controller.toggleImportant(notFollowed), isNull);
    expect(controller.isImportant(notFollowed), isFalse);
    expect(controller.importantRoomKeys, isEmpty);
    expect(await persistedKeys(), isNull);
  });

  test('重点关注可以来回切换并持久化', () async {
    final room = _room('1');
    controller.addRoom(room);

    expect(controller.toggleImportant(room), isTrue);
    expect(controller.isImportant(room), isTrue);
    expect(await persistedKeys(), <String>['huya:1']);

    expect(controller.toggleImportant(room), isFalse);
    expect(controller.isImportant(room), isFalse);
    expect(await persistedKeys(), isEmpty);
  });

  test('取消关注会一并清掉重点关注，重新关注不会自动复活', () async {
    final room = _room('1');
    controller.addRoom(room);
    controller.toggleImportant(room);
    expect(controller.importantRoomKeys, <String>['huya:1']);

    expect(controller.removeRoom(room), isTrue);
    expect(controller.importantRoomKeys, isEmpty);
    expect(await persistedKeys(), isEmpty);

    controller.addRoom(room);
    expect(controller.isImportant(room), isFalse);
    expect(controller.importantRooms, isEmpty);
  });

  test('importantRooms 按标记顺序返回，并跳过已失效的 key', () async {
    final first = _room('1');
    final second = _room('2', platform: 'douyu');
    controller.addRoom(first);
    controller.addRoom(second);

    controller.toggleImportant(second);
    controller.toggleImportant(first);
    expect(controller.importantRooms.map((room) => room.identityKey), <String>['douyu:2', 'huya:1']);

    // 伪造一条遗留 key（例如旧版本手工写入），不应凭空造出房间卡片。
    controller.importantRoomKeys.v = <String>['douyu:2', 'bilibili:ghost', 'huya:1'];
    expect(controller.importantRooms.map((room) => room.identityKey), <String>['douyu:2', 'huya:1']);
  });

  test('重点横排按标记顺序取交集，过滤后为空则整条不出现', () async {
    final a = _room('1');
    final b = _room('2', platform: 'douyu');
    final other = _room('9', platform: 'bilibili');
    const keys = <String>['douyu:2', 'huya:3', 'huya:1'];

    // visibleRooms 是平台/标签/搜索过滤后的列表，横排必须跟着它走。
    final visible = <LiveRoom>[a, b];
    expect(
      selectImportantRailRooms(visible, keys).map((room) => room.identityKey),
      <String>['douyu:2', 'huya:1'],
    );

    // 切到别的平台后一个都不在可见列表里 → count 0，rail 自身渲染成空。
    expect(selectImportantRailRooms(<LiveRoom>[other], keys), isEmpty);
    expect(selectImportantRailRooms(visible, const <String>[]), isEmpty);
  });

  testWidgets('没有重点关注主播时横排完全不占位', (tester) async {
    final room = _room('1');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              FavoriteRoomRail(rooms: selectImportantRailRooms([room], const []), title: '重点关注', onRoomTap: (_) {}),
              const Text('正文'),
            ],
          ),
        ),
      ),
    );
    expect(find.text('重点关注'), findsNothing);
    expect(find.text('主播1'), findsNothing);
    expect(find.text('正文'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}