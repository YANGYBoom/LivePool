import 'dart:convert';

import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/plugins/angel/model/remote_source.dart';

/// 读取成功的在线插件源快照。
///
/// 插件源大多挂在 GitHub 原始地址上，国内经常要科学上网才能拉到，慢起来要等
/// 十几秒。已经读过一次的源再点开时直接展示这份快照，不再重新请求；需要最新
/// 版本时由用户显式刷新。
abstract final class AngelSourceCache {
  static const String storageKey = 'angelPluginSourceCache';

  /// 最多保留的源数量，避免缓存无限增长（已配置源上限 20 条）。
  static const int maxEntries = 24;

  /// 读缓存；没有或已经读不出来（结构变了、数据损坏）都返回 null。
  static AngelRemoteSource? read(String key) {
    final String normalized = key.trim();
    if (normalized.isEmpty) {
      return null;
    }
    final Map<String, Object?> entry = _readAll()[normalized] ?? const <String, Object?>{};
    if (entry.isEmpty) {
      return null;
    }
    return _decode(entry);
  }

  static Future<void> write(String key, AngelRemoteSource source) async {
    final String normalized = key.trim();
    if (normalized.isEmpty || source.plugins.isEmpty) {
      return;
    }
    final Map<String, Map<String, Object?>> all = _readAll();
    // 已存在的先删掉再放到末尾，相当于按「最近读过」排序，淘汰最旧的。
    all.remove(normalized);
    all[normalized] = <String, Object?>{
      'name': source.name,
      'url': source.url,
      'cachedAt': DateTime.now().millisecondsSinceEpoch,
      'plugins': <Object?>[for (final AngelRemotePlugin plugin in source.plugins) plugin.toJson()],
    };
    while (all.length > maxEntries) {
      all.remove(all.keys.first);
    }
    await _writeAll(all);
  }

  static Future<void> remove(String key) async {
    final String normalized = key.trim();
    final Map<String, Map<String, Object?>> all = _readAll();
    if (all.remove(normalized) == null) {
      return;
    }
    await _writeAll(all);
  }

  static AngelRemoteSource? _decode(Map<String, Object?> entry) {
    final Object? rawPlugins = entry['plugins'];
    if (rawPlugins is! List) {
      return null;
    }
    final List<AngelRemotePlugin> plugins = <AngelRemotePlugin>[];
    for (final Object? raw in rawPlugins) {
      final AngelRemotePlugin? plugin = AngelRemotePlugin.tryParse(raw);
      if (plugin != null) {
        plugins.add(plugin);
      }
    }
    if (plugins.isEmpty) {
      return null;
    }
    return AngelRemoteSource(name: '${entry['name'] ?? ''}', url: '${entry['url'] ?? ''}', plugins: plugins);
  }

  static Map<String, Map<String, Object?>> _readAll() {
    try {
      final String? raw = HivePrefUtil.getString(storageKey);
      if (raw == null || raw.trim().isEmpty) {
        return <String, Map<String, Object?>>{};
      }
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return <String, Map<String, Object?>>{};
      }
      final Map<String, Map<String, Object?>> result = <String, Map<String, Object?>>{};
      decoded.forEach((Object? key, Object? value) {
        if (key is String && value is Map) {
          result[key] = value.map<String, Object?>((Object? k, Object? v) => MapEntry<String, Object?>('$k', v));
        }
      });
      return result;
    } on Object {
      return <String, Map<String, Object?>>{};
    }
  }

  static Future<void> _writeAll(Map<String, Map<String, Object?>> all) async {
    try {
      await HivePrefUtil.setString(storageKey, jsonEncode(all));
    } on Object {
      // 缓存写不进去只影响下次要不要再请求一次，不该打断读取流程。
    }
  }
}
