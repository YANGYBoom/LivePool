import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/plugins/angel/site/plugin_live_site.dart';

/// 没有 `getHomeFeed` 的插件，热门页只能回退到它的分区。
///
/// 小雅直播（xiaoya 2.1.9）把「TW直播」排在最前面：六个电视频道，插件没给台标
/// （`logo` 为空 -> 统一套一张默认封面，而那张图现在已经 404），于是整页热门
/// 只剩占位图。宿主变不出台标，但可以跳过「整页同一张脸」的分区，把热门落在
/// 真正有主播画面的列表上。
///
/// 这里锁住三件事：
/// 1. 整页共用同一张默认封面的分区不作为热门；
/// 2. 选中哪个分区会记住，翻页不再重挑；
/// 3. 所有候选都没画面时仍然退回插件的第一个分区，行为与改造前一致。
class _FakePlugin {
  _FakePlugin();

  /// 每个分区 -> 房间封面列表。空字符串表示插件没给封面。
  final Map<String, List<String>> covers = <String, List<String>>{
    'tw': <String>[
      'https://dead.proxy.example/?url=${Uri.encodeComponent('https://example.com/live.png')}',
      'https://dead.proxy.example/?url=${Uri.encodeComponent('https://example.com/live.png')}',
    ],
    'kawaii': <String>['https://cdn.example/a.jpg', 'https://cdn.example/b.jpg'],
  };

  final Map<String, List<String>> titles = <String, List<String>>{
    'tw': <String>['香蕉', '松視1台'],
    'kawaii': <String>['小耳朵吖', '苏17'],
  };

  /// 每次 getRooms 的记录，形如 `id@page`。
  final List<String> roomCalls = <String>[];

  Future<String> invoke(String function, Map<String, Object?> payload) async {
    switch (function) {
      case 'getCategories':
        return jsonEncode(<Map<String, Object?>>[
          _group('tw', 'TW直播'),
          _group('kawaii', '卡哇伊'),
        ]);
      case 'getRooms':
        final String id = '${payload['id'] ?? ''}';
        final Object? rawPage = payload['page'];
        final int page = rawPage is int ? rawPage : int.tryParse('$rawPage') ?? 1;
        roomCalls.add('$id@$page');
        if (page > 1) return jsonEncode(const <Object?>[]);
        final List<String> areaCovers = covers[id] ?? const <String>[];
        final List<String> areaTitles = titles[id] ?? const <String>[];
        return jsonEncode(<Map<String, Object?>>[
          for (int i = 0; i < areaCovers.length; i++)
            <String, Object?>{
              'roomId': '${id}_$i',
              'userId': '${id}_$i',
              'userName': i < areaTitles.length ? areaTitles[i] : '主播$i',
              'roomTitle': i < areaTitles.length ? areaTitles[i] : '主播$i',
              'roomCover': areaCovers[i],
              'userHeadImg': areaCovers[i],
              'liveType': 'xiaoya',
              'liveState': '1',
              'liveWatchedCount': '0',
            },
        ]);
      default:
        return jsonEncode(const <Object?>{});
    }
  }

  Map<String, Object?> _group(String id, String title) => <String, Object?>{
    'id': id,
    'title': title,
    'biz': id,
    'subList': <Map<String, Object?>>[
      <String, Object?>{'id': id, 'parentId': id, 'title': '全部$title', 'biz': id},
    ],
  };
}

AngelPluginLiveSite _site(_FakePlugin plugin) =>
    AngelPluginLiveSite(siteId: 'angel_xiaoya', displayName: '小雅直播', invoker: plugin.invoke);

void main() {
  setUpAll(() async {
    await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
  });

  tearDownAll(() async {
    await Hive.close();
  });

  group('recommendRoomsWorthShowing', () {
    test('整页共用同一张封面：看着像预览图全挂了，换分区', () {
      expect(recommendRoomsWorthShowing(<String>['https://cdn.example/a.png', 'https://cdn.example/a.png']), isFalse);
    });

    test('没有房间：不值得当热门', () {
      expect(recommendRoomsWorthShowing(const <String>[]), isFalse);
    });

    test('平台压根没给封面：换分区也是白探，直接用', () {
      expect(recommendRoomsWorthShowing(<String>['', '']), isTrue);
    });

    test('每个房间一张不同的封面：可用', () {
      expect(recommendRoomsWorthShowing(<String>['https://cdn.example/a.png', 'https://cdn.example/b.png']), isTrue);
    });

    test('只有一个房间时，一张封面就算可用', () {
      expect(recommendRoomsWorthShowing(<String>['https://cdn.example/a.png']), isTrue);
    });

    test('协议相对地址也会被认成同一张图', () {
      expect(recommendRoomsWorthShowing(<String>['//cdn.example/a.png', 'https://cdn.example/a.png']), isFalse);
    });
  });

  group('热门回退 · 跳过没有画面的分区', () {
    test('第一个分区整页同一张默认封面时，换到有封面的分区', () async {
      final _FakePlugin plugin = _FakePlugin();
      final AngelPluginLiveSite site = _site(plugin);

      final List<LiveRoom> rooms = await site.getRecommendRooms(page: 1, pageSize: 30);

      expect(rooms.map((LiveRoom room) => room.title), <String>['小耳朵吖', '苏17']);
      expect(plugin.roomCalls, <String>['tw@1', 'kawaii@1']);
    });

    test('选中后翻页直接走同一个分区，不再重新试探', () async {
      final _FakePlugin plugin = _FakePlugin();
      final AngelPluginLiveSite site = _site(plugin);

      await site.getRecommendRooms(page: 1, pageSize: 30);
      plugin.roomCalls.clear();
      await site.getRecommendRooms(page: 2, pageSize: 30);

      expect(plugin.roomCalls, <String>['kawaii@2']);
    });

    test('所有候选都共用同一张封面时，退回插件第一个分区', () async {
      final _FakePlugin plugin = _FakePlugin();
      plugin.covers['kawaii'] = <String>['https://cdn.example/same.png', 'https://cdn.example/same.png'];
      final AngelPluginLiveSite site = _site(plugin);

      final List<LiveRoom> rooms = await site.getRecommendRooms(page: 1, pageSize: 30);

      expect(rooms.map((LiveRoom room) => room.title), <String>['香蕉', '松視1台']);
      expect(plugin.roomCalls.first, 'tw@1');
    });

    test('第一个分区就有画面时不多发请求', () async {
      final _FakePlugin plugin = _FakePlugin();
      plugin.covers['tw'] = <String>['https://cdn.example/x.jpg', 'https://cdn.example/y.jpg'];
      final AngelPluginLiveSite site = _site(plugin);

      final List<LiveRoom> rooms = await site.getRecommendRooms(page: 1, pageSize: 30);

      expect(rooms.map((LiveRoom room) => room.title), <String>['香蕉', '松視1台']);
      expect(plugin.roomCalls, <String>['tw@1']);
    });
  });
}