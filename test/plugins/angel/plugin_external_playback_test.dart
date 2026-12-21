import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/plugins/angel/site/plugin_live_site.dart';

AngelPluginLiveSite _siteWith(Future<String> Function(String function, Map<String, Object?> payload) invoker) {
  return AngelPluginLiveSite(siteId: 'angel_xiaoxinxin', displayName: '小心心直播', invoker: invoker);
}

LiveRoom _room(String roomId) => LiveRoom(roomId: roomId, platform: 'angel_xiaoxinxin');

void main() {
  test('插件导出网页地址时原样返回，供播放页退回浏览器', () async {
    final site = _siteWith((String function, Map<String, Object?> payload) async {
      expect(function, 'getExternalPlayUrl');
      expect(payload['roomId'], 'xxx_1_2');
      return jsonEncode(<String, Object?>{'url': 'https://h5.example.com/#/live?id=1'});
    });

    expect(await site.externalPlaybackUrl(_room('xxx_1_2')), 'https://h5.example.com/#/live?id=1');
  });

  test('老插件没有这个导出、或返回空值/非 http 地址时返回 null', () async {
    final unsupported = _siteWith((String function, Map<String, Object?> payload) async {
      throw StateError('plugin does not implement $function');
    });
    expect(await unsupported.externalPlaybackUrl(_room('xxx_1_2')), isNull);

    final empty = _siteWith((String function, Map<String, Object?> payload) async => jsonEncode(<String, Object?>{}));
    expect(await empty.externalPlaybackUrl(_room('xxx_1_2')), isNull);

    final relative = _siteWith(
      (String function, Map<String, Object?> payload) async => jsonEncode(<String, Object?>{'url': 'live/1'}),
    );
    expect(await relative.externalPlaybackUrl(_room('xxx_1_2')), isNull);

    expect(await empty.externalPlaybackUrl(_room('')), isNull);
  });
}
