import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/core/storage/hive_rx.dart';
import 'package:livepool/features/browser/browser_preferences.dart';
import 'package:livepool/features/browser/browser_site_controller.dart';

const _a = BrowserSite(name: 'A', url: 'https://a.com');
const _b = BrowserSite(name: 'B', url: 'https://b.com');
const _c = BrowserSite(name: 'C', url: 'https://c.com');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
  });

  tearDownAll(() async {
    await Hive.close();
  });

  group('常用网站', () {
    test('默认站点指向手机版页面', () {
      expect(BrowserSiteController.defaults.map((site) => site.url).toList(), [
        'https://www.google.com',
        'https://m.bing.com',
        'https://m.youtube.com',
        'https://m.twitter.com',
      ]);
    });

    test('启动时把老地址换成手机版，自定义站点不动', () {
      final sites = BrowserSiteController();
      sites.sites.v = const [
        BrowserSite(name: '谷歌搜索', url: 'https://www.google.com/m'),
        BrowserSite(name: 'YouTube', url: 'https://www.youtube.com'),
        BrowserSite(name: '自定义', url: 'https://example.com'),
      ];

      sites.onInit();

      expect(sites.sites.v.map((site) => site.url).toList(), [
        'https://www.google.com',
        'https://m.youtube.com',
        'https://example.com',
      ]);
    });
  });

  group('站点排序', () {
    test('拖动到新位置后按 onReorderItem 的索引落库', () {
      final sites = BrowserSiteController()..sites.v = const [_a, _b, _c];

      sites.moveSite(0, 2);
      expect(sites.ordered.map((site) => site.name).toList(), ['B', 'C', 'A']);

      sites.moveSite(2, 0);
      expect(sites.ordered.map((site) => site.name).toList(), ['A', 'B', 'C']);
    });

    test('编辑已有站点保持原位置', () {
      final sites = BrowserSiteController()..sites.v = const [_a, _b, _c];

      sites.saveSite(name: 'A2', url: 'https://a.com', oldUrl: 'https://a.com');

      expect(sites.ordered.map((site) => site.name).toList(), ['A2', 'B', 'C']);
    });

    test('置顶移到第一位，取消置顶留在原位', () {
      final sites = BrowserSiteController()..sites.v = const [_a, _b, _c];

      sites.togglePinned(_b);
      expect(sites.ordered.map((site) => site.name).toList(), ['B', 'A', 'C']);
      expect(sites.ordered.first.pinned, isTrue);

      sites.togglePinned(sites.ordered.first);
      expect(sites.ordered.map((site) => site.name).toList(), ['B', 'A', 'C']);
      expect(sites.ordered.first.pinned, isFalse);
    });

    test('新站点追加在末尾，删除后其余顺序不变', () {
      final sites = BrowserSiteController()..sites.v = const [_a, _b];

      sites.saveSite(name: 'D', url: 'https://d.com');
      expect(sites.ordered.map((site) => site.name).toList(), ['A', 'B', 'D']);

      sites.remove(_b);
      expect(sites.ordered.map((site) => site.name).toList(), ['A', 'D']);
    });
  });

  group('站点浏览配置', () {
    test('保存站点时写入站点级配置', () {
      final sites = BrowserSiteController()..sites.v = const [_a];

      sites.saveSite(
        name: 'A',
        url: 'https://a.com',
        oldUrl: 'https://a.com',
        prefs: const BrowserSitePrefs(
          userAgent: BrowserUserAgentMode.desktop,
          theme: BrowserThemeMode.alwaysOn,
          javaScriptEnabled: false,
        ),
      );

      final prefs = sites.ordered.single.prefs;
      expect(prefs.userAgent, BrowserUserAgentMode.desktop);
      expect(prefs.theme, BrowserThemeMode.alwaysOn);
      expect(prefs.javaScriptEnabled, isFalse);
    });

    test('编辑站点未传配置时保留原有配置', () {
      const custom = BrowserSitePrefs(userAgent: BrowserUserAgentMode.desktop);
      final sites = BrowserSiteController()
        ..sites.v = const [BrowserSite(name: 'A', url: 'https://a.com', prefs: custom)];

      sites.saveSite(name: 'A2', url: 'https://a.com', oldUrl: 'https://a.com');

      expect(sites.ordered.single.prefs, custom);
    });

    test('按主机名匹配已保存站点，用于应用站点配置', () {
      final sites = BrowserSiteController()..sites.v = const [_a, _b];

      expect(sites.siteForHost('a.com')?.name, 'A');
      expect(sites.siteForHost('A.COM')?.name, 'A');
      expect(sites.siteForHost('a.com.cn'), isNull);
      expect(sites.siteForHost(''), isNull);
      expect(sites.siteForHost(null), isNull);
    });

    test('配置变更只影响目标站点', () {
      final sites = BrowserSiteController()..sites.v = const [_a, _b];

      sites.updateSitePrefs(_b, const BrowserSitePrefs(theme: BrowserThemeMode.alwaysOff));

      expect(sites.siteForHost('a.com')!.prefs.theme, isNull);
      expect(sites.siteForHost('b.com')!.prefs.theme, BrowserThemeMode.alwaysOff);
    });

    test('站点 JSON 往返保留浏览配置', () {
      const site = BrowserSite(
        name: 'A',
        url: 'https://a.com',
        prefs: BrowserSitePrefs(userAgent: BrowserUserAgentMode.desktop),
      );

      final restored = BrowserSite.fromJson(site.toJson());

      expect(restored.prefs, site.prefs);
    });
  });
}
