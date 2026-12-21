import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/get/get.dart';

/// 直播源检测后的房间分类。跨首页、分区、关注共用。
enum SourceCheckCategory { playable, unplayable, offline, error, unknown }

/// 全局的直播源检测结果表（按 `平台:房间号` 记录）。
///
/// 检测页把结果写进来，房间卡片和列表据此显示角标、排序。结果只存在内存里，
/// 应用重启后清空；[revision] 是响应式版本号，界面读取它即可在结果更新时刷新。
class SourceCheckResultStore {
  SourceCheckResultStore._();

  static final SourceCheckResultStore instance = SourceCheckResultStore._();

  final Map<String, SourceCheckCategory> _byRoom = <String, SourceCheckCategory>{};
  final RxInt revision = 0.obs;

  static String keyForRoom(LiveRoom room) => keyFor(platform: room.platform, roomId: room.roomId);

  static String keyFor({String? platform, String? roomId}) =>
      '${platform?.trim().toLowerCase() ?? ''}:${roomId?.trim() ?? ''}';

  bool get hasAnyResult => _byRoom.isNotEmpty;

  bool hasResult(LiveRoom room) => _byRoom.containsKey(keyForRoom(room));

  SourceCheckCategory categoryFor(LiveRoom room) => _byRoom[keyForRoom(room)] ?? SourceCheckCategory.unknown;

  void recordRoom({String? platform, String? roomId, required SourceCheckCategory category}) {
    final String key = keyFor(platform: platform, roomId: roomId);
    if (key == ':') return;
    _byRoom[key] = category;
    revision.value = revision.value + 1;
  }

  /// 一次性写入一批结果，只在最后触发一次 [revision]，避免检测过程中卡片反复重建。
  void recordAll(Map<String, SourceCheckCategory> categories) {
    bool changed = false;
    categories.forEach((String key, SourceCheckCategory category) {
      if (key == ':') return;
      _byRoom[key] = category;
      changed = true;
    });
    if (changed) revision.value = revision.value + 1;
  }

  void clear() {
    if (_byRoom.isEmpty) return;
    _byRoom.clear();
    revision.value = revision.value + 1;
  }

  int countOf(SourceCheckCategory category) =>
      _byRoom.values.where((SourceCheckCategory value) => value == category).length;

  /// [rooms] 中是否有任意一个房间已有检测结果。
  bool hasAnyResultIn(Iterable<LiveRoom> rooms) => rooms.any(hasResult);

  /// 统计 [rooms] 里属于 [category] 的房间数。
  ///
  /// 列表页用它在当前平台（或当前关注分组）范围内显示筛选计数，
  /// 避免切换平台后仍显示全局数字。
  int countIn(Iterable<LiveRoom> rooms, SourceCheckCategory category) =>
      rooms.where((LiveRoom room) => hasResult(room) && categoryFor(room) == category).length;

  /// 按 [category] 筛选（为空表示不筛选）后按类别优先级排序。
  ///
  /// 只有检测过的房间才会命中某个分类；未检测的房间在筛选时一律排除。
  List<LiveRoom> arrange(List<LiveRoom> rooms, {SourceCheckCategory? category}) {
    if (rooms.isEmpty) return rooms;
    if (category == null) return sortRooms(rooms);
    final List<LiveRoom> scoped = rooms
        .where((LiveRoom room) => hasResult(room) && categoryFor(room) == category)
        .toList(growable: false);
    return sortRooms(scoped);
  }

  static int priorityOf(SourceCheckCategory category) {
    return switch (category) {
      SourceCheckCategory.playable => 0,
      SourceCheckCategory.unplayable => 1,
      SourceCheckCategory.offline => 2,
      SourceCheckCategory.error => 3,
      SourceCheckCategory.unknown => 4,
    };
  }

  /// 按「可播放 → 不可播放 → 未开播 → 错误 → 未知」稳定排序。
  ///
  /// 同一类别内保持原有顺序；没有检测结果的房间按「未知」排在最后。
  List<LiveRoom> sortRooms(List<LiveRoom> rooms) {
    if (rooms.length < 2) return rooms;
    final List<({int index, LiveRoom room})> entries = <({int index, LiveRoom room})>[
      for (int i = 0; i < rooms.length; i++) (index: i, room: rooms[i]),
    ];
    entries.sort((({int index, LiveRoom room}) a, ({int index, LiveRoom room}) b) {
      final int byPriority = priorityOf(categoryFor(a.room)) - priorityOf(categoryFor(b.room));
      return byPriority != 0 ? byPriority : a.index - b.index;
    });
    return <LiveRoom>[for (final ({int index, LiveRoom room}) entry in entries) entry.room];
  }
}
