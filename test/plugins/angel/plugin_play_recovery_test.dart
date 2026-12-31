import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/models/live_play_quality.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/plugins/angel/site/plugin_live_site.dart';
import 'package:livepool/shared/platforms/live_site.dart';

String _playbackJson(List<(String cdn, int qn, String url, String title)> lines) {
  final Map<String, List<(int qn, String url, String title)>> groups =
      <String, List<(int qn, String url, String title)>>{};
  for (final (String cdn, int qn, String url, String title) in lines) {
    groups.putIfAbsent(cdn, () => <(int qn, String url, String title)>[]).add((qn, url, title));
  }
  return jsonEncode(<Object?>[
    for (final MapEntry<String, List<(int qn, String url, String title)>> group in groups.entries)
      <String, Object?>{
        'cdn': group.key,
        'qualitys': <Object?>[
          for (final (int qn, String url, String title) in group.value)
            <String, Object?>{
              'roomId': '350909138',
              'title': title,
              'qn': qn,
              'url': url,
              'liveCodeType': 'flv',
              'liveType': 'huajiao',
            },
        ],
      },
  ]);
}

LiveRoom _room() => LiveRoom(roomId: '350909138', userId: 'u1', platform: 'angel_huajiao');

void main() {
  test('恢复重开绕过 20 秒播放缓存，重新取流并返回同 cdn+qn 的新签名地址', () async {
    int calls = 0;
    final site = AngelPluginLiveSite(
      siteId: 'angel_huajiao',
      displayName: '花椒直播',
      invoker: (String function, Map<String, Object?> payload) async {
        expect(function, 'getPlayback');
        expect(payload['roomId'], '350909138');
        expect(payload['userId'], 'u1');
        calls++;
        return calls == 1
            ? _playbackJson(<(String, int, String, String)>[
                ('ali_2', 0, 'https://pull.example.com/live/a.flv?auth_key=old', '原画'),
                ('ali_2', 1, 'https://pull.example.com/live/b.flv?auth_key=old', '高清'),
              ])
            : _playbackJson(<(String, int, String, String)>[
                ('ali_2', 0, 'https://pull.example.com/live/a.flv?auth_key=new', '原画'),
                ('ali_2', 1, 'https://pull.example.com/live/b.flv?auth_key=new', '高清'),
              ]);
      },
    );

    final List<LivePlayQuality> qualities = await site.getPlayQualites(liveroom: _room());
    final LivePlayQuality current = qualities.firstWhere((LivePlayQuality q) => q.quality == '原画');
    expect(calls, 1);

    final LivePlayUrlResolution resolution = await site.resolvePlayUrlsForRecovery(liveroom: _room(), quality: current);

    expect(calls, 2, reason: '恢复解析必须重新调用 getPlayback，不能命中缓存');
    expect(resolution.urls, <String>['https://pull.example.com/live/a.flv?auth_key=new']);
    expect(resolution.appliedQualityData, current.selectionId);

    // 刷新结果写回缓存，后续清晰度列表直接用新地址，不再多调一次。
    final List<LivePlayQuality> refreshed = await site.getPlayQualites(liveroom: _room());
    expect(calls, 2);
    expect(
      refreshed.firstWhere((LivePlayQuality q) => q.quality == '原画').data,
      containsPair('url', resolution.urls.single),
    );
  });

  test('同 cdn+qn 有多条线路时优先匹配路径相同的那条', () async {
    final site = AngelPluginLiveSite(
      siteId: 'angel_huajiao',
      displayName: '花椒直播',
      invoker: (String function, Map<String, Object?> payload) async {
        return _playbackJson(<(String, int, String, String)>[
          ('ali_2', 0, 'https://pull.example.com/live/other.flv?auth_key=new', '原画'),
          ('ali_2', 0, 'https://pull.example.com/live/a.flv?auth_key=new', '原画'),
        ]);
      },
    );
    final LivePlayQuality current = LivePlayQuality(
      quality: '原画',
      id: 'ali_2|0|12345',
      sort: 0,
      data: <String, Object?>{'cdn': 'ali_2', 'qn': 0, 'url': 'https://pull.example.com/live/a.flv?auth_key=old'},
    );

    final LivePlayUrlResolution resolution = await site.resolvePlayUrlsForRecovery(liveroom: _room(), quality: current);
    expect(resolution.urls, <String>['https://pull.example.com/live/a.flv?auth_key=new']);
  });

  test('当前 cdn 不再下发时退回同 qn 的其它 cdn，插件无可用线路时返回空列表', () async {
    final fallbackSite = AngelPluginLiveSite(
      siteId: 'angel_huajiao',
      displayName: '花椒直播',
      invoker: (String function, Map<String, Object?> payload) async {
        return _playbackJson(<(String, int, String, String)>[
          ('ali_3', 0, 'https://pull3.example.com/live/a.flv?auth_key=new', '原画'),
          ('ali_3', 1, 'https://pull3.example.com/live/b.flv?auth_key=new', '高清'),
        ]);
      },
    );
    final LivePlayQuality current = LivePlayQuality(
      quality: '原画',
      id: 'ali_2|0|12345',
      sort: 0,
      data: <String, Object?>{'cdn': 'ali_2', 'qn': 0, 'url': 'https://pull.example.com/live/a.flv?auth_key=old'},
    );
    final LivePlayUrlResolution fallback = await fallbackSite.resolvePlayUrlsForRecovery(
      liveroom: _room(),
      quality: current,
    );
    expect(fallback.urls, <String>['https://pull3.example.com/live/a.flv?auth_key=new']);

    final emptySite = AngelPluginLiveSite(
      siteId: 'angel_huajiao',
      displayName: '花椒直播',
      invoker: (String function, Map<String, Object?> payload) async => jsonEncode(<Object?>[]),
    );
    final LivePlayUrlResolution empty = await emptySite.resolvePlayUrlsForRecovery(liveroom: _room(), quality: current);
    expect(empty.urls, isEmpty);
    expect(empty.appliedQualityData, current.selectionId);
  });
}
