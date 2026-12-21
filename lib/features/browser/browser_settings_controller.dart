import 'package:livepool/core/index.dart';
import 'package:livepool/features/browser/browser_preferences.dart';

/// 站点浏览器的全局设置，按 Hive 持久化。
class BrowserSettingsController extends GetxController {
  final Rx<BrowserGlobalPrefs> prefs = hiveObject(
    // 键名带版本：配置结构变化时老缓存不会互相干扰。
    'browserGlobalPrefsV1',
    BrowserGlobalPrefs.defaults,
    fromJson: BrowserGlobalPrefs.fromJson,
    toJson: (value) => value.toJson(),
  );

  void setUserAgent(BrowserUserAgentMode mode) => prefs.v = prefs.v.copyWith(userAgent: mode);

  void setTheme(BrowserThemeMode mode) => prefs.v = prefs.v.copyWith(theme: mode);

  void setSearchEngine(BrowserSearchEngine engine) =>
      prefs.v = prefs.v.copyWith(search: prefs.v.search.copyWith(engine: engine));

  void setSearchTemplate(String template) =>
      prefs.v = prefs.v.copyWith(search: prefs.v.search.copyWith(customTemplate: template.trim()));

  void setAutoClearOnExit(bool value) => prefs.v = prefs.v.copyWith(autoClearOnExit: value);

  /// 备份用：导出的字段名。
  static Map<String, dynamic> extractConfig(Map<String, dynamic>? data) => BrowserGlobalPrefs.defaults.toJson();

  Map<String, dynamic> toJson() => prefs.v.toJson();

  void fromJson(Map<String, dynamic> json) => prefs.v = BrowserGlobalPrefs.fromJson(json);
}
