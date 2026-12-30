/// 已停止支持的 Angel 插件 id（不带 `angel_` 前缀）。
///
/// 2026-12-30 平台健康检查：Stripchat 的详情接口
/// `/api/front/v2/models/username/{用户名}` 已被 Cloudflare 拦截（代理 403、
/// 直连 404），房间全部打不开。插件即使已经装在本地也不再注册，内置包列表
/// 不再展示，相关平台、关注和分享链接统一按「已下线」处理。
const Set<String> kRetiredAngelPluginIds = <String>{'stripchat'};

String _angelPluginKey(String? id) {
  final String normalized = (id ?? '').trim().toLowerCase();
  const String prefix = 'angel_';
  return normalized.startsWith(prefix) ? normalized.substring(prefix.length) : normalized;
}

/// 判断插件 id 或站点 id（`angel_<pluginId>`）是否属于已停止支持的插件。
bool isRetiredAngelPluginId(String? pluginId) => kRetiredAngelPluginIds.contains(_angelPluginKey(pluginId));
