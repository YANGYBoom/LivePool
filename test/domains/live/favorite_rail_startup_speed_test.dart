import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/domains/live/presentation/favorite/favorite_startup_policy.dart';
import 'package:livepool/domains/live/presentation/popular/favorite_room_rail.dart';

/// 首页「正在直播」横排的启动延迟。
///
/// 症状：冷启动后横排要等很久才出人。根因是启动校验先把每间房的状态清成
/// unknown（[markFavoriteRoomsPendingVerification]），而横排只收 isLiveNow，
/// 于是一开始必然是空的；全部房间校验完才一次性发布，慢的那一间（单房超时
/// 10s）就把整个横排拖住了。
///
/// 修法不是「假装在播」，而是把已确认的结果立刻叠回预览 —— 下面这组断言
/// 盯的就是这个语义：只更新状态、不新增房间、不撒谎。
LiveRoom _room(String platform, String roomId, {LiveStatus status = LiveStatus.unknown, String? nick}) {
  return LiveRoom(platform: platform, roomId: roomId, liveStatus: status, nick: nick);
}

void main() {
  group('applyFavoriteRefreshProgress', () {
    test('已确认开播的房间立刻进横排，不用等整批结束', () {
      final persisted = <LiveRoom>[
        _room('huya', '1', status: LiveStatus.live, nick: 'A'),
        _room('huya', '2', status: LiveStatus.live, nick: 'B'),
        _room('huya', '3', status: LiveStatus.live, nick: 'C'),
      ];
      // 启动校验后的预览：全部 unknown，横排此时是空的。
      final preview = buildFavoriteVerificationPreview(persisted);
      expect(selectHomeFavoriteRailRooms(preview.rooms, const <String>['huya'], 'all'), isEmpty);

      // 第一间房先回来了。它必须立刻出现在横排上。
      final afterFirst = applyFavoriteRefreshProgress(preview.rooms, <String, LiveRoom>{
        'huya:1': _room('huya', '1', status: LiveStatus.live, nick: 'A'),
      });
      final rail = selectHomeFavoriteRailRooms(afterFirst, const <String>['huya'], 'all');
      expect(rail.map((r) => r.roomId), <String>['1']);
    });

    test('只更新状态，不新增也不删除房间', () {
      final preview = <LiveRoom>[
        _room('huya', '1'),
        _room('huya', '2'),
        _room('huya', '3'),
      ];
      final merged = applyFavoriteRefreshProgress(preview, <String, LiveRoom>{
        'huya:2': _room('huya', '2', status: LiveStatus.live),
        // 一个不属于这份快照的 key：不能被塞进来，否则会把已取关的房间复活。
        'huya:99': _room('huya', '99', status: LiveStatus.live),
      });

      expect(merged.length, 3);
      expect(merged.map((r) => r.roomId), <String>['1', '2', '3']);
      expect(merged[1].isLiveNow, isTrue);
      expect(merged[0].isLiveNow, isFalse);
    });

    test('确认下播的房间会被清出横排，不保留上一次的开播状态', () {
      final preview = <LiveRoom>[
        _room('huya', '1', status: LiveStatus.live),
        _room('huya', '2', status: LiveStatus.live),
      ];
      final merged = applyFavoriteRefreshProgress(preview, <String, LiveRoom>{
        'huya:1': _room('huya', '1', status: LiveStatus.offline),
      });
      expect(selectHomeFavoriteRailRooms(merged, const <String>['huya'], 'all').map((r) => r.roomId), <String>['2']);
    });

    test('没有进度时原样返回，顺序不变', () {
      final preview = <LiveRoom>[_room('huya', '1'), _room('bilibili', '2')];
      final merged = applyFavoriteRefreshProgress(preview, const <String, LiveRoom>{});
      expect(merged.map((r) => r.identityKey), preview.map((r) => r.identityKey));
    });
  });

  group('markFavoriteRoomsPendingVerification', () {
    test('启动瞬间不把昨天的开播状态当成现在', () {
      final stale = <LiveRoom>[_room('huya', '1', status: LiveStatus.live)];
      final pending = markFavoriteRoomsPendingVerification(stale);

      expect(pending.single.isLiveNow, isFalse);
      expect(pending.single.effectiveLiveStatus, LiveStatus.unknown);
      // 元信息还在，卡片不会变成空白。
      expect(pending.single.roomId, '1');
    });
  });
}