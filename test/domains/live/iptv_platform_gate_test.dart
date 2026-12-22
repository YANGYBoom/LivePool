import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';

void main() {
  test('鸿蒙端不提供 IPTV 平台，其他平台不受影响', () {
    expect(Sites.isSiteAvailableOnPlatform('iptv', isOhos: true), isFalse);
    expect(Sites.isSiteAvailableOnPlatform(' IPTV ', isOhos: true), isFalse);
    expect(Sites.isSiteAvailableOnPlatform('iptv', isOhos: false), isTrue);
    expect(Sites.isSiteAvailableOnPlatform('bilibili', isOhos: true), isTrue);
  });

  test('非鸿蒙环境下 IPTV 仍在可选平台中', () {
    expect(Sites.supportsIptv, isTrue);
    expect(Sites.isSupported(Sites.iptvSite), isTrue);
    expect(Sites.supportSites.any((Site site) => site.id == Sites.iptvSite), isTrue);
  });
}