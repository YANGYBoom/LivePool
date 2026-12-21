import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/models/live_area.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/plugins/angel/site/plugin_live_site.dart';

AngelPluginLiveSite _siteWith(Future<String> Function(String function, Map<String, Object?> payload) invoker) {
  return AngelPluginLiveSite(siteId: 'angel_xiaoxinxin', displayName: '小心心直播', invoker: invoker);
}

LiveRoom _room(String roomId) => LiveRoom(roomId: roomId, platform: 'angel_xiaoxinxin');

String _detail(String liveState) => jsonEncode(<String, Object?>{
  'roomId': 'xxx_1_2',
  'userId': '2',
  'userName': '主播',
  'roomTitle': '标题',
  'liveState': liveState,
});

void main() {
  test('关注页刷新走轻量 getLiveState，返回 liveState=1 时在播', () async {
    final functions = <String>[];
    final site = _siteWith((String function, Map<String, Object?> payload) async {
      functions.add(function);
      expect(payload['roomId'], 'xxx_1_2');
      return jsonEncode(<String, Object?>{'liveState': '1'});
    });

    final stored = LiveRoom(
      roomId: 'xxx_1_2',
      platform: 'angel_xiaoxinxin',
      title: '已有标题',
      nick: '已有主播',
      cover: 'https://example.com/cover.jpg',
    );
    final refreshed = await site.getRoomDetailForRefresh(stored);
    expect(refreshed.liveStatus, LiveStatus.live);
    expect(functions, <String>['getLiveState'], reason: '资料齐全时状态刷新不该再拉完整详情');
  });

  test('完整详情失败但轻量状态可用时，关注页仍能显示在播', () async {
    final site = _siteWith((String function, Map<String, Object?> payload) async {
      if (function == 'getRoomDetail') {
        throw StateError('detail upstream failed');
      }
      return jsonEncode(<String, Object?>{'liveState': 'live'});
    });

    final refreshed = await site.getRoomDetailForRefresh(_room('xxx_1_2'));
    expect(refreshed.liveStatus, LiveStatus.live);
  });

  test('老插件没实现 getLiveState 时回退到完整详情', () async {
    final functions = <String>[];
    final site = _siteWith((String function, Map<String, Object?> payload) async {
      functions.add(function);
      if (function == 'getLiveState') {
        throw StateError('UNSUPPORTED: plugin does not implement getLiveState');
      }
      return _detail('3');
    });

    final refreshed = await site.getRoomDetailForRefresh(_room('xxx_1_2'));
    expect(refreshed.liveStatus, LiveStatus.offline);
    expect(functions, <String>['getLiveState', 'getRoomDetail']);
  });

  test('轻量状态返回空值时不把房间误判成未开播，而是回退详情', () async {
    final site = _siteWith((String function, Map<String, Object?> payload) async {
      if (function == 'getLiveState') return jsonEncode(<String, Object?>{});
      return _detail('1');
    });

    final refreshed = await site.getRoomDetailForRefresh(_room('xxx_1_2'));
    expect(refreshed.liveStatus, LiveStatus.live);
  });

  test('状态查询超时后不再发起更慢的详情请求', () async {
    final functions = <String>[];
    final site = AngelPluginLiveSite(
      siteId: 'angel_xiaoxinxin',
      displayName: '小心心直播',
      statusCallTimeout: const Duration(milliseconds: 10),
      invoker: (String function, Map<String, Object?> payload) async {
        functions.add(function);
        if (function == 'getLiveState') {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        return _detail('1');
      },
    );

    await expectLater(site.getRoomDetailForRefresh(_room('xxx_1_2')), throwsA(isA<Exception>()));
    expect(functions, <String>['getLiveState']);
  });

  test('插件报告 unknow 时状态为未知，绝不猜成在播', () async {
    final site = _siteWith((String function, Map<String, Object?> payload) async {
      return jsonEncode(<String, Object?>{'liveState': 'unknow'});
    });

    final refreshed = await site.getRoomDetailForRefresh(_room('xxx_1_2'));
    expect(refreshed.liveStatus, LiveStatus.unknown);
  });

  test('轻量状态回包带主播资料时，关注页顺手刷新标题/昵称/封面', () async {
    final site = _siteWith((String function, Map<String, Object?> payload) async {
      return jsonEncode(<String, Object?>{
        'roomId': 'xxx_1_2',
        'userId': '2',
        'userName': '真实主播名',
        'roomTitle': '真实直播间标题',
        'roomCover': 'https://static.xiaoxinxin.com/real-cover.png',
        'userHeadImg': 'https://static.xiaoxinxin.com/real-avatar.png',
        'liveState': '1',
      });
    });
    final stored = LiveRoom(
      roomId: 'xxx_1_2',
      platform: 'angel_xiaoxinxin',
      title: '小心心直播',
      nick: '小心心直播',
      cover: '',
      avatar: '',
    );

    final refreshed = await site.getRoomDetailForRefresh(stored);
    expect(refreshed.liveStatus, LiveStatus.live);
    expect(refreshed.title, '真实直播间标题');
    expect(refreshed.nick, '真实主播名');
    expect(refreshed.cover, 'https://static.xiaoxinxin.com/real-cover.png');
    expect(refreshed.avatar, 'https://static.xiaoxinxin.com/real-avatar.png');
  });

  test('轻量状态只回占位资料时仍会补拉详情恢复封面/主播名/标题', () async {
    final functions = <String>[];
    final site = _siteWith((String function, Map<String, Object?> payload) async {
      functions.add(function);
      if (function == 'getLiveState') {
        return jsonEncode(<String, Object?>{
          'roomId': 'xxx_1_2',
          'userId': '2',
          'userName': '小心心直播',
          'roomTitle': '小心心直播',
          'roomCover': 'https://static.xiaoxinxin.com/default.png',
          'liveState': '1',
        });
      }
      return jsonEncode(<String, Object?>{
        'roomId': 'xxx_1_2',
        'userId': '2',
        'userName': '真实主播名',
        'roomTitle': '真实直播间标题',
        'roomCover': 'https://static.xiaoxinxin.com/real-cover.png',
        'liveState': '1',
      });
    });
    final stored = LiveRoom(
      roomId: 'xxx_1_2',
      platform: 'angel_xiaoxinxin',
      title: '小心心直播',
      nick: '小心心直播',
      cover: 'https://static.xiaoxinxin.com/default.png',
    );

    final refreshed = await site.getRoomDetailForRefresh(stored);
    expect(functions, <String>['getLiveState', 'getRoomDetail']);
    expect(refreshed.liveStatus, LiveStatus.live);
    expect(refreshed.title, '真实直播间标题');
    expect(refreshed.nick, '真实主播名');
    expect(refreshed.cover, 'https://static.xiaoxinxin.com/real-cover.png');
  });

  test('其它插件只回状态时，占位关注卡片会补拉详情恢复封面/主播名/标题', () async {
    final functions = <String>[];
    final site = AngelPluginLiveSite(
      siteId: 'angel_bilibili',
      displayName: 'B站直播',
      invoker: (String function, Map<String, Object?> payload) async {
        functions.add(function);
        if (function == 'getLiveState') {
          return jsonEncode(<String, Object?>{'liveState': 'live'});
        }
        return jsonEncode(<String, Object?>{
          'roomId': '12345',
          'userName': '真实主播',
          'roomTitle': '真实标题',
          'roomCover': 'https://example.com/cover.jpg',
          'userHeadImg': 'https://example.com/avatar.jpg',
          // 详情里的状态故意滞后，状态必须以轻量接口为准。
          'liveState': 'close',
        });
      },
    );
    final stored = LiveRoom(
      roomId: '12345',
      platform: 'angel_bilibili',
      title: 'B站直播',
      nick: 'B站直播',
      cover: '',
    );

    final refreshed = await site.getRoomDetailForRefresh(stored);
    expect(functions, <String>['getLiveState', 'getRoomDetail']);
    expect(refreshed.liveStatus, LiveStatus.live);
    expect(refreshed.title, '真实标题');
    expect(refreshed.nick, '真实主播');
    expect(refreshed.cover, 'https://example.com/cover.jpg');
  });

  test('补拉详情失败时保留已拿到的状态，不让房间掉进 unknown', () async {
    final site = AngelPluginLiveSite(
      siteId: 'angel_huya',
      displayName: '虎牙直播',
      invoker: (String function, Map<String, Object?> payload) async {
        if (function == 'getLiveState') {
          return jsonEncode(<String, Object?>{'liveState': 'live'});
        }
        throw StateError('detail upstream failed');
      },
    );
    final stored = LiveRoom(
      roomId: '99',
      platform: 'angel_huya',
      title: '虎牙直播',
      nick: '虎牙直播',
      cover: '',
    );

    final refreshed = await site.getRoomDetailForRefresh(stored);
    expect(refreshed.liveStatus, LiveStatus.live);
  });

  test('插件回占位标题和昵称时不覆盖已存的真实资料', () async {
    final site = _siteWith((String function, Map<String, Object?> payload) async {
      return jsonEncode(<String, Object?>{
        'roomId': 'xxx_1_2',
        'userName': '小心心直播',
        'roomTitle': '小心心直播',
        'roomCover': 'https://static.xiaoxinxin.com/default.png',
        'liveState': '3',
      });
    });
    final stored = LiveRoom(
      roomId: 'xxx_1_2',
      platform: 'angel_xiaoxinxin',
      title: '真实标题',
      nick: '真实主播',
      cover: 'https://real/cover.png',
    );

    final refreshed = await site.getRoomDetailForRefresh(stored);
    expect(refreshed.liveStatus, LiveStatus.offline);
    expect(refreshed.title, '真实标题');
    expect(refreshed.nick, '真实主播');
    expect(refreshed.cover, 'https://real/cover.png');
  });

  test('插件返回 liveState=3 时刷新后为未开播（小心心的下播状态）', () async {
    final site = _siteWith((String function, Map<String, Object?> payload) async => _detail('3'));

    final refreshed = await site.getRoomDetailForRefresh(_room('xxx_1_2'));
    expect(refreshed.liveStatus, LiveStatus.offline);
  });

  test('列表里 liveState=3 的房间也按未开播处理', () async {
    final site = _siteWith((String function, Map<String, Object?> payload) async {
      expect(function, 'getRooms');
      return jsonEncode(<Object?>[
        <String, Object?>{'roomId': 'xxx_1_2', 'userId': '2', 'liveState': '1'},
        <String, Object?>{'roomId': 'xxx_3_4', 'userId': '4', 'liveState': '3'},
      ]);
    });

    final rooms = await site.getCategoryRooms(LiveArea(platform: 'angel_xiaoxinxin', areaId: 'hot', areaType: ''));
    expect(rooms.map((LiveRoom r) => r.liveStatus).toList(), <LiveStatus>[LiveStatus.live, LiveStatus.offline]);
  });
}
