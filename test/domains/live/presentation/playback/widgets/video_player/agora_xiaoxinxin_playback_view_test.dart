import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/agora_xiaoxinxin_playback_view.dart';

void main() {
  test('recognizes local Agora playback url', () {
    const String url =
        'https://livepool.local/xiaoxinxin-agora?appId=app&channel=10086&uid=123456789&token=abc&hostUid=1794430';
    expect(isLocalAgoraXiaoxinxinUrl(url), isTrue);
    expect(isLocalAgoraXiaoxinxinUrl('https://h5.xiaoxinxin.com/pages/home/liveDetail'), isFalse);
    final Map<String, String> config = agoraXiaoxinxinConfigFromUrl(url);
    expect(config['appId'], 'app');
    expect(config['channel'], '10086');
    expect(config['uid'], '123456789');
    expect(config['token'], 'abc');
    expect(config['hostUid'], '1794430');
  });

  test('ignores unrelated urls', () {
    expect(isLocalAgoraXiaoxinxinUrl('https://livepool.local/other'), isFalse);
    expect(agoraXiaoxinxinConfigFromUrl('not a url'), isEmpty);
  });
}
