import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/plugins/angel/site/plugin_live_site.dart';

AngelPluginLiveSite _site(
  String siteId,
  String displayName,
  Future<String> Function(String function, Map<String, Object?> payload) invoker,
) {
  return AngelPluginLiveSite(siteId: siteId, displayName: displayName, invoker: invoker);
}

LiveRoom _stored(String roomId, String platform, {String? title, String? nick, String? cover}) {
  return LiveRoom(
    roomId: roomId,
    platform: platform,
    title: title ?? '旧标题',
    nick: nick ?? '旧主播',
    cover: cover ?? 'https://img.example/cover.jpg',
  );
}

Future<LiveRoom> _refreshWithState(String siteId, String liveState) {
  final site = _site(siteId, siteId, (String function, Map<String, Object?> payload) async {
    expect(function, 'getLiveState');
    return jsonEncode(<String, Object?>{'liveState': liveState});
  });
  return site.getRoomDetailForRefresh(_stored('1001', siteId));
}

void main() {
  test('斗鱼插件的轮播房（video）刷新为回放，而不是状态待确认', () async {
    final refreshed = await _refreshWithState('angel_douyu', 'video');
    expect(refreshed.liveStatus, LiveStatus.replay);
    expect(refreshed.effectiveLiveStatus, LiveStatus.replay);
  });

  test('斗鱼插件的 2 仍按轮播处理', () async {
    final refreshed = await _refreshWithState('angel_douyu', '2');
    expect(refreshed.liveStatus, LiveStatus.carousel);
  });

  test('花椒/Binance/OKX 的状态 2 是回放，不能显示成正在直播', () async {
    for (final String siteId in <String>['angel_huajiao', 'angel_binance', 'angel_okx']) {
      final refreshed = await _refreshWithState(siteId, '2');
      expect(refreshed.liveStatus, LiveStatus.replay, reason: siteId);
    }
  });

  test('Binance/OKX/YouTube/Twitch/Stripchat 的状态 3 是未知，不当作未开播', () async {
    const Map<String, String> sites = <String, String>{
      'angel_binance': 'Binance',
      'angel_okx': 'OKX',
      'angel_youtube-tw': 'YouTube',
      'angel_twitch-live': 'Twitch',
      'angel_twitch-live-test': 'Twitch 测试版',
      'angel_stripchat': 'Stripchat',
    };
    for (final MapEntry<String, String> entry in sites.entries) {
      final refreshed = await _refreshWithState(entry.key, '3');
      expect(refreshed.liveStatus, LiveStatus.unknown, reason: entry.value);
    }
  });

  test('小心心插件的状态 3 仍是未开播（保持既有语义）', () async {
    final refreshed = await _refreshWithState('angel_xiaoxinxin', '3');
    expect(refreshed.liveStatus, LiveStatus.offline);
  });

  test('Stripchat 的门票房状态 2 不算公开直播', () async {
    final refreshed = await _refreshWithState('angel_stripchat', '2');
    expect(refreshed.liveStatus, LiveStatus.unknown);
  });

  test('Stripchat 数字房间号用主播名查询真实开播状态，不再写死在播', () async {
    final payloads = <Map<String, Object?>>[];
    final site = _site('angel_stripchat', 'Stripchat', (String function, Map<String, Object?> payload) async {
      payloads.add(Map<String, Object?>.from(payload));
      if (function == 'getLiveState') {
        // 插件只有拿到用户名才会查真实状态；纯数字房间号固定回 "1"。
        return jsonEncode(<String, Object?>{'liveState': payload['roomId'] == 'alice_01' ? '0' : '1'});
      }
      fail('不该调用 $function');
    });
    final stored = _stored('1234567', 'angel_stripchat', title: '🔴直播中', nick: '🇺🇸alice_01');

    final refreshed = await site.getRoomDetailForRefresh(stored);
    expect(payloads.single['roomId'], 'alice_01');
    expect(refreshed.liveStatus, LiveStatus.offline);
  });

  test('Stripchat 已经拿到用户名房间号时原样透传', () async {
    final payloads = <Map<String, Object?>>[];
    final site = _site('angel_stripchat', 'Stripchat', (String function, Map<String, Object?> payload) async {
      payloads.add(Map<String, Object?>.from(payload));
      return jsonEncode(<String, Object?>{'liveState': '1'});
    });

    final refreshed = await site.getRoomDetailForRefresh(_stored('alice_01', 'angel_stripchat', nick: '🇺🇸alice_01'));
    expect(payloads.single['roomId'], 'alice_01');
    expect(refreshed.liveStatus, LiveStatus.live);
  });

  test('来秀插件没有 getLiveState 且详情是写死在播的占位回包时，刷新为状态待确认', () async {
    final functions = <String>[];
    final site = _site('angel_laixiu', '来秀直播', (String function, Map<String, Object?> payload) async {
      functions.add(function);
      if (function == 'getLiveState') {
        throw StateError('UNSUPPORTED: plugin does not implement getLiveState');
      }
      return jsonEncode(<String, Object?>{
        'roomId': '1001',
        'userId': '1001',
        'userName': '1001',
        'roomTitle': '1001',
        'roomCover': '',
        'userHeadImg': '',
        'liveState': '1',
        'liveWatchedCount': '0',
      });
    });

    final refreshed = await site.getRoomDetailForRefresh(_stored('1001', 'angel_laixiu'));
    expect(functions, <String>['getLiveState', 'getRoomDetail']);
    expect(refreshed.liveStatus, LiveStatus.unknown);
    expect(refreshed.title, '旧标题');
    expect(refreshed.nick, '旧主播');
  });

  test('老插件回退详情且资料真实时，仍按详情返回的在播状态处理', () async {
    final site = _site('angel_legacy', '老插件', (String function, Map<String, Object?> payload) async {
      if (function == 'getLiveState') {
        throw StateError('UNSUPPORTED: plugin does not implement getLiveState');
      }
      return jsonEncode(<String, Object?>{
        'roomId': '1001',
        'userId': '1001',
        'userName': '真实主播',
        'roomTitle': '真实标题',
        'roomCover': 'https://img.example/room.jpg',
        'liveState': '1',
      });
    });

    final refreshed = await site.getRoomDetailForRefresh(_stored('1001', 'angel_legacy'));
    expect(refreshed.liveStatus, LiveStatus.live);
    expect(refreshed.title, '真实标题');
    expect(refreshed.nick, '真实主播');
  });
}
