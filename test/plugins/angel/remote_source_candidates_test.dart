import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/plugins/angel/install/recommended_sources.dart';
import 'package:livepool/plugins/angel/model/remote_source.dart';

void main() {
  const String raw = 'https://raw.githubusercontent.com/fengxue12579/angellive-plugins/main/laixiu-1.2.0.zip';

  group('AngelRemoteSource.unwrapDeadProxy', () {
    test('strips dead ghfast proxy prefixes, including nested ones', () {
      expect(AngelRemoteSource.unwrapDeadProxy('https://ghfast.top/$raw'), raw);
      expect(AngelRemoteSource.unwrapDeadProxy('https://ghfast.top/https://ghfast.top/$raw'), raw);
      expect(AngelRemoteSource.unwrapDeadProxy(raw), raw);
    });
  });

  group('AngelRemoteSource.downloadCandidates', () {
    test('prefers jsDelivr then gh-proxy for raw GitHub URLs', () {
      final List<String> candidates = AngelRemoteSource.downloadCandidates(raw);
      expect(candidates.first, 'https://cdn.jsdelivr.net/gh/fengxue12579/angellive-plugins@main/laixiu-1.2.0.zip');
      expect(candidates, contains('https://gh-proxy.com/$raw'));
      expect(candidates, contains(raw));
      expect(candidates.any((String url) => url.contains('ghfast.top')), isFalse);
      expect(candidates.toSet().length, candidates.length);
    });

    test('rewrites a dead prefix before expanding mirrors', () {
      final List<String> candidates = AngelRemoteSource.downloadCandidates('https://ghfast.top/$raw');
      expect(candidates, AngelRemoteSource.downloadCandidates(raw));
    });

    test('prefers gh-proxy for GitHub release download links', () {
      const String release =
          'https://github.com/fengxue12579/angellive-plugins/releases/download/V2.1.9/xiaoya-2.1.9.zip';
      final List<String> candidates = AngelRemoteSource.downloadCandidates(release);
      expect(candidates.first, 'https://gh-proxy.com/$release');
      expect(candidates, contains(release));
    });

    test('keeps non-GitHub URLs as the only candidate', () {
      const String direct = 'https://willrao.github.io/AngelLive-huajiao-plugin/huajiao-1.1.0.zip';
      expect(AngelRemoteSource.downloadCandidates(direct), <String>[direct]);
    });
  });

  group('AngelRemotePlugin.tryParse', () {
    test('normalizes zipURLs with a dead ghfast entry and keeps fallbacks', () {
      final AngelRemotePlugin? plugin = AngelRemotePlugin.tryParse(<String, Object?>{
        'pluginId': 'douyu',
        'version': '1.0.2',
        'zipURLs': <String>['https://ghfast.top/$raw', raw],
      });
      expect(plugin, isNotNull);
      expect(plugin!.zipURL, raw);
      expect(plugin.zipURLs, <String>[raw]);
      expect(plugin.canInstall, isTrue);
    });

    test('keeps distinct zip URLs in declared order', () {
      const String second = 'https://example.com/douyu-1.0.2.zip';
      final AngelRemotePlugin? plugin = AngelRemotePlugin.tryParse(<String, Object?>{
        'pluginId': 'douyu',
        'version': '1.0.2',
        'zipURL': raw,
        'zipURLs': <String>[second, 'https://ghfast.top/$raw'],
      });
      expect(plugin!.zipURL, raw);
      expect(plugin.zipURLs, <String>[raw, second]);
    });
  });

  test('recommended sources have no dead ghfast addresses', () {
    expect(AngelRecommendedSources.all, isNotEmpty);
    for (final AngelRecommendedSource source in AngelRecommendedSources.all) {
      expect(source.url.contains('ghfast.top'), isFalse, reason: source.label);
      for (final String mirror in source.mirrors) {
        expect(mirror.contains('ghfast.top'), isFalse, reason: source.label);
      }
    }
  });
}
