/// 站点浏览器的全局设置与站点级覆盖配置。
///
/// 这里只放纯数据与解析逻辑，方便单测；WebView 参数映射放在页面层。
enum BrowserUserAgentMode { mobile, desktop }

enum BrowserThemeMode { system, alwaysOn, alwaysOff }

/// 地址栏输入的内容不是网址时，用哪个站点搜索。
enum BrowserSearchEngine { google, bing, baidu, duckduckgo, custom }

/// 内置搜索地址模板，`%s` 是关键词占位符。
const Map<BrowserSearchEngine, String> browserSearchTemplates = {
  BrowserSearchEngine.google: 'https://www.google.com/search?q=%s',
  BrowserSearchEngine.bing: 'https://www.bing.com/search?q=%s',
  BrowserSearchEngine.baidu: 'https://www.baidu.com/s?wd=%s',
  BrowserSearchEngine.duckduckgo: 'https://duckduckgo.com/?q=%s',
};

BrowserSearchEngine? browserSearchEngineFromName(String? value) {
  return switch (value) {
    'google' => BrowserSearchEngine.google,
    'bing' => BrowserSearchEngine.bing,
    'baidu' => BrowserSearchEngine.baidu,
    'duckduckgo' => BrowserSearchEngine.duckduckgo,
    'custom' => BrowserSearchEngine.custom,
    _ => null,
  };
}

String browserSearchEngineToName(BrowserSearchEngine engine) => switch (engine) {
  BrowserSearchEngine.google => 'google',
  BrowserSearchEngine.bing => 'bing',
  BrowserSearchEngine.baidu => 'baidu',
  BrowserSearchEngine.duckduckgo => 'duckduckgo',
  BrowserSearchEngine.custom => 'custom',
};

/// 搜索服务配置：内置模板或用户自定义模板。
class BrowserSearchConfig {
  const BrowserSearchConfig({this.engine = BrowserSearchEngine.google, this.customTemplate = ''});

  static const defaults = BrowserSearchConfig();

  final BrowserSearchEngine engine;

  /// 只在 [BrowserSearchEngine.custom] 下生效，必须包含 `%s`。
  final String customTemplate;

  String get template =>
      engine == BrowserSearchEngine.custom ? customTemplate.trim() : browserSearchTemplates[engine]!;

  /// 自定义模板不合法时不能拿来做地址拼接。
  bool get isUsable {
    final value = template;
    if (!value.contains('%s')) return false;
    final uri = Uri.tryParse(value.replaceAll('%s', 'test'));
    return uri != null && (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty;
  }

  Uri? buildQuery(String query) {
    if (!isUsable) return null;
    return Uri.tryParse(template.replaceAll('%s', Uri.encodeQueryComponent(query)));
  }

  BrowserSearchConfig copyWith({BrowserSearchEngine? engine, String? customTemplate}) => BrowserSearchConfig(
    engine: engine ?? this.engine,
    customTemplate: customTemplate ?? this.customTemplate,
  );

  factory BrowserSearchConfig.fromJson(Map<String, dynamic> json) => BrowserSearchConfig(
    engine: browserSearchEngineFromName(json['engine'] as String?) ?? BrowserSearchEngine.google,
    customTemplate: json['customTemplate'] as String? ?? '',
  );

  Map<String, dynamic> toJson() => {
    'engine': browserSearchEngineToName(engine),
    if (customTemplate.isNotEmpty) 'customTemplate': customTemplate,
  };

  @override
  bool operator ==(Object other) =>
      other is BrowserSearchConfig && other.engine == engine && other.customTemplate == customTemplate;

  @override
  int get hashCode => Object.hash(engine, customTemplate);
}

/// 移动端 UA：谷歌、必应等站点按 UA 返回手机版页面。
const String browserMobileUserAgent =
    'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Mobile Safari/537.36';

/// 桌面端 UA：用于「请求桌面版网站」。
const String browserDesktopUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36';

BrowserUserAgentMode? browserUserAgentModeFromName(String? value) {
  return switch (value) {
    'mobile' => BrowserUserAgentMode.mobile,
    'desktop' => BrowserUserAgentMode.desktop,
    _ => null,
  };
}

BrowserThemeMode? browserThemeModeFromName(String? value) {
  return switch (value) {
    'system' => BrowserThemeMode.system,
    'on' => BrowserThemeMode.alwaysOn,
    'off' => BrowserThemeMode.alwaysOff,
    _ => null,
  };
}

String browserUserAgentModeToName(BrowserUserAgentMode mode) => switch (mode) {
  BrowserUserAgentMode.mobile => 'mobile',
  BrowserUserAgentMode.desktop => 'desktop',
};

String browserThemeModeToName(BrowserThemeMode mode) => switch (mode) {
  BrowserThemeMode.system => 'system',
  BrowserThemeMode.alwaysOn => 'on',
  BrowserThemeMode.alwaysOff => 'off',
};

/// 浏览器全局默认值，未单独设置的站点都跟随这里。
class BrowserGlobalPrefs {
  const BrowserGlobalPrefs({
    this.userAgent = BrowserUserAgentMode.mobile,
    this.theme = BrowserThemeMode.system,
    this.search = BrowserSearchConfig.defaults,
    this.autoClearOnExit = false,
  });

  static const defaults = BrowserGlobalPrefs();

