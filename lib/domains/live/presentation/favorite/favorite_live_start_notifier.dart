import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/local_notification_service.dart';

/// 只有上一轮明确确认未开播、这一轮确认开播时才提醒，避免启动刷新
/// 把已经在播的关注房间重复通知一遍。
bool isFavoriteLiveStartTransition(LiveRoom? previous, LiveRoom updated) {
  if (previous == null) return false;
  if (updated.isRecord == true || !updated.isLiveNow) return false;
  return previous.isExplicitlyOfflineNow;
}

String favoriteLiveStartDisplayName(LiveRoom room) {
  final nick = room.nick?.trim() ?? '';
  if (nick.isNotEmpty) return nick;
  final title = room.title?.trim() ?? '';
  if (title.isNotEmpty) return title;
  return room.normalizedRoomId;
}

Map<String, dynamic> favoriteLiveStartPayload(LiveRoom room) {
  return <String, dynamic>{
    'type': 'room',
    'platform': room.normalizedPlatformId,
    'roomId': room.normalizedRoomId,
    'nick': room.nick ?? '',
    'title': room.title ?? '',
    'avatar': room.avatar ?? '',
    'userId': room.userId ?? '',
  };
}

int favoriteLiveStartNotificationId(LiveRoom room) {
  return 2000 + (room.identityKey.hashCode.abs() % 100000);
}

/// 向系统发布一条关注主播开播提醒；失败不抛出，避免影响关注刷新的收口。
Future<void> notifyFavoriteLiveStarts(Iterable<LiveRoom> rooms) async {
  for (final room in rooms) {
    if (room.isRecord == true || !room.isLiveNow) continue;
    final name = favoriteLiveStartDisplayName(room);
    final title = i18n('live_start_notification_started_title', args: {'name': name});
    final roomTitle = room.title?.trim() ?? '';
    final text = roomTitle.isNotEmpty
        ? roomTitle
        : i18n('live_start_notification_started_body', args: {'name': name});
    await LocalNotificationService.show(
      title: title,
      text: text,
      id: favoriteLiveStartNotificationId(room),
      payload: favoriteLiveStartPayload(room),
    );
  }
}
