import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/plugins/angel/site/plugin_live_site.dart';
import 'package:livepool/plugins/angel/site/plugin_site_catalog.dart';

/// 与「直播聚合」（liveall 3.0.8）一致的目录结构子集：来秀带二级分区，
/// VV星球是扁平分组，Stripchat 每个性别分组下挂标签。
const List<Map<String, Object?>> _liveAllCategories = <Map<String, Object?>>[
  <String, Object?>{
    'id': 'laixiu',
    'parentId': '',
    'title': '🎤来秀直播',
    'icon': '',
    'subList': <Object?>[
      <String, Object?>{'id': 'laixiu_all', 'parentId': 'laixiu', 'title': '全部直播', 'icon': ''},
      <String, Object?>{'id': 'laixiu_hot', 'parentId': 'laixiu', 'title': '热度排行', 'icon': ''},
      <String, Object?>{'id': 'laixiu_dance', 'parentId': 'laixiu', 'title': '舞蹈', 'icon': ''},
    ],
  },
  <String, Object?>{'id': 'vvxq', 'parentId': '', 'title': '🪐VV星球', 'icon': '', 'subList': <Object?>[]},
  <String, Object?>{
    'id': 'stripchat_girls',
    'parentId': '',
    'title': '🌍女主播',
    'icon': '',
    'subList': <Object?>[
      <String, Object?>{'id': 'recommended', 'parentId': 'stripchat_girls', 'title': '推荐', 'icon': ''},
      <String, Object?>{'id': 'tagLanguageChinese', 'parentId': 'stripchat_girls', 'title': '🇨🇳中国', 'icon': ''},
    ],
  },
  <String, Object?>{
    'id': 'stripchat_men',
    'parentId': '',
    'title': '🌍男主播',
    'icon': '',
    'subList': <Object?>[
      <String, Object?>{'id': 'recommended', 'parentId': 'stripchat_men', 'title': '推荐', 'icon': ''},
    ],
  },
];

Map<String, Object?> _listRoom(
  String roomId, {
  String userName = '',
  String roomTitle = '',
  String roomCover = '',
  String userId = '',
  String? liveState,
  String? liveWatchedCount,
}) {
  return <String, Object?>{
    'roomId': roomId,
    'userId': userId,
    'userName': userName,
    'roomTitle': roomTitle,
    'roomCover': roomCover,
    'userHeadImg': roomCover,
    'liveState': liveState,
    'liveWatchedCount': liveWatchedCount,
  };
}

AngelPluginLiveSite _liveAllSite(Future<String> Function(String function, Map<String, Object?> payload) invoker) {
  return AngelPluginLiveSite(
    siteId: 'angel_liveall',
    displayName: '直播聚合',
    verifyStateFromRoomList: true,
    statusCallTimeout: const Duration(seconds: 2),
    invoker: invoker,
  );
}

