import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/domains/live/presentation/popular/favorite_room_rail.dart';

void main() {
  test('rail respects platform visibility, saved order and the item limit', () {
    final rooms = [
      LiveRoom(platform: 'douyu', roomId: 'other'),
      ...List.generate(15, (index) => LiveRoom(platform: 'huya', roomId: '$index')),
    ];
    expect(selectFavoriteRailRooms(rooms, ['douyu'], 'huya'), isEmpty);
    final selected = selectFavoriteRailRooms(rooms, [' HUYA '], 'huya');
    expect(selected.length, 12);
    expect(selected.first.roomId, '0');
    expect(selected.last.roomId, '11');
  });

  test('home rail keeps only live followed hosts from every visible platform', () {
    final rooms = [
      LiveRoom(platform: 'douyu', roomId: 'douyu-live', liveStatus: LiveStatus.live),
      LiveRoom(platform: 'huya', roomId: 'huya-live', liveStatus: LiveStatus.live),
      LiveRoom(platform: 'douyu', roomId: 'douyu-offline', liveStatus: LiveStatus.offline),
      LiveRoom(platform: 'huya', roomId: 'huya-replay', liveStatus: LiveStatus.replay),
      LiveRoom(platform: 'hidden', roomId: 'hidden-live', liveStatus: LiveStatus.live),
    ];
    // 指定平台时只显示该平台；未开播/录播与隐藏平台的都不进入首页横排。
    final douyu = selectHomeFavoriteRailRooms(rooms, [' DOUYU ', 'huya'], 'douyu');
    expect(douyu.map((room) => room.roomId), ['douyu-live']);
    final huya = selectHomeFavoriteRailRooms(rooms, ['douyu', 'huya'], 'HUYA');
    expect(huya.map((room) => room.roomId), ['huya-live']);
    // 「全部」页展示所有显示中的平台在播主播。
    final all = selectHomeFavoriteRailRooms(rooms, ['douyu', 'huya'], 'all');
    expect(all.map((room) => room.roomId), ['douyu-live', 'huya-live']);
  });

  testWidgets('saved room rail shows real names and opens the tapped room', (tester) async {
    final room = LiveRoom(platform: 'huya', roomId: '1', nick: '主播', title: '直播间');
    LiveRoom? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: FavoriteRoomRail(rooms: [room], title: '关注', onRoomTap: (value) => opened = value),
          ),
        ),
      ),
    );
    expect(find.text('主播'), findsOneWidget);
    await tester.tap(find.text('主播'));
    expect(opened, same(room));
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty rail does not show a heading', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: FavoriteRoomRail(rooms: const [], title: '关注', onRoomTap: (_) {}),
      ),
    );
    expect(find.text('关注'), findsNothing);
  });

  testWidgets('rail falls back to room identity when a saved name is missing', (tester) async {
    final room = LiveRoom(platform: 'huya', roomId: 'room-123', nick: ' ', title: ' ');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FavoriteRoomRail(rooms: [room], title: '关注', onRoomTap: (_) {}),
        ),
      ),
    );
    expect(find.text('room-123'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty results retain favorites and refresh in the parent scroll view', (tester) async {
    var refreshed = false;
    final room = LiveRoom(platform: 'huya', roomId: '1', nick: '主播');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: FavoriteRailEmptyState(
              rail: FavoriteRoomRail(rooms: [room], title: '关注', onRoomTap: (_) {}),
              status: TextButton(onPressed: () => refreshed = true, child: const Text('刷新')),
            ),
          ),
        ),
      ),
    );
    expect(find.text('主播'), findsOneWidget);
    await tester.tap(find.text('刷新'));
    expect(refreshed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rail handles a narrow screen and large text in both themes', (tester) async {
    final rooms = List.generate(8, (i) => LiveRoom(platform: 'huya', roomId: '$i', nick: '很长的主播名字$i'));
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(seedColor: Colors.green, brightness: brightness),
          ),
          home: MediaQuery(
            data: const MediaQueryData(size: Size(320, 640), textScaler: TextScaler.linear(2)),
            child: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 320,
                  child: FavoriteRoomRail(rooms: rooms, title: '关注', onRoomTap: (_) {}),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.drag(find.byType(ListView), const Offset(-180, 0));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('rail preserves keyboard-accessible room actions', (tester) async {
    final semantics = tester.ensureSemantics();
    final room = LiveRoom(platform: 'huya', roomId: '1', nick: '主播');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: FavoriteRoomRail(rooms: [room], title: '关注', onRoomTap: (_) {}),
          ),
        ),
      ),
    );
    expect(
      tester.getSemantics(find.text('主播')),
      matchesSemantics(label: '主播', isButton: true, hasTapAction: true, hasFocusAction: true, isFocusable: true),
    );
    semantics.dispose();
  });

  testWidgets('rail exposes an optional see-all action beside the heading', (tester) async {
    var opened = false;
    final room = LiveRoom(platform: 'huya', roomId: '1', nick: '主播');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: FavoriteRoomRail(
              rooms: [room],
              title: '关注的主播',
              seeAllLabel: '全部',
              onSeeAll: () => opened = true,
              onRoomTap: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('全部'));
    expect(opened, isTrue);
    expect(tester.takeException(), isNull);
  });
}
