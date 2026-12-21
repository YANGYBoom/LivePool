import 'package:livepool/core/storage/hive_pref_util.dart';

/// 插件启用/停用开关。
///
/// 停用只影响「平台列表里出不出现」，插件仍然装着、登录态也保留；重新打开立刻
/// 回来。用 `angelPluginEnabled_<pluginId>` 存，缺键按启用处理（老版本升级上来
/// 的插件不该突然消失）。
abstract final class AngelPluginSettings {
  static String _key(String pluginId) => 'angelPluginEnabled_${pluginId.trim().toLowerCase()}';

  static bool isEnabled(String pluginId) {
    try {
      return HivePrefUtil.getBool(_key(pluginId)) ?? true;
    } on Object {
      return true;
    }
  }

  static Future<void> setEnabled(String pluginId, bool enabled) async {
    await HivePrefUtil.setBool(_key(pluginId), enabled);
  }

  static String _pinKey(String pluginId) => 'angelPluginVersion_${pluginId.trim().toLowerCase()}';

  /// 用户回滚后锁定的版本；null 表示跟最新。
  static String? pinnedVersion(String pluginId) {
    try {
      final String? version = HivePrefUtil.getString(_pinKey(pluginId))?.trim();
      return version == null || version.isEmpty ? null : version;
    } on Object {
      return null;
    }
  }

  static Future<void> setPinnedVersion(String pluginId, String? version) async {
    if (version == null || version.trim().isEmpty) {
      await HivePrefUtil.remove(_pinKey(pluginId));
      return;
    }
    await HivePrefUtil.setString(_pinKey(pluginId), version.trim());
  }
}
