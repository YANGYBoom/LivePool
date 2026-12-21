import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/core/source_check/source_check_result_store.dart';

LiveRoom _room(String id, {String platform = 'fake'}) =>
    LiveRoom(roomId: id, platform: platform, nick: 'nick-$id', title: 'title-$id');

void main() {
  final SourceCheckResultStore store = SourceCheckResultStore.instance;

  setUp(store.clear);

  group('record', () {
    test('未检测的房间默认为未知且不命中筛选', () {
      final LiveRoom room = _room('1');

      expect(store.hasAnyResult, isFalse);
      expect(store.hasResult(room), isFalse);
      expect(store.categoryFor(room), SourceCheckCategory.unknown);
      expect(store.arrange(<LiveRoom>[room], category: SourceCheckCategory.unknown), isEmpty);
    });

    test('recordAll 批量写入只触发一次 revision', () {
      final int before = store.revision.value;

      store.recordAll(<String, SourceCheckCategory>{
        SourceCheckResultStore.keyFor(platform: 'fake', roomId: '1'): SourceCheckCategory.playable,
        SourceCheckResultStore.keyFor(platform: 'fake', roomId: '2'): SourceCheckCategory.offline,
      });

      expect(store.revision.value, before + 1);
      expect(store.hasAnyResult, isTrue);
      expect(store.categoryFor(_room('1')), SourceCheckCategory.playable);
      expect(store.categoryFor(_room('2')), SourceCheckCategory.offline);
      expect(store.countOf(SourceCheckCategory.playable), 1);
      expect(store.countOf(SourceCheckCategory.offline), 1);
    });

    test('房间号为空时不写入结果', () {
      store.recordAll(<String, SourceCheckCategory>{':': SourceCheckCategory.playable});

      expect(store.hasAnyResult, isFalse);
    });

    test('平台名大小写不同仍命中同一结果', () {
      store.recordAll(<String, SourceCheckCategory>{
        SourceCheckResultStore.keyFor(platform: 'Fake', roomId: '1'): SourceCheckCategory.playable,
      });

      expect(store.categoryFor(_room('1')), SourceCheckCategory.playable);
    });
  });

  group('countIn', () {
    test('只统计传入列表里的房间，切换平台后计数随列表变化', () {
      store.recordAll(<String, SourceCheckCategory>{
        'fake:p1': SourceCheckCategory.playable,
        'fake:p2': SourceCheckCategory.playable,
        'other:p1': SourceCheckCategory.playable,
        'other:n1': SourceCheckCategory.unplayable,
      });
      final List<LiveRoom> fakeRooms = <LiveRoom>[_room('p1'), _room('p2'), _room('u1')];
      final List<LiveRoom> otherRooms = <LiveRoom>[_room('p1', platform: 'other'), _room('n1', platform: 'other')];

      expect(store.countOf(SourceCheckCategory.playable), 3);
      expect(store.countIn(fakeRooms, SourceCheckCategory.playable), 2);
      expect(store.countIn(otherRooms, SourceCheckCategory.playable), 1);
      expect(store.countIn(otherRooms, SourceCheckCategory.unplayable), 1);
      expect(store.countIn(<LiveRoom>[_room('u9')], SourceCheckCategory.playable), 0);
    });

    test('没有结果的列表不显示筛选条', () {
      store.recordAll(<String, SourceCheckCategory>{'other:p1': SourceCheckCategory.playable});

      expect(store.hasAnyResultIn(<LiveRoom>[_room('p1')]), isFalse);
      expect(store.hasAnyResultIn(<LiveRoom>[_room('p1', platform: 'other')]), isTrue);
    });
  });

  group('arrange', () {
    test('按可播放、不可播放、未开播、错误、未知排序且同类保持原顺序', () {
      final List<LiveRoom> rooms = <LiveRoom>[
        _room('u1'),
        _room('e1'),
        _room('o1'),
        _room('n1'),
        _room('p1'),
        _room('p2'),
        _room('u2'),
      ];
      store.recordAll(<String, SourceCheckCategory>{
        'fake:p1': SourceCheckCategory.playable,
        'fake:p2': SourceCheckCategory.playable,
        'fake:n1': SourceCheckCategory.unplayable,
        'fake:o1': SourceCheckCategory.offline,
        'fake:e1': SourceCheckCategory.error,
      });

      final List<LiveRoom> ordered = store.arrange(rooms);

      expect(ordered.map((LiveRoom room) => room.roomId).toList(), <String>['p1', 'p2', 'n1', 'o1', 'e1', 'u1', 'u2']);
    });

    test('按分类筛选时排除未检测房间', () {
      final List<LiveRoom> rooms = <LiveRoom>[_room('1'), _room('2'), _room('3')];
      store.recordAll(<String, SourceCheckCategory>{
        'fake:1': SourceCheckCategory.playable,
        'fake:2': SourceCheckCategory.error,
      });

      expect(store.arrange(rooms, category: SourceCheckCategory.playable).map((LiveRoom room) => room.roomId), <String>[
        '1',
      ]);
      expect(store.arrange(rooms, category: SourceCheckCategory.offline), isEmpty);
    });
  });
}
