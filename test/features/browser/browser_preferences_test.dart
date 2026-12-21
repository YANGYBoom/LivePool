import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/features/browser/browser_preferences.dart';

void main() {
  group('运行配置解析', () {
    test('没有站点覆盖时全部跟随全局默认值', () {
      final runtime = resolveBrowserRuntime(null, BrowserGlobalPrefs.defaults);

      expect(runtime.userAgent, BrowserUserAgentMode.mobile);
      expect(runtime.theme, BrowserThemeMode.system);
      expect(runtime.javaScriptEnabled, isTrue);
      expect(runtime.isDesktop, isFalse);
      expect(runtime.userAgentString, browserMobileUserAgent);
    });

    test('站点覆盖优先于全局设置', () {
      const global = BrowserGlobalPrefs(userAgent: BrowserUserAgentMode.mobile, theme: BrowserThemeMode.alwaysOff);
      const site = BrowserSitePrefs(
        userAgent: BrowserUserAgentMode.desktop,
        theme: BrowserThemeMode.alwaysOn,
        javaScriptEnabled: false,
      );

      final runtime = resolveBrowserRuntime(site, global);

      expect(runtime.userAgent, BrowserUserAgentMode.desktop);
      expect(runtime.theme, BrowserThemeMode.alwaysOn);
      expect(runtime.javaScriptEnabled, isFalse);
      expect(runtime.userAgentString, browserDesktopUserAgent);
    });

    test('站点只覆盖部分字段时其余继续跟随全局', () {
      const global = BrowserGlobalPrefs(userAgent: BrowserUserAgentMode.desktop, theme: BrowserThemeMode.alwaysOn);
      const site = BrowserSitePrefs(javaScriptEnabled: false);

      final runtime = resolveBrowserRuntime(site, global);

      expect(runtime.userAgent, BrowserUserAgentMode.desktop);
      expect(runtime.theme, BrowserThemeMode.alwaysOn);
      expect(runtime.javaScriptEnabled, isFalse);
    });
  });

  group('配置持久化', () {
    test('全局配置 JSON 往返', () {
      const prefs = BrowserGlobalPrefs(userAgent: BrowserUserAgentMode.desktop, theme: BrowserThemeMode.alwaysOn);

      final restored = BrowserGlobalPrefs.fromJson(prefs.toJson());

      expect(restored, prefs);
    });

    test('站点配置 JSON 往返保留覆盖项', () {
      const prefs = BrowserSitePrefs(
        userAgent: BrowserUserAgentMode.desktop,
        theme: BrowserThemeMode.alwaysOff,
        javaScriptEnabled: false,
      );

      final restored = BrowserSitePrefs.fromJson(prefs.toJson());

      expect(restored, prefs);
    });

    test('未知或缺失字段回退默认值', () {
      final global = BrowserGlobalPrefs.fromJson(const {});
      final site = BrowserSitePrefs.fromJson(const {});

      expect(global, BrowserGlobalPrefs.defaults);
      expect(site.userAgent, isNull);
      expect(site.theme, isNull);
      expect(site.javaScriptEnabled, isTrue);
    });

    test('搜索引擎配置随全局设置一起持久化', () {
      const prefs = BrowserGlobalPrefs(
        search: BrowserSearchConfig(engine: BrowserSearchEngine.custom, customTemplate: 'https://s.example/?q=%s'),
      );

      final restored = BrowserGlobalPrefs.fromJson(prefs.toJson());

      expect(restored.search.engine, BrowserSearchEngine.custom);
      expect(restored.search.customTemplate, 'https://s.example/?q=%s');
      expect(restored.search.isUsable, isTrue);
      expect(restored, prefs);
    });

    test('老版本配置没有 search 字段时按默认引擎处理', () {
      final restored = BrowserGlobalPrefs.fromJson(const {'userAgent': 'desktop', 'theme': 'on'});

      expect(restored.search, BrowserSearchConfig.defaults);
      expect(restored.search.engine, BrowserSearchEngine.google);
    });

    test('站点级读到 system 时按跟随全局处理', () {
      final site = BrowserSitePrefs.fromJson(const {'theme': 'system'});

      expect(site.theme, isNull);
    });

    test('运行时配置相等判断可用于避免重复下发', () {
      const a = BrowserRuntimeConfig(
        userAgent: BrowserUserAgentMode.mobile,
        theme: BrowserThemeMode.system,
        javaScriptEnabled: true,
      );
      const b = BrowserRuntimeConfig(
        userAgent: BrowserUserAgentMode.mobile,
        theme: BrowserThemeMode.system,
        javaScriptEnabled: true,
      );

      expect(a, b);
      expect(a.copyWith(userAgent: BrowserUserAgentMode.desktop), isNot(a));
    });
  });
}
