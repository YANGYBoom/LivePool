import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';

void main() {
  test('IPTV 在所有平台均隐藏', () {
    expect(Sites.isSiteAvailableOnPlatform('iptv', isOhos: true), isFalse);
    expect(Sites.isSiteAvailableOnPlatform(' IPTV ', isOhos: true), isFalse);
    expect(Sites.isSiteAvailableOnPlatform('iptv', isOhos: false), isFalse);
    expect(Sites.isSiteAvailableOnPlatform('bilibili', isOhos: false), isTrue);
    expect(Sites.isSiteAvailableOnPlatform('bilibili', isOhos: true), isTrue);
  });

  test('IPTV 不在可选平台中，也不对外视为支持', () {
    expect(Sites.supportsIptv, isFalse);
    expect(Sites.isSupported(Sites.iptvSite), isFalse);
    expect(Sites.supportSites.any((Site site) => site.id == Sites.iptvSite), isFalse);
  });
}
