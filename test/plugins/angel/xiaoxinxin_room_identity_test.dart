import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/plugins/angel/site/plugin_live_site.dart';
import 'package:livepool/plugins/angel/site/xiaoxinxin_room_identity.dart';

AngelPluginLiveSite _site(Future<String> Function(String function, Map<String, Object?> payload) invoker) {
  return AngelPluginLiveSite(siteId: 'angel_xiaoxinxin', displayName: '小心心直播', invoker: invoker);
}

String _roomPayload(String roomId, String liveState) => jsonEncode(<String, Object?>{
  'roomId': roomId,
  'userId': '726798303498629121',
  'userName': '阿楚-XT',
  'roomTitle': '正在直播',
  'roomCover': '',
  'userHeadImg': '',
  'liveState': liveState,
});

void main() {
  group('小心心房间身份收敛', () {
    test('旧格式 roomId 收敛成主播级身份', () {
      expect(canonicalXiaoxinxinRoomId('xxx_734358633021927425_726798303498629121'), 'xxx_726798303498629121');
    });

    test('已经是主播级身份时不再改写', () {
      expect(canonicalXiaoxinxinRoomId('xxx_726798303498629121'), isNull);
    });

    test('其它平台的房间号不受影响', () {
      expect(canonicalXiaoxinxinRoomId('1126960'), isNull);
      expect(canonicalXiaoxinxinRoomId('abc_1_2'), isNull);
      expect(canonicalXiaoxinxinRoomId(''), isNull);
      expect(canonicalXiaoxinxinRoomId(null), isNull);
    });

    test('同一主播的多条旧场次记录收敛后去重，保留第一条', () {
      final rooms = <LiveRoom>[
        LiveRoom(roomId: 'xxx_111_888', platform: 'angel_xiaoxinxin', nick: '主播', title: '第一场'),
        LiveRoom(roomId: 'xxx_222_888', platform: 'angel_xiaoxinxin', nick: '主播', title: '第二场'),
        LiveRoom(roomId: 'xxx_888', platform: 'angel_xiaoxinxin', nick: '主播', title: '已经新格式'),
      ];
      final result = migrateXiaoxinxinRoomIdentities(rooms);
      expect(result.changed, isTrue);
      expect(result.rooms.length, 1);
      expect(result.rooms.single.roomId, 'xxx_888');
      expect(result.rooms.single.identityKey, 'angel_xiaoxinxin:xxx_888');
    });

    test('没有旧格式记录时报告未变更', () {
      final rooms = <LiveRoom>[
        LiveRoom(roomId: '1126960', platform: 'douyu'),
        LiveRoom(roomId: 'xxx_888', platform: 'angel_xiaoxinxin'),
      ];
      final result = migrateXiaoxinxinRoomIdentities(rooms);
      expect(result.changed, isFalse);
      expect(result.rooms.length, 2);
    });
  });

  group('刷新不再被过期场次拖死', () {
    test('刷新请求把主播级 roomId 传给插件，且回填后身份不变', () async {
      final requested = <String>[];
      final site = _site((String function, Map<String, Object?> payload) async {
        requested.add('$function:${payload['roomId']}');
        // 插件收到主播级 roomId，内部反查当前场次后返回在播详情。
        return _roomPayload('xxx_726798303498629121', '1');
      });

      final room = LiveRoom(roomId: 'xxx_726798303498629121', platform: 'angel_xiaoxinxin');
      final refreshed = await site.getRoomDetailForRefresh(room);

      expect(requested, <String>[
        'getLiveState:xxx_726798303498629121',
        'getRoomDetail:xxx_726798303498629121',
      ], reason: '状态刷新和资料补全都必须用主播级 roomId');
      expect(refreshed.identityKey, room.identityKey, reason: '刷新后身份必须能匹配回原关注记录');
      expect(refreshed.liveStatus, LiveStatus.live);
    });

    test('插件报告未开播时状态为 offline，而不是抛错或保持 unknown', () async {
      final site = _site((String function, Map<String, Object?> payload) async {
        return _roomPayload('xxx_726798303498629121', '3');
      });
      final refreshed = await site.getRoomDetailForRefresh(
        LiveRoom(roomId: 'xxx_726798303498629121', platform: 'angel_xiaoxinxin'),
      );
      expect(refreshed.liveStatus, LiveStatus.offline);
    });
  });

  group('关注按钮的身份判定', () {
    test('进房拿到的详情与已关注记录的 id 一致', () async {
      // 已关注记录（旧插件时期存的旧格式）。
      final favorite = migrateXiaoxinxinRoomIdentity(
        LiveRoom(roomId: 'xxx_734358633021927425_726798303498629121', platform: 'angel_xiaoxinxin'),
      );
      // 进直播间时插件返回的详情（新格式）。
      final site = _site((String function, Map<String, Object?> payload) async {
        return _roomPayload('xxx_726798303498629121', '1');
      });
      final detail = await site.getRoomDetail(LiveRoom(roomId: 'xxx_726798303498629121', platform: 'angel_xiaoxinxin'));

      expect(
        favorite.hasSameIdentity(detail),
        isTrue,
        reason: '身份不一致正是「已关注却显示未关注」的根因',
      );
    });
  });

  group('内置插件包必须与源码同步', () {
    test('zip 里的 index.js 已包含稳定身份版本', () {
      // 守的是「改了 vendored 的 index.js 却忘了重新打包 / 提升版本号」这类发布
      // 事故：App 启动装的是 zip 里的代码，源码改了不代表用户拿到的是新逻辑。
      final Uint8List bytes = Uint8List.fromList(
        File('assets/angellive_plugins/xiaoxinxin-1.0.9.zip').readAsBytesSync(),
      );
      final Archive archive = ZipDecoder().decodeBytes(bytes);
      final ArchiveFile entry = archive.files.firstWhere((ArchiveFile f) => f.name == 'index.js');
      final String source = utf8.decode(entry.readBytes()!);
      expect(source, contains('v1.0.9'), reason: '内置包里的 index.js 不是新的身份实现');
      expect(source, contains('_xxx_liveIndexMap'), reason: '缺少按主播反查当前场次的索引');
      expect(source, isNot(contains('"xxx_" + String(liveId || "") + "_"')), reason: '仍在使用旧身份拼装');

      final ArchiveFile manifest = archive.files.firstWhere((ArchiveFile f) => f.name == 'manifest.json');
      final Map<String, dynamic> decoded = jsonDecode(utf8.decode(manifest.readBytes()!)) as Map<String, dynamic>;
      expect(decoded['version'], '1.0.9');
    });
  });
}