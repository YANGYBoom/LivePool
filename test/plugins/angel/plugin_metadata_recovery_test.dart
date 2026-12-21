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

void main() {
  test('插件详情把数字房间号当昵称返回时，不覆盖已存的真实主播名与封面', () async {
    final functions = <String>[];
    final site = _site('angel_stripchat', 'Stripchat', (String function, Map<String, Object?> payload) async {
      functions.add(function);
      if (function == 'getLiveState') {
        return jsonEncode(<String, Object?>{'liveState': '1'});
      }
      if (function == 'getRoomDetail') {
        return jsonEncode(<String, Object?>{
          'roomId': '290582547',
          'userName': '290582547',
          'roomTitle': '',
          'roomCover': '',
          'userHeadImg': '',
          'userId': '290582547',
          'liveState': '1',
        });
      }
      if (function == 'getPlayback') {
        return jsonEncode(<Object?>[]);
      }
      fail('unexpected function $function');
    });

    final stored = LiveRoom(
      roomId: '290582547',
      platform: 'angel_stripchat',
      title: '🔴直播中 👤465人',
      nick: '🇺🇸Alice',
      cover: 'https://img.example/alice.jpg',
      avatar: 'https://img.example/alice.jpg',
    );

    final refreshed = await site.getRoomDetailForRefresh(stored);
    expect(refreshed.liveStatus, LiveStatus.live);
    expect(refreshed.nick, '🇺🇸Alice');
    expect(refreshed.title, '🔴直播中 👤465人');
    expect(refreshed.cover, 'https://img.example/alice.jpg');
    // 裸数字的房间号没有可搜索的主播名，不应再发无意义的搜索请求。
    expect(functions, isNot(contains('search')));

    final detail = await site.getRoomDetail(stored);
    expect(detail.nick, '🇺🇸Alice');
    expect(detail.title, '🔴直播中 👤465人');
    expect(detail.cover, 'https://img.example/alice.jpg');
  });

  test('聚合插件详情用内部编号+播放地址当昵称时，保留列表里的主播名/标题/封面', () async {
    final functions = <String>[];
    final site = _site('angel_liveall', '直播聚合', (String function, Map<String, Object?> payload) async {
      functions.add(function);
      if (function == 'getRoomDetail') {
        return jsonEncode(<String, Object?>{
          'roomId': 'vvxq@LP117396992@@https://liveplay.example/a.m3u8',
          'userName': 'LP117396992@@https://liveplay.example/a.m3u8',
          'roomTitle': 'VV星球',
          'roomCover': '',
          'userId': 'LP117396992@@https://liveplay.example/a.m3u8',
          'liveState': '1',
        });
      }
      if (function == 'getPlayback') {
        return jsonEncode(<Object?>[]);
      }
      fail('unexpected function $function');
    });

    final stored = LiveRoom(
      roomId: 'vvxq@LP117396992@@https://liveplay.example/a.m3u8',
      platform: 'angel_liveall',
      title: '武汉 | 在线212',
      nick: 'VV星球主播',
      cover: 'https://img.example/vv.jpg',
    );

    final detail = await site.getRoomDetail(stored);
    expect(detail.nick, 'VV星球主播');
    expect(detail.title, '武汉 | 在线212');
    expect(detail.cover, 'https://img.example/vv.jpg');
    expect(functions, isNot(contains('search')));
  });

  test('存量聚合关注记录的主播名已退化成内部编号时，通过插件搜索找回真实资料', () async {
    const String compositeId = 'vvxq@LP117396992@@https://liveplay.example/a.m3u8';
    final functions = <String>[];
    final searchKeywords = <String>[];
    final site = _site('angel_liveall', '直播聚合', (String function, Map<String, Object?> payload) async {
      functions.add(function);
      if (function == 'getLiveState') {
        return jsonEncode(<String, Object?>{'liveState': '1'});
      }
      if (function == 'getRoomDetail') {
        return jsonEncode(<String, Object?>{
          'roomId': compositeId,
          'userName': 'LP117396992@@https://liveplay.example/a.m3u8',
          'roomTitle': 'VV星球',
          'roomCover': '',
          'userId': 'LP117396992@@https://liveplay.example/a.m3u8',
          'liveState': '1',
        });
      }
      if (function == 'search') {
        searchKeywords.add('${payload['keyword']}');
        return jsonEncode(<Object?>[
          if (payload['keyword'] == 'LP117396992')
            <String, Object?>{
              'roomId': compositeId,
              'userId': 'LP117396992',
              'userName': 'VV真实主播',
              'roomTitle': '在线395',
              'roomCover': 'https://img.example/vv-real.jpg',
              'userHeadImg': 'https://img.example/vv-real.jpg',
              'liveState': '1',
              'liveWatchedCount': '395',
            },
        ]);
      }
      fail('unexpected function $function');
    });

    final corrupted = LiveRoom(
      roomId: compositeId,
      platform: 'angel_liveall',
      title: 'VV星球',
      nick: 'LP117396992@@https://liveplay.example/a.m3u8',
      cover: '',
    );

    final refreshed = await site.getRoomDetailForRefresh(corrupted);
    expect(refreshed.liveStatus, LiveStatus.live);
    expect(refreshed.nick, 'VV真实主播');
    expect(refreshed.title, '在线395');
    expect(refreshed.cover, 'https://img.example/vv-real.jpg');
    expect(searchKeywords.first, 'LP117396992');
    expect(functions.take(3), <String>['getLiveState', 'getRoomDetail', 'search']);
  });

  test('搜索补全只接受房间身份一致的结果', () async {
    const String compositeId = 'vvxq@LP117396992@@https://liveplay.example/a.m3u8';
    final site = _site('angel_liveall', '直播聚合', (String function, Map<String, Object?> payload) async {
      if (function == 'getRoomDetail') {
        return jsonEncode(<String, Object?>{
          'roomId': compositeId,
          'userName': 'LP117396992@@https://liveplay.example/a.m3u8',
          'roomTitle': 'VV星球',
          'liveState': '1',
        });
      }
      if (function == 'search') {
        return jsonEncode(<Object?>[
          <String, Object?>{
            'roomId': 'vvxq@OTHER@@https://liveplay.example/b.m3u8',
            'userName': '别的主播',
            'roomTitle': '在线999',
            'roomCover': 'https://img.example/other.jpg',
            'liveState': '1',
          },
        ]);
      }
      if (function == 'getPlayback') return jsonEncode(<Object?>[]);
      fail('unexpected function $function');
    });

    final corrupted = LiveRoom(
      roomId: compositeId,
      platform: 'angel_liveall',
      title: 'VV星球',
      nick: 'LP117396992@@https://liveplay.example/a.m3u8',
    );

    final detail = await site.getRoomDetail(corrupted);
    expect(detail.nick, isNot('别的主播'));
    expect(detail.cover, isEmpty);
  });

  test('未开播时插件只返回空资料或详情报错，仍保留标题封面并用标题补齐主播名', () async {
    final site = _site('angel_huajiao', '花椒直播', (String function, Map<String, Object?> payload) async {
      if (function == 'getLiveState') {
        return jsonEncode(<String, Object?>{'liveState': '0'});
      }
      if (function == 'getRoomDetail') {
        throw StateError('offline detail unavailable');
      }
      fail('unexpected function $function');
    });

    final stored = LiveRoom(
      roomId: 'huajiao_123',
      platform: 'angel_huajiao',
      title: '绝绝子爱跳舞💃',
      nick: '',
      cover: 'https://img.example/huajiao.jpg',
    );

    final refreshed = await site.getRoomDetailForRefresh(stored);
    expect(refreshed.liveStatus, LiveStatus.offline);
    expect(refreshed.title, '绝绝子爱跳舞💃');
    expect(refreshed.nick, '绝绝子爱跳舞💃');
    expect(refreshed.cover, 'https://img.example/huajiao.jpg');
  });

  test('未开播时插件回平台占位资料，使用之前见过的真实资料兜底', () async {
    final functions = <String>[];
    final site = _site('angel_xiaoxinxin_cache', '小心心直播', (String function, Map<String, Object?> payload) async {
      functions.add(function);
      if (function == 'getPlayback') {
        return jsonEncode(<Object?>[]);
      }
      if (function == 'search') {
        return jsonEncode(<Object?>[]);
      }
      final bool isLiveCall = !functions.contains('getLiveState');
      if (isLiveCall && function == 'getRoomDetail') {
        return jsonEncode(<String, Object?>{
          'roomId': 'xxx_55',
          'userId': '55',
          'userName': '真实主播',
          'roomTitle': '真实直播间标题',
          'roomCover': 'https://img.example/real-cover.jpg',
          'userHeadImg': 'https://img.example/real-avatar.jpg',
          'liveState': '1',
        });
      }
      if (function == 'getLiveState') {
        return jsonEncode(<String, Object?>{
          'roomId': 'xxx_55',
          'userId': '55',
          'userName': '小心心直播',
          'roomTitle': '小心心直播',
          'roomCover': '',
          'liveState': '3',
        });
      }
      if (function == 'getRoomDetail') {
        return jsonEncode(<String, Object?>{
          'roomId': 'xxx_55',
          'userId': '55',
          'userName': '小心心直播',
          'roomTitle': '小心心直播',
          'roomCover': '',
          'liveState': '3',
        });
      }
      fail('unexpected function $function');
    });

    // 在线时见过真实资料并写入本地缓存。
    await site.getRoomDetail(LiveRoom(roomId: 'xxx_55', platform: 'angel_xiaoxinxin_cache'));

    final placeholder = LiveRoom(
      roomId: 'xxx_55',
      platform: 'angel_xiaoxinxin_cache',
      title: '小心心直播',
      nick: '小心心直播',
      cover: '',
    );
    final refreshed = await site.getRoomDetailForRefresh(placeholder);
    expect(refreshed.liveStatus, LiveStatus.offline);
    expect(refreshed.title, '真实直播间标题');
    expect(refreshed.nick, '真实主播');
    expect(refreshed.cover, 'https://img.example/real-cover.jpg');
    expect(refreshed.avatar, 'https://img.example/real-avatar.jpg');
  });

  test('插件只给标题不给 userName 时用标题补齐主播名', () async {
    final site = _site('angel_huajiao_list', '花椒直播', (String function, Map<String, Object?> payload) async {
      if (function == 'search') {
        return jsonEncode(<Object?>[
          <String, Object?>{
            'roomId': 'huajiao_88',
            'userName': '',
            'roomTitle': '新人布丁爱跳舞',
            'roomCover': 'https://img.example/pudding.jpg',
            'liveState': '1',
          },
        ]);
      }
      fail('unexpected function $function');
    });

    final rooms = await site.searchRooms('布丁');
    expect(rooms.single.title, '新人布丁爱跳舞');
    expect(rooms.single.nick, '新人布丁爱跳舞');
    expect(rooms.single.cover, 'https://img.example/pudding.jpg');
  });
}
