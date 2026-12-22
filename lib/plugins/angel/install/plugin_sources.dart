import 'package:livepool/core/storage/hive_pref_util.dart';

/// 用户自己配置的 Angel Live 插件源地址。
///
/// 存整个 URL（安装源 JSON 或站点根地址都行），最多保留 [maxSources] 条，
/// 新加的排前面，重复地址不重复存。加载成功一次就记一条，下次打开页面直接选。
abstract final class AngelPluginSourceStore {
  static const String storageKey = 'angelPluginSources';
  static const String _storageKey = storageKey;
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

  static Future<void> add(String url) async {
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
  }

  static Future<void> remove(String url) async {
    final List<String> current = list()..removeWhere((String item) => item == url.trim());
    await HivePrefUtil.setStringList(_storageKey, current);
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
