import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/history/history_page.dart';

void main() {
  test('历史页过滤掉已隐藏平台（IPTV）的旧条目', () {
    final LiveRoom bili = LiveRoom(platform: Sites.bilibiliSite, roomId: '1', title: 'bili');
    final LiveRoom iptv = LiveRoom(platform: Sites.iptvSite, roomId: 'cctv1', title: 'cctv1');
    final LiveRoom legacy = LiveRoom(roomId: 'legacy', title: 'legacy');

    final List<String?> visibleIds = visibleHistoryRooms(<LiveRoom>[bili, iptv, legacy])
        .map((room) => room.roomId)
        .toList();

    expect(visibleIds, <String?>['1', 'legacy']);
  });
}
