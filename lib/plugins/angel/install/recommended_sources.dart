/// 内置的 Angel Live 推荐插件源。
///
/// 官方源 `https://plugins.carsonn.works` 已下线（2026-12 起 SSL 握手失败），
/// 这里收录社区仍在维护、实测可访问的替代源。原始地址统一写
/// `raw.githubusercontent.com`，`AngelRemoteSource.load` 会并发展开 jsDelivr 与
/// gh-proxy 系列镜像（`ghfast.top` 已失效，不再使用）；个别自带分发域名
/// （如 GitHub Pages）的源在 [AngelRecommendedSource.mirrors] 里给镜像。
///
/// 2026-12-24 逐条实测：以下 10 条都能读到 `plugins` 数据（1~5 个），
/// jsDelivr 全量可用；`willrao.github.io` 的 GitHub Pages 直连 15 秒超时，
/// 所以这两条的首选直接写 jsDelivr，Pages 地址留作镜像（旧配置仍能匹配到名称）。
/// 来秀改用内置插件包（assets/angellive_plugins），twitcher 不再推荐，都不在推荐源中；
/// Stripchat 因详情接口被 Cloudflare 拦截（2026-12-30 平台检查，403/404）已下线，
/// 内置包也不再展示。
class AngelRecommendedSource {
  const AngelRecommendedSource({required this.label, required this.url, this.mirrors = const <String>[]});

  /// 界面展示名称。
  final String label;

  /// 首选订阅地址（索引 JSON）。
  final String url;

  /// 首选地址不可用时按顺序尝试的镜像地址。
  final List<String> mirrors;
}

abstract final class AngelRecommendedSources {
  /// 按地址（含镜像地址）找推荐源，供「已配置的插件源」显示名称与图标。
  static AngelRecommendedSource? matchUrl(String url) {
    final String normalized = url.trim();
    if (normalized.isEmpty) {
      return null;
    }
    for (final AngelRecommendedSource source in all) {
      if (source.url == normalized || source.mirrors.contains(normalized)) {
        return source;
      }
    }
    return null;
  }

  static const List<AngelRecommendedSource> all = <AngelRecommendedSource>[
    AngelRecommendedSource(
      label: 'B站 · 虎牙 · 斗鱼 · 抖音（lger5933）',
      url: 'https://raw.githubusercontent.com/lger5933-gif/angellive-plugins/main/plugins.json',
    ),
    AngelRecommendedSource(
      label: '斗鱼 · 抖音（MoYuM）',
      url: 'https://raw.githubusercontent.com/MoYuM/angellive-plugins/main/plugins.json',
    ),
    AngelRecommendedSource(
      label: '斗鱼 · 抖音（修复版）',
      url: 'https://raw.githubusercontent.com/Z-GIYHUB/angellive-plugins-fix/main/plugins.json',
    ),
    AngelRecommendedSource(
      label: 'Binance · OKX · YouTube · Twitch',
      url: 'https://raw.githubusercontent.com/X1-1U/angellive-binance-okx/main/dist/source.json',
    ),
    AngelRecommendedSource(
      label: '花椒直播（WillRao）',
      url: 'https://cdn.jsdelivr.net/gh/WillRao/AngelLive-huajiao-plugin@main/docs/index.json',
      mirrors: <String>['https://willrao.github.io/AngelLive-huajiao-plugin/index.json'],
    ),
    AngelRecommendedSource(
      label: '17LIVE（WillRao）',
      url: 'https://cdn.jsdelivr.net/gh/WillRao/AngelLive-17live-plugin@main/docs/index.json',
      mirrors: <String>['https://willrao.github.io/AngelLive-17live-plugin/index.json'],
    ),
    AngelRecommendedSource(
      label: 'SinParty（asicv）',
      url: 'https://raw.githubusercontent.com/asicv/angellive-sinparty-plugin/main/index.json',
    ),
    AngelRecommendedSource(
      label: '小平台合集 · xiaoya',
      url: 'https://raw.githubusercontent.com/fengxue12579/angellive-plugins/main/xiaoya-source.json',
    ),
    AngelRecommendedSource(
      label: '小平台合集 · liveall',
      url: 'https://raw.githubusercontent.com/fengxue12579/angellive-plugins/main/liveall-source-308.json',
    ),
    AngelRecommendedSource(
      label: '小平台合集 · xiaoxinxin',
      url: 'https://raw.githubusercontent.com/fengxue12579/angellive-plugins/main/xiaoxinxin-source.json',
    ),
  ];
}
