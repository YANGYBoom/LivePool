import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/models/live_area.dart';
import 'package:livepool/core/models/live_category.dart';
import 'package:livepool/core/models/live_play_quality.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/plugins/angel/runtime/plugin_session.dart' show AngelPluginException;
import 'package:livepool/plugins/angel/site/plugin_live_site.dart';

/// 「只在 JS 内存里反查房间」的插件（小雅 xiaoya 2.1.x）在宿主侧的自救。
///
/// 这类插件的 `getRoomDetail` / `getPlayback` 不自己取数据，只在
/// `getRooms` 灌进内存的那份主播列表里按房间号查找。进程重启、插件会话重建，
/// 或插件自己的 5 分钟缓存过期后，列表是空的，于是**任何房间**都报
/// `NOT_FOUND` —— 用户看到的是「直播间详情打不开，也播不了」。
///
/// 宿主不能改插件，但可以先把它所在分区的主播列表拉一遍（等同插件自己的
/// 懒加载），再重试一次。这里用假 invoker 复现那个状态机，锁住三件事：
/// 1. 冷缓存时详情能靠预热救回来；
/// 2. 预热按「房间所属分区」走，不是把所有分区都拉一遍；
/// 3. 插件真的没有这个房间时，错误照旧抛给上层，不能假装成功。
class _MemoryCachePlugin {
  _MemoryCachePlugin({this.areas = const <String>['cate1']});

  final List<String> areas;
  final Map<String, bool> loaded = <String, bool>{};
  final Map<String, List<Map<String, Object?>>> rooms = <String, List<Map<String, Object?>>>{};
  final List<String> roomCalls = <String>[];
  bool online = true;

  void resetCache() => loaded.clear();

  Future<String> invoke(String function, Map<String, Object?> payload) async {
    switch (function) {
      case 'getCategories':
        return jsonEncode(<Map<String, Object?>>[
          for (final String area in areas)
            <String, Object?>{
              'id': area,
              'title': '分区$area',
              'biz': area,
              'subList': <Map<String, Object?>>[
                <String, Object?>{'id': area, 'parentId': area, 'title': '全部$area', 'biz': area},
              ],
            },
        ]);
      case 'getRooms':
        final String id = '${payload['id'] ?? ''}';
        roomCalls.add(id);
        loaded[id] = true;
        rooms[id] = <Map<String, Object?>>[
          _room('room-$id', '主播$id'),
        ];
        return jsonEncode(rooms[id]);
      case 'getRoomDetail':
      case 'getPlayback':
        final String roomId = '${payload['roomId'] ?? ''}';
        final String? area = _areaOf(roomId);
        if (area == null || loaded[area] != true) {
          // 插件的原始行为：缓存里找不到就抛 NOT_FOUND。
          throw AngelPluginException(code: 'NOT_FOUND', message: 'room not found');
        }
        if (function == 'getPlayback') {
          if (!online) return jsonEncode(<Object?>[]);
          return jsonEncode(<Map<String, Object?>>[
            <String, Object?>{
              'cdn': 'default',
              'displayName': '默认线路',
              'qualitys': <Map<String, Object?>>[
                <String, Object?>{
                  'roomId': roomId,
                  'title': '原画',
                  'qn': 9999,
                  'url': 'https://cdn.example/$roomId.m3u8',
                  'liveCodeType': 'm3u8',
                },
              ],
            },
          ]);
        }
        return jsonEncode(_room(roomId, '主播$roomId'));
      case 'getLiveState':
        return jsonEncode(<String, Object?>{'liveState': '1'});
      default:
        fail('unexpected function $function');
    }
  }

  String? _areaOf(String roomId) {
    for (final String area in areas) {
      if (roomId == 'room-$area') return area;
    }
    return null;
  }

  Map<String, Object?> _room(String roomId, String name) => <String, Object?>{
    'roomId': roomId,
    'userId': roomId,
    'userName': name,
    'roomTitle': name,
    'roomCover': 'https://img.example/$roomId.jpg',
    'userHeadImg': 'https://img.example/$roomId.jpg',
    'liveType': 'xiaoya',
    'liveState': '1',
    'liveWatchedCount': '0',
  };
}

AngelPluginLiveSite _site(_MemoryCachePlugin plugin) =>
    AngelPluginLiveSite(siteId: 'angel_xiaoya', displayName: '小雅直播', invoker: plugin.invoke);

Future<LiveArea> _firstArea(AngelPluginLiveSite site) async {
  final List<LiveCategory> categories = await site.getCategores(1, 100);
  return categories.first.children.first;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
  });

  tearDownAll(() async {
    await Hive.close();
  });

  test('插件内存缓存过期后，详情靠「按分区预热」救回来', () async {
    // 两个分区，验证预热只重新拉房间所属的那一个。
    final plugin = _MemoryCachePlugin(areas: const <String>['cate1', 'cate2']);
    final site = _site(plugin);
    final LiveArea area = await _firstArea(site);

    final List<LiveRoom> listed = await site.getCategoryRooms(area);
    expect(listed, hasLength(1));
    final LiveRoom room = listed.single;
    expect(room.nick, '主播cate1');

    // 模拟插件自己的缓存过期：内存里的主播列表被丢掉。
    plugin.resetCache();
    plugin.roomCalls.clear();

    final LiveRoom detail = await site.getRoomDetail(room);
    expect(detail.nick, '主播room-cate1');
    // 只预热房间所属的那一个分区，不是把所有分区都拉一遍。
    expect(plugin.roomCalls, <String>['cate1']);
  });

  test('冷启动直接打开关注里的房间，也能预热后拿到播放地址', () async {
    final plugin = _MemoryCachePlugin();
    final site = _site(plugin);

    // 完全没列过房间：宿主不知道这个房间属于哪个分区，只能按目录顺序预热。
    final LiveRoom stored = LiveRoom(
      roomId: 'room-cate1',
      platform: 'angel_xiaoya',
      title: '主播cate1',
      nick: '主播cate1',
    );

    final List<LivePlayQuality> qualities = await site.getPlayQualites(liveroom: stored);
    expect(qualities, isNotEmpty);
    expect((qualities.first.data as Map)['url'], 'https://cdn.example/room-cate1.m3u8');
  });

  test('插件确实没有这个房间时，NOT_FOUND 照旧抛给上层', () async {
    final plugin = _MemoryCachePlugin();
    final site = _site(plugin);

    final LiveRoom ghost = LiveRoom(roomId: 'room-missing', platform: 'angel_xiaoya', title: '不存在', nick: '不存在');
    await expectLater(site.getRoomDetail(ghost), throwsA(isA<AngelPluginException>()));
  });
}