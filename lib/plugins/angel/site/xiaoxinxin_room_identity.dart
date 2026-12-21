import 'package:livepool/core/models/live_room.dart';

/// 小心心直播的旧房间身份收敛。
///
/// 插件的 `roomId` 曾经是 `xxx_<场次 id>_<主播 uid>`。场次 id 每开一场新直播
/// 就变，于是持久化的关注/历史记录在主播下一场开播后指向一个已经不存在的场次：
/// 关注页刷新时接口回「直播不存在」，房间被当成未开播；进直播间拿到的又是新场次
/// id，两者身份对不上，关注按钮就显示「未关注」。
///
/// 主播 uid 是账号级的，只有它适合当身份。这个迁移把已存的旧格式房间号收敛成
/// `xxx_<主播 uid>`，让老用户的关注、标签、重点关注一次对齐。
///
/// 只动「明显是旧格式」的记录：`xxx_` 之后拆出两段以上、且最后一段是纯数字。
/// 其它平台的房间号、以及已经是新格式的 `xxx_<uid>` 一律原样返回。
const String kAngelXiaoxinxinPlatformPrefix = 'angel_xiaoxinxin';

/// 旧格式房间号 → 稳定房间号。非旧格式返回 null（表示不需要改写）。
String? canonicalXiaoxinxinRoomId(String? rawRoomId) {
  final String value = (rawRoomId ?? '').trim();
  if (!value.startsWith('xxx_')) return null;
  final String rest = value.substring(4);
  if (rest.isEmpty) return null;
  final List<String> parts = rest.split('_');
  if (parts.length < 2) return null;
  // 主播 uid 是纯数字；旧格式的场次 id 也是纯数字，两段都在才认为是旧格式。
  final String anchorUserId = parts.last;
  if (anchorUserId.isEmpty || int.tryParse(anchorUserId) == null) return null;
  final String liveId = parts.sublist(0, parts.length - 1).join('_');
  if (liveId.isEmpty || int.tryParse(liveId) == null) return null;
  return 'xxx_$anchorUserId';
}

/// 该房间是否属于小心心的旧身份格式。
bool isLegacyXiaoxinxinIdentity(LiveRoom room) {
  return canonicalXiaoxinxinRoomId(room.roomId) != null;
}

/// 收敛一条房间记录。不需要改写时返回原实例，调用方据此判断是否要落盘。
LiveRoom migrateXiaoxinxinRoomIdentity(LiveRoom room) {
  final String? canonical = canonicalXiaoxinxinRoomId(room.roomId);
  if (canonical == null) return room;
  if (canonical == room.roomId) return room;
  return room.copyWith(roomId: canonical);
}

/// 收敛一整个列表，并按稳定身份去重。
///
/// 同一个主播可能同时留有多条旧场次记录（每场播过一次就多一条），收敛后它们会
/// 撞成同一个身份，这里保留第一次出现的那条（列表顺序即用户的操作顺序）。
({List<LiveRoom> rooms, bool changed}) migrateXiaoxinxinRoomIdentities(Iterable<LiveRoom> rooms) {
  final List<LiveRoom> result = <LiveRoom>[];
  final Set<String> seen = <String>{};
  var changed = false;
  for (final LiveRoom room in rooms) {
    final LiveRoom next = migrateXiaoxinxinRoomIdentity(room);
    if (!identical(next, room)) changed = true;
    if (!seen.add(next.identityKey)) {
      changed = true;
      continue;
    }
    result.add(next);
  }
  return (rooms: result, changed: changed);
}