import 'dart:convert';

import 'package:livepool/core/storage/hive_pref_util.dart';

/// 用户自己配置的 Angel Live 插件源地址。
///
/// 存整个 URL（安装源 JSON 或站点根地址都行），最多保留 [maxSources] 条，
/// 新加的排前面，重复地址不重复存。加载成功一次就记一条，下次打开页面直接选。
abstract final class AngelPluginSourceStore {
  static const String storageKey = 'angelPluginSources';
  static const String _storageKey = storageKey;
  static const String metaStorageKey = 'angelPluginSourceMeta';
  static const int maxSources = 20;

  static List<String> list() {
    try {
      return HivePrefUtil.getStringList(_storageKey)
              ?.map((String item) => item.trim())
              .where((String item) => item.isNotEmpty)
              .toList() ??
          <String>[];
    } on Object {
      return <String>[];
    }
  }

  /// 保存地址，同时记录源的展示名称和图标匹配线索（自定义源读取成功后写入）。
  static Future<void> add(String url, {String? name, String? iconHint}) async {
    final String value = url.trim();
    if (value.isEmpty) {
      return;
    }
    final List<String> current = list()..removeWhere((String item) => item == value);
    current.insert(0, value);
    while (current.length > maxSources) {
      current.removeLast();
    }
    await HivePrefUtil.setStringList(_storageKey, current);
    if ((name ?? '').trim().isNotEmpty || (iconHint ?? '').trim().isNotEmpty) {
      final Map<String, Map<String, String>> meta = _readMeta();
      meta[value] = <String, String>{
        if ((name ?? '').trim().isNotEmpty) 'name': name!.trim(),
        if ((iconHint ?? '').trim().isNotEmpty) 'icon': iconHint!.trim(),
      };
      await _writeMeta(meta);
    }
  }

  /// 读取某个已配置源的展示元信息（旧数据没有时返回 null）。
  static Map<String, String>? metaFor(String url) {
    final Map<String, String>? meta = _readMeta()[url.trim()];
    return meta == null || meta.isEmpty ? null : meta;
  }

  static Map<String, Map<String, String>> _readMeta() {
    try {
      final String? raw = HivePrefUtil.getString(metaStorageKey);
      if (raw == null || raw.trim().isEmpty) {
        return <String, Map<String, String>>{};
      }
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return <String, Map<String, String>>{};
      }
      final Map<String, Map<String, String>> result = <String, Map<String, String>>{};
      decoded.forEach((Object? key, Object? value) {
        if (key is String && value is Map) {
          final Map<String, String> entry = <String, String>{};
          value.forEach((Object? k, Object? v) {
            if (k is String && v != null) entry[k] = '$v';
          });
          if (entry.isNotEmpty) result[key] = entry;
        }
      });
      return result;
    } on Object {
      return <String, Map<String, String>>{};
    }
  }

  static Future<void> _writeMeta(Map<String, Map<String, String>> meta) async {
    await HivePrefUtil.setString(metaStorageKey, jsonEncode(meta));
  }

  static Future<void> remove(String url) async {
    final String value = url.trim();
    final List<String> current = list()..removeWhere((String item) => item == value);
    await HivePrefUtil.setStringList(_storageKey, current);
    final Map<String, Map<String, String>> meta = _readMeta();
    if (meta.remove(value) != null) {
      await _writeMeta(meta);
    }
  }

  /// 给界面用的短标签：优先显示源文件名（`…/s/P8ZU4fGkYbaS.json`）。
  static String labelFor(String url) {
    final Uri? uri = Uri.tryParse(url);
    if (uri == null) {
      return url;
    }
    final List<String> segments = uri.pathSegments.where((String item) => item.isNotEmpty).toList();
    if (segments.isEmpty) {
      return uri.host;
    }
    final String last = segments.last;
    return uri.host.isEmpty ? last : '${uri.host}/$last';
  }
}
