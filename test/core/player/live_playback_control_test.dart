import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/player/core/live_playback_control.dart';

void main() {
  test('直播暂停钩子可注册、调用与清除', () async {
    final previous = LivePlaybackControl.pauseIfPlaying;
    addTearDown(() => LivePlaybackControl.pauseIfPlaying = previous);

    var paused = false;
    LivePlaybackControl.pauseIfPlaying = () async {
      paused = true;
    };

    await LivePlaybackControl.pauseIfPlaying!();
    expect(paused, isTrue);

    LivePlaybackControl.pauseIfPlaying = null;
    expect(LivePlaybackControl.pauseIfPlaying, isNull);
  });
}
