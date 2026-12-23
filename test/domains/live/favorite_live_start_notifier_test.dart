import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/domains/live/presentation/favorite/favorite_live_start_notifier.dart';

LiveRoom _room({
  required LiveStatus status,
  bool isRecord = false,
  String roomId = '100',
  String platform = 'douyu',
}) {
  return LiveRoom(
    platform: platform,
    roomId: roomId,
    nick: '若若',
    title: '晚间直播',
    userId: '42',
    isRecord: isRecord,
    liveStatus: status,
  );
}

void main() {
  test('notifies only when a followed room transitions from offline to live', () {
    expect(
      isFavoriteLiveStartTransition(
        _room(status: LiveStatus.offline),
        _room(status: LiveStatus.live),
      ),
      isTrue,
    );
    expect(
      isFavoriteLiveStartTransition(
        _room(status: LiveStatus.banned),
        _room(status: LiveStatus.live),
      ),
      isTrue,
    );
    expect(
      isFavoriteLiveStartTransition(
        _room(status: LiveStatus.live),
        _room(status: LiveStatus.live),
      ),
      isFalse,
    );
    expect(
      isFavoriteLiveStartTransition(
        _room(status: LiveStatus.unknown),
        _room(status: LiveStatus.live),
      ),
      isFalse,
    );
    expect(
      isFavoriteLiveStartTransition(
        _room(status: LiveStatus.offline),
        _room(status: LiveStatus.offline),
      ),
      isFalse,
    );
    expect(
      isFavoriteLiveStartTransition(
        _room(status: LiveStatus.offline),
        _room(status: LiveStatus.live, isRecord: true),
      ),
      isFalse,
    );
    expect(
      isFavoriteLiveStartTransition(null, _room(status: LiveStatus.live)),
      isFalse,
    );
  });

  test('builds room deep-link payload and display name', () {
    final room = _room(status: LiveStatus.live, platform: 'DouYu', roomId: ' 100 ');
    final payload = favoriteLiveStartPayload(room);

    expect(payload['type'], 'room');
    expect(payload['platform'], 'douyu');
    expect(payload['roomId'], '100');
    expect(payload['nick'], '若若');
    expect(payload['title'], '晚间直播');
    expect(payload['userId'], '42');
    expect(favoriteLiveStartDisplayName(room), '若若');
    expect(favoriteLiveStartNotificationId(room), greaterThanOrEqualTo(2000));
  });
}