  final BrowserUserAgentMode userAgent;
  final BrowserThemeMode theme;
  final BrowserSearchConfig search;

  /// 关闭网页或退出浏览器时自动清除 Cookie、站点数据与浏览记录。
  final bool autoClearOnExit;

  BrowserGlobalPrefs copyWith({
    BrowserUserAgentMode? userAgent,
    BrowserThemeMode? theme,
    BrowserSearchConfig? search,
    bool? autoClearOnExit,
  }) {
    return BrowserGlobalPrefs(
      userAgent: userAgent ?? this.userAgent,
      theme: theme ?? this.theme,
      search: search ?? this.search,
      autoClearOnExit: autoClearOnExit ?? this.autoClearOnExit,
    );
  }

  factory BrowserGlobalPrefs.fromJson(Map<String, dynamic> json) {
    return BrowserGlobalPrefs(
      userAgent: browserUserAgentModeFromName(json['userAgent'] as String?) ?? BrowserUserAgentMode.mobile,
      theme: browserThemeModeFromName(json['theme'] as String?) ?? BrowserThemeMode.system,
      search: json['search'] is Map
          ? BrowserSearchConfig.fromJson(Map<String, dynamic>.from(json['search'] as Map))
          : BrowserSearchConfig.defaults,
      autoClearOnExit: json['autoClearOnExit'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
    'userAgent': browserUserAgentModeToName(userAgent),
    'theme': browserThemeModeToName(theme),
    'search': search.toJson(),
    'autoClearOnExit': autoClearOnExit,
  };

  @override
  bool operator ==(Object other) =>
      other is BrowserGlobalPrefs &&
      other.userAgent == userAgent &&
      other.theme == theme &&
      other.search == search &&
      other.autoClearOnExit == autoClearOnExit;

  @override
  int get hashCode => Object.hash(userAgent, theme, search, autoClearOnExit);
}

/// 单个站点的覆盖配置。`null` 表示跟随全局设置。
class BrowserSitePrefs {
  const BrowserSitePrefs({this.userAgent, this.theme, this.javaScriptEnabled = true});

  static const defaults = BrowserSitePrefs();

  final BrowserUserAgentMode? userAgent;
  final BrowserThemeMode? theme;
  final bool javaScriptEnabled;

  BrowserSitePrefs copyWith({
    BrowserUserAgentMode? userAgent,
    BrowserThemeMode? theme,
    bool? javaScriptEnabled,
    bool clearUserAgent = false,
    bool clearTheme = false,
  }) {
    return BrowserSitePrefs(
      userAgent: clearUserAgent ? null : (userAgent ?? this.userAgent),
      theme: clearTheme ? null : (theme ?? this.theme),
      javaScriptEnabled: javaScriptEnabled ?? this.javaScriptEnabled,
    );
  }

  factory BrowserSitePrefs.fromJson(Map<String, dynamic> json) {
    final theme = browserThemeModeFromName(json['theme'] as String?);
    return BrowserSitePrefs(
      userAgent: browserUserAgentModeFromName(json['userAgent'] as String?),
      // 站点级只有「始终开启 / 始终关闭」，没有跟随系统。
      theme: theme == BrowserThemeMode.system ? null : theme,
      javaScriptEnabled: json['javaScriptEnabled'] as bool? ?? true,
    );
  }

  Map<String, dynamic> toJson() => {
    if (userAgent != null) 'userAgent': browserUserAgentModeToName(userAgent!),
    if (theme != null) 'theme': browserThemeModeToName(theme!),
    'javaScriptEnabled': javaScriptEnabled,
  };

  @override
  bool operator ==(Object other) =>
      other is BrowserSitePrefs &&
      other.userAgent == userAgent &&
      other.theme == theme &&
      other.javaScriptEnabled == javaScriptEnabled;

  @override
  int get hashCode => Object.hash(userAgent, theme, javaScriptEnabled);
}

/// 实际下发给 WebView 的最终配置（已经合并站点覆盖与全局默认）。
class BrowserRuntimeConfig {
  const BrowserRuntimeConfig({required this.userAgent, required this.theme, required this.javaScriptEnabled});

  final BrowserUserAgentMode userAgent;
  final BrowserThemeMode theme;
  final bool javaScriptEnabled;

  bool get isDesktop => userAgent == BrowserUserAgentMode.desktop;

  String get userAgentString => isDesktop ? browserDesktopUserAgent : browserMobileUserAgent;

  BrowserRuntimeConfig copyWith({BrowserUserAgentMode? userAgent, BrowserThemeMode? theme, bool? javaScriptEnabled}) {
    return BrowserRuntimeConfig(
      userAgent: userAgent ?? this.userAgent,
      theme: theme ?? this.theme,
      javaScriptEnabled: javaScriptEnabled ?? this.javaScriptEnabled,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is BrowserRuntimeConfig &&
      other.userAgent == userAgent &&
      other.theme == theme &&
      other.javaScriptEnabled == javaScriptEnabled;

  @override
  int get hashCode => Object.hash(userAgent, theme, javaScriptEnabled);
}

BrowserRuntimeConfig resolveBrowserRuntime(BrowserSitePrefs? site, BrowserGlobalPrefs global) {
  return BrowserRuntimeConfig(
    userAgent: site?.userAgent ?? global.userAgent,
    theme: site?.theme ?? global.theme,
    javaScriptEnabled: site?.javaScriptEnabled ?? true,
  );
}
