import 'dart:async';

import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/plugins/angel/install/plugin_credentials.dart';
import 'package:livepool/plugins/angel/install/plugin_sources.dart';
import 'package:livepool/plugins/angel/site/plugin_site_catalog.dart';

/// Angel 插件设置的备份快照：来源列表、启停开关、版本锁定与登录 Cookie。
///
/// 插件本体（ZIP 解压后的脚本与元数据）属于本机文件，不放进设置备份；
/// 登录 Cookie 属于敏感数据，只在允许导出敏感数据时写入。
abstract final class AngelPluginBackup {
  static const String _enabledPrefix = 'angelPluginEnabled_';
  static const String _versionPrefix = 'angelPluginVersion_';
  static const String _cookiePrefix = 'angelCookie_';

  static Map<String, dynamic> exportState({required bool includeCredentials}) {
    final Map<String, bool> enabled = <String, bool>{};
    for (final String key in HivePrefUtil.keysWithPrefix(_enabledPrefix)) {
      final String id = _normalizeId(key.substring(_enabledPrefix.length));
      final bool? value = HivePrefUtil.getBool(key);
      if (id.isNotEmpty && value != null) enabled[id] = value;
    }
    final Map<String, String> pinnedVersions = <String, String>{};
    for (final String key in HivePrefUtil.keysWithPrefix(_versionPrefix)) {
      final String id = _normalizeId(key.substring(_versionPrefix.length));
      final String? value = HivePrefUtil.getString(key)?.trim();
      if (id.isNotEmpty && value != null && value.isNotEmpty) pinnedVersions[id] = value;
    }
    final Map<String, dynamic> result = <String, dynamic>{
      'sources': AngelPluginSourceStore.list(),
      'enabled': enabled,
      'pinnedVersions': pinnedVersions,
    };
    if (includeCredentials) {
      final Map<String, String> credentials = <String, String>{};
      for (final String key in HivePrefUtil.keysWithPrefix(_cookiePrefix)) {
        final String id = _normalizeId(key.substring(_cookiePrefix.length));
        final String value = AngelPluginCredentialStore.cookieFor(id);
        if (id.isNotEmpty && value.isNotEmpty) credentials[id] = value;
      }
      result['credentials'] = credentials;
    }
    return result;
  }

  static void validateState(Object? raw) {
    parseState(raw);
  }

  static Map<String, dynamic> parseState(Object? raw) {
    if (raw is! Map || raw.keys.any((Object? key) => key is! String)) {
      throw const FormatException('Invalid backup section: angelPlugins');
    }
    final Object? sourcesRaw = raw['sources'];
    if (sourcesRaw is! List || sourcesRaw.any((Object? item) => item is! String)) {
      throw const FormatException('Invalid backup field: angelPluginSources');
    }
    final List<String> sources = <String>[];
    for (final String item in sourcesRaw.cast<String>()) {
      final String value = item.trim();
      if (value.isNotEmpty && !sources.contains(value)) sources.add(value);
    }
    final Map<String, bool> enabled = _parseBoolMap(raw['enabled'], 'angelPluginEnabled');
    final Map<String, String> pinnedVersions = _parseStringMap(raw['pinnedVersions'], 'angelPluginPinnedVersions');
    final Object? credentialsRaw = raw['credentials'];
    final Map<String, String>? credentials = credentialsRaw == null
        ? null
        : _parseStringMap(credentialsRaw, 'angelPluginCredentials');
    return <String, dynamic>{
      'sources': sources,
      'enabled': enabled,
      'pinnedVersions': pinnedVersions,
      'credentials': credentials,
    };
  }

  /// 用备份覆盖插件设置。缺少 `credentials` 时保留本机已有的登录态。
  static void importState(Object? raw) {
    final Map<String, dynamic> parsed = parseState(raw);
    final List<String> sources = parsed['sources'] as List<String>;
    final Map<String, bool> enabled = parsed['enabled'] as Map<String, bool>;
    final Map<String, String> pinnedVersions = parsed['pinnedVersions'] as Map<String, String>;
    final Map<String, String>? credentials = parsed['credentials'] as Map<String, String>?;

    final Map<String, dynamic> updates = <String, dynamic>{AngelPluginSourceStore.storageKey: sources};
    for (final String id in <String>{..._keysUnder(_enabledPrefix), ...enabled.keys}) {
      updates['$_enabledPrefix$id'] = enabled[id] ?? true;
    }
    for (final String id in <String>{..._keysUnder(_versionPrefix), ...pinnedVersions.keys}) {
      updates['$_versionPrefix$id'] = pinnedVersions[id] ?? '';
    }
    if (credentials != null) {
      for (final String id in <String>{..._keysUnder(_cookiePrefix), ...credentials.keys}) {
        updates['$_cookiePrefix$id'] = credentials[id] ?? '';
      }
    }
    unawaited(HivePrefUtil.setPrefs(updates));

    // 已装入运行时的插件同步更新开关，界面回到插件页就能看到恢复后的状态。
    for (final AngelPluginSiteHandle handle in AngelPluginCatalog.instance.handles) {
      final String pluginId = _normalizeId(handle.plugin.pluginId);
      AngelPluginCatalog.instance.setEnabled(handle.siteId, enabled[pluginId] ?? true);
    }
  }

  static Set<String> _keysUnder(String prefix) {
    final Set<String> result = <String>{};
    for (final String key in HivePrefUtil.keysWithPrefix(prefix)) {
      final String id = _normalizeId(key.substring(prefix.length));
      if (id.isNotEmpty) result.add(id);
    }
    return result;
  }

  static Map<String, bool> _parseBoolMap(Object? raw, String field) {
    if (raw == null) return <String, bool>{};
    if (raw is! Map || raw.keys.any((Object? key) => key is! String)) {
      throw FormatException('Invalid backup field: $field');
    }
    final Map<String, bool> result = <String, bool>{};
    for (final MapEntry<dynamic, dynamic> entry in raw.entries) {
      final String id = _normalizeId(entry.key as String);
      final Object? value = entry.value;
      if (id.isEmpty || value is! bool) {
        throw FormatException('Invalid backup field: $field');
      }
      result[id] = value;
    }
    return result;
  }

  static Map<String, String> _parseStringMap(Object? raw, String field) {
    if (raw == null) return <String, String>{};
    if (raw is! Map || raw.keys.any((Object? key) => key is! String)) {
      throw FormatException('Invalid backup field: $field');
    }
    final Map<String, String> result = <String, String>{};
    for (final MapEntry<dynamic, dynamic> entry in raw.entries) {
      final String id = _normalizeId(entry.key as String);
      final Object? value = entry.value;
      if (id.isEmpty || value is! String) {
        throw FormatException('Invalid backup field: $field');
      }
      final String trimmed = value.trim();
      if (trimmed.isNotEmpty) result[id] = trimmed;
    }
    return result;
  }

  static String _normalizeId(String raw) => raw.trim().toLowerCase();
}
