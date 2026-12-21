/// 插件平台的内置品牌图标。
///
/// 很多社区插件包（小平台合集等）只带 `manifest.json` + `index.js`，没有
/// `assets/` 图标，之前所有插件平台都退回同一个默认 [logo.png]，在平台页
/// 和推荐源列表里长得一模一样。这里按插件 id 内置一套区分度高的图标，
/// 插件自带图标时仍然优先用插件自己的。
const Map<String, String> kAngelPluginBrandIcons = <String, String>{
  'xiaoxinxin': 'assets/images/angel_xiaoxinxin.png',
  'liveall': 'assets/images/angel_liveall.png',
  'stripchat': 'assets/images/angel_stripchat.png',
  'xiaoya': 'assets/images/angel_xiaoya.png',
  'laixiu': 'assets/images/angel_laixiu.png',
  'twitcher': 'assets/images/angel_twitcher.png',
};

/// 内置品牌图标对应的展示名兜底。仅在插件目录尚未加载时使用，正常路径
/// 以插件 manifest 的 displayName 为准。
const Map<String, String> kAngelPluginBrandNames = <String, String>{
  'xiaoxinxin': '小心心直播',
  'liveall': '直播聚合',
  'stripchat': 'Stripchat',
};

/// 按插件 id 取品牌图标；兼容带 `angel_` 前缀的站点 id，大小写不敏感。
String? angelPluginBrandIcon(String? pluginId) {
  final String? id = _normalizePluginId(pluginId);
  return id == null ? null : kAngelPluginBrandIcons[id];
}

/// 插件目录还没注册时的展示名兜底；识别不到返回 null。
String? angelPluginBrandName(String? pluginId) {
  final String? id = _normalizePluginId(pluginId);
  return id == null ? null : kAngelPluginBrandNames[id];
}

String? _normalizePluginId(String? pluginId) {
  if (pluginId == null) return null;
  String id = pluginId.trim().toLowerCase();
  const String prefix = 'angel_';
  if (id.startsWith(prefix)) id = id.substring(prefix.length);
  return id;
}

/// 从任意文本（推荐源名称、订阅地址等）里识别出对应插件并返回品牌图标。
///
/// 长 key 优先匹配，避免短 id 抢先命中；识别不到返回 null，由调用方退回通用图标。
String? angelPluginBrandIconForText(String text) {
  final String haystack = text.toLowerCase();
  String? bestKey;
  for (final String key in kAngelPluginBrandIcons.keys) {
    if (haystack.contains(key) && (bestKey == null || key.length > bestKey.length)) {
      bestKey = key;
    }
  }
  return bestKey == null ? null : kAngelPluginBrandIcons[bestKey];
}