void main() {
  test('直播聚合：房间还在对应子平台的直播列表里就是在播，并带出列表里的最新资料', () async {
    final functions = <String>[];
    final getRoomsPayloads = <Map<String, Object?>>[];
    final site = _liveAllSite((String function, Map<String, Object?> payload) async {
      functions.add(function);
      if (function == 'getCategories') {
        return jsonEncode(_liveAllCategories);
      }
      if (function == 'getRooms') {
        getRoomsPayloads.add(Map<String, Object?>.from(payload));
        if (payload['id'] == 'laixiu_all' && payload['parentId'] == 'laixiu') {
          return jsonEncode(<Object?>[
            _listRoom(
              'laixiu@100',
              userName: '小美',
              roomTitle: '👁321',
              roomCover: 'http://img.example/lx.jpg',
              userId: '100',
              liveState: '1',
              liveWatchedCount: '321',
            ),
            _listRoom(
              'laixiu@200',
              userName: '别人',
              roomTitle: '👁9',
              roomCover: 'http://img.example/other.jpg',
              userId: '200',
              liveState: '1',
              liveWatchedCount: '9',
            ),
          ]);
        }
        return jsonEncode(<Object?>[]);
      }
      fail('直播列表核验不该再调用 $function');
    });

    final stored = LiveRoom(
      roomId: 'laixiu@100',
      platform: 'angel_liveall',
      title: '旧标题',
      nick: '小美',
      cover: 'http://img.example/old.jpg',
      watching: '12',
    );

    final refreshed = await site.getRoomDetailForRefresh(stored);
    expect(refreshed.liveStatus, LiveStatus.live);
    expect(refreshed.title, '👁321');
    expect(refreshed.nick, '小美');
    expect(refreshed.cover, 'http://img.example/lx.jpg');
    expect(refreshed.watching, '321');
    expect(functions, <String>['getCategories', 'getRooms']);
    // 来秀查的是「全部直播」分区，不是热度排行/舞蹈这些子项。
    expect(getRoomsPayloads.single['id'], 'laixiu_all');
    expect(getRoomsPayloads.single['parentId'], 'laixiu');
    expect(getRoomsPayloads.single['page'], 1);
  });

  test('直播聚合：房间不在直播列表里就是未开播，保留本地已存的资料', () async {
    final functions = <String>[];
    final site = _liveAllSite((String function, Map<String, Object?> payload) async {
      functions.add(function);
      if (function == 'getCategories') {
        return jsonEncode(_liveAllCategories);
      }
      if (function == 'getRooms') {
        return jsonEncode(<Object?>[_listRoom('laixiu@200', userName: '别人', roomTitle: '👁9', liveState: '1')]);
      }
      fail('直播列表核验不该再调用 $function');
    });

    final stored = LiveRoom(
      roomId: 'laixiu@100',
      platform: 'angel_liveall',
      title: '小美的直播间',
      nick: '小美',
      cover: 'http://img.example/old.jpg',
      watching: '12',
    );

    final refreshed = await site.getRoomDetailForRefresh(stored);
    expect(refreshed.liveStatus, LiveStatus.offline);
    expect(refreshed.status, isFalse);
    expect(refreshed.title, '小美的直播间');
    expect(refreshed.nick, '小美');
    expect(refreshed.cover, 'http://img.example/old.jpg');
    expect(functions, <String>['getCategories', 'getRooms']);
  });

  test('直播聚合：VV星球的播放地址变了，仍按同一间房匹配为在播', () async {
    final site = _liveAllSite((String function, Map<String, Object?> payload) async {
      if (function == 'getCategories') {
        return jsonEncode(_liveAllCategories);
      }
      if (function == 'getRooms') {
        expect(payload['id'], 'vvxq');
        return jsonEncode(<Object?>[
          _listRoom(
            'vvxq@LP117396992@@https://new.example/b.m3u8',
            userName: 'VV真实主播',
            roomTitle: '武汉 | 在线395',
            roomCover: 'http://img.example/vv.jpg',
            userId: 'LP117396992',
            liveState: '1',
            liveWatchedCount: '395',
          ),
        ]);
      }
      fail('unexpected function $function');
    });

    final stored = LiveRoom(
      roomId: 'vvxq@LP117396992@@https://old.example/a.m3u8',
      platform: 'angel_liveall',
      title: '武汉 | 在线212',
      nick: 'VV星球主播',
      cover: 'http://img.example/vv-old.jpg',
    );

    final refreshed = await site.getRoomDetailForRefresh(stored);
    expect(refreshed.liveStatus, LiveStatus.live);
    expect(refreshed.nick, 'VV真实主播');
    expect(refreshed.title, '武汉 | 在线395');
    expect(refreshed.cover, 'http://img.example/vv.jpg');
  });

  test('直播聚合：同一轮刷新里同一子平台的多个房间只拉一次直播列表', () async {
    var categoryCalls = 0;
    var roomListCalls = 0;
    final site = _liveAllSite((String function, Map<String, Object?> payload) async {
      if (function == 'getCategories') {
        categoryCalls += 1;
        return jsonEncode(_liveAllCategories);
      }
      if (function == 'getRooms') {
        roomListCalls += 1;
        return jsonEncode(<Object?>[
          _listRoom('laixiu@100', userName: '小美', roomTitle: '👁321', liveState: '1'),
          _listRoom('laixiu@200', userName: '阿强', roomTitle: '👁15', liveState: '1'),
        ]);
      }
      fail('unexpected function $function');
    });

    final first = await site.getRoomDetailForRefresh(
      LiveRoom(roomId: 'laixiu@100', platform: 'angel_liveall', title: '小美', nick: '小美'),
    );
    final second = await site.getRoomDetailForRefresh(
      LiveRoom(roomId: 'laixiu@200', platform: 'angel_liveall', title: '阿强', nick: '阿强'),
    );

    expect(first.liveStatus, LiveStatus.live);
    expect(second.liveStatus, LiveStatus.live);
    expect(second.title, '👁15');
    expect(categoryCalls, 1);
    expect(roomListCalls, 1);
  });

  test('直播聚合：直播列表拉取失败时本次刷新失败，而不是沿用插件写死的在播', () async {
    final functions = <String>[];
    final site = _liveAllSite((String function, Map<String, Object?> payload) async {
      functions.add(function);
      if (function == 'getCategories') {
        return jsonEncode(_liveAllCategories);
      }
      if (function == 'getRooms') {
        throw StateError('EMPTY: 来秀列表为空');
      }
      // 即使插件这里的 getLiveState 会固定回在播，也不能被用到。
      return jsonEncode(<String, Object?>{'liveState': '1'});
    });

    await expectLater(
      site.getRoomDetailForRefresh(LiveRoom(roomId: 'laixiu@100', platform: 'angel_liveall')),
      throwsA(isA<Exception>()),
    );
    expect(functions, isNot(contains('getLiveState')));
    expect(functions, isNot(contains('getRoomDetail')));
  });

  test('直播聚合：Stripchat 子平台按性别分组核验，liveState=0 的模型算未开播', () async {
    final payloads = <Map<String, Object?>>[];
    final site = _liveAllSite((String function, Map<String, Object?> payload) async {
      if (function == 'getCategories') {
        return jsonEncode(_liveAllCategories);
      }
      if (function == 'getRooms') {
        payloads.add(Map<String, Object?>.from(payload));
        if (payload['id'] == 'stripchat_girls') {
          return jsonEncode(<Object?>[
            _listRoom(
              'stripchat@111',
              userName: '🇺🇸Alice',
              roomTitle: '🔴直播中 👤465人',
              liveState: '1',
              liveWatchedCount: '465',
            ),
            _listRoom('stripchat@222', userName: '🇺🇸Bob', roomTitle: '⚫已下播', liveState: '0', liveWatchedCount: '0'),
          ]);
        }
        if (payload['id'] == 'stripchat_men') {
          return jsonEncode(<Object?>[
            _listRoom(
              'stripchat@333',
              userName: '🇺🇸Carl',
              roomTitle: '🔴直播中 👤12人',
              liveState: '1',
              liveWatchedCount: '12',
            ),
          ]);
        }
        return jsonEncode(<Object?>[]);
      }
      fail('unexpected function $function');
    });

    final live = await site.getRoomDetailForRefresh(
      LiveRoom(
        roomId: 'stripchat@111',
        platform: 'angel_liveall',
        title: '旧标题',
        nick: 'Alice',
        cover: 'http://img.example/a.jpg',
      ),
    );
    final offline = await site.getRoomDetailForRefresh(
      LiveRoom(
        roomId: 'stripchat@222',
        platform: 'angel_liveall',
        title: '旧标题',
        nick: 'Bob',
        cover: 'http://img.example/b.jpg',
      ),
    );

    expect(live.liveStatus, LiveStatus.live);
    expect(live.title, '🔴直播中 👤465人');
    expect(offline.liveStatus, LiveStatus.offline);
    expect(offline.nick, '🇺🇸Bob');
    expect(offline.title, '⚫已下播');
    // 两个性别分组各查一次，后续命中缓存。
    expect(payloads.map((Map<String, Object?> p) => p['id']).toList(), <Object?>['stripchat_girls', 'stripchat_men']);
  });

  test('直播聚合：只有列在白名单里的插件才启用直播列表核验', () {
    expect(roomListStateVerificationFor('liveall'), isTrue);
    expect(roomListStateVerificationFor('angel_liveall'), isTrue);
    expect(roomListStateVerificationFor('angel_huajiao'), isFalse);
    expect(roomListStateVerificationFor('angel_xiaoxinxin'), isFalse);
  });
}
