import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/plugins/angel/runtime/host_http_transport.dart';
import 'package:livepool/plugins/angel/site/plugin_live_site.dart';

AngelPluginLiveSite _site(
  String siteId,
  String displayName,
  Future<String> Function(String function, Map<String, Object?> payload) invoker, {
  bool supportsHomeFeed = false,
}) {
  return AngelPluginLiveSite(
    siteId: siteId,
    displayName: displayName,
    invoker: invoker,
    supportsHomeFeed: supportsHomeFeed,
  );
}

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options, Uint8List? body) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final List<int> bytes = <int>[];
    if (requestStream != null) {
      await for (final Uint8List chunk in requestStream) {
        bytes.addAll(chunk);
      }
    }
    return handler(options, bytes.isEmpty ? null : Uint8List.fromList(bytes));
  }

  @override
  void close({bool force = false}) {}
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

  test('详情/状态/播放请求都带上 userId，播放解析失败不再拖垮详情页', () async {
    final payloads = <String, Map<String, Object?>>{};
    final site = _site('angel_soop', 'SOOP', (String function, Map<String, Object?> payload) async {
      payloads[function] = Map<String, Object?>.from(payload);
      if (function == 'getRoomDetail') {
        return jsonEncode(<String, Object?>{
          'roomId': 'room-1',
          'userId': 'bj-9',
          'userName': '主播甲',
          'roomTitle': '标题甲',
          'roomCover': 'https://img.example/room.jpg',
          'userHeadImg': 'https://img.example/head.jpg',
          'liveState': '1',
        });
      }
      if (function == 'getPlayback') {
        throw StateError('adult room requires login');
      }
      fail('unexpected function $function');
    });

    final stored = LiveRoom(
      roomId: 'room-1',
      userId: 'bj-9',
      platform: 'angel_soop',
      title: '标题甲',
      nick: '主播甲',
      cover: 'https://img.example/room.jpg',
    );

    final detail = await site.getRoomDetail(stored);
    expect(detail.nick, '主播甲');
    expect(payloads['getRoomDetail']?['userId'], 'bj-9');
    expect(payloads['getPlayback']?['userId'], 'bj-9');

    final qualities = site.getPlayQualites(liveroom: stored);
    await expectLater(qualities, throwsA(isA<StateError>()));
  });

  test('getLiveState 支持直接返回状态字符串，并透传 userId', () async {
    final payloads = <Map<String, Object?>>[];
    final site = _site('angel_twitcher', 'Twitcher', (String function, Map<String, Object?> payload) async {
      payloads.add(Map<String, Object?>.from(payload));
      if (function == 'getLiveState') {
        return jsonEncode('1');
      }
      fail('unexpected function $function');
    });

    final refreshed = await site.getRoomDetailForRefresh(
      LiveRoom(
        roomId: 'room-2',
        userId: 'uid-2',
        platform: 'angel_twitcher',
        title: '标题',
        nick: '主播',
        cover: 'https://img.example/cover.jpg',
      ),
    );
    expect(refreshed.liveStatus, LiveStatus.live);
    expect(payloads.single['userId'], 'uid-2');
  });

  test('首页推荐接口失败时回退到分区房间列表', () async {
    final functions = <String>[];
    final site = _site('angel_bilibili', 'B站', (String function, Map<String, Object?> payload) async {
      functions.add(function);
      switch (function) {
        case 'getHomeFeed':
          throw StateError('AUTH_REQUIRED');
        case 'getCategories':
          return jsonEncode(<Object?>[
            <String, Object?>{
              'id': 'cate',
              'title': '网游',
              'subList': <Object?>[
                <String, Object?>{'id': 'cate-1', 'parentId': 'cate', 'title': '全部'},
              ],
            },
          ]);
        case 'getRooms':
          return jsonEncode(<Object?>[
            <String, Object?>{
              'roomId': '100',
              'userId': 'u-100',
              'userName': '主播',
              'roomTitle': '标题',
              'roomCover': 'https://img.example/100.jpg',
              'liveState': '1',
            },
          ]);
      }
      fail('unexpected function $function');
    }, supportsHomeFeed: true);

    final rooms = await site.getRecommendRooms();
    expect(rooms.map((LiveRoom room) => room.roomId), <String>['100']);
    expect(functions, containsAll(<String>['getHomeFeed', 'getCategories', 'getRooms']));
  });

  test('分类去重同时比较标题，避免吞掉不同分组下 id 相同的兜底分区', () async {
    final site = _site('angel_yy', 'YY', (String function, Map<String, Object?> payload) async {
      if (function == 'getCategories') {
        return jsonEncode(<Object?>[
          <String, Object?>{
            'id': 'g1',
            'title': '娱乐',
            'subList': <Object?>[
              <String, Object?>{'id': '0', 'parentId': 'g1', 'title': '娱乐'},
            ],
          },
          <String, Object?>{
            'id': 'g2',
            'title': '户外',
            'subList': <Object?>[
              <String, Object?>{'id': '0', 'parentId': 'g2', 'title': '户外'},
            ],
          },
          <String, Object?>{
            'id': 'g3',
            'title': '音乐',
            'subList': <Object?>[
              <String, Object?>{'id': 'x', 'parentId': 'g3', 'title': '新主播'},
              <String, Object?>{'id': 'x', 'parentId': 'g3', 'title': '新主播'},
              <String, Object?>{'id': 'x', 'parentId': 'g4', 'title': '新主播'},
            ],
          },
        ]);
      }
      fail('unexpected function $function');
    });

    final categories = await site.getCategores(1, 30);
    final areas = categories.single.children;
    expect(areas.map((area) => area.areaName), <String>['娱乐', '户外', '新主播']);
  });

  test('扁平 HTTP 请求识别 authMode 和默认平台 Cookie，并把压缩编码收敛到 gzip', () async {
    RequestOptions? captured;
    final Map<String, String> headers = <String, String>{};
    final Dio dio = Dio();
    dio.httpClientAdapter = _FakeAdapter((RequestOptions options, Uint8List? body) async {
      captured = options;
      headers.addAll(options.headers.map((String key, dynamic value) => MapEntry<String, String>(key, '$value')));
      return ResponseBody.fromString(
        'ok',
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>[Headers.textPlainContentType],
        },
      );
    });
    final AngelHttpTransport transport = AngelHttpTransport(
      dio: dio,
      defaultPlatformId: 'douyu',
      cookieHeaderProvider: (Uri uri, String? platformId) => platformId == 'douyu' ? 'acf_uid=token' : '',
    );

    final result = await transport.request(<String, Object?>{
      'url': 'https://example.com/list',
      'method': 'GET',
      'authMode': 'platform_cookie',
      'headers': <String, Object?>{'accept-encoding': 'gzip, deflate, br, zstd'},
    });

    expect(result.isSuccess, isTrue);
    expect(captured?.headers['Cookie'], 'acf_uid=token');
    expect(headers['Cookie'], 'acf_uid=token');
    expect(headers['accept-encoding'], 'gzip, identity');
  });
}
