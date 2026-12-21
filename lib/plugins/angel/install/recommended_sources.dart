/// 内置的 Angel Live 推荐插件源。
///
/// 官方源 `https://plugins.carsonn.works` 已下线（2026-12 起 SSL 握手失败），
/// 这里收录社区仍在维护、实测可访问的替代源。原始地址统一写
/// `raw.githubusercontent.com`，`AngelRemoteSource.load` 会自动尝试
/// `ghfast.top` / `gh-proxy.com` / jsDelivr 镜像；个别自带分发域名（如
/// GitHub Pages）的源在 [AngelRecommendedSource.mirrors] 里单独给镜像。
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
      url: 'https://willrao.github.io/AngelLive-huajiao-plugin/index.json',
      mirrors: <String>['https://cdn.jsdelivr.net/gh/WillRao/AngelLive-huajiao-plugin@main/docs/index.json'],
    ),
    AngelRecommendedSource(
      label: '17LIVE（WillRao）',
      url: 'https://willrao.github.io/AngelLive-17live-plugin/index.json',
      mirrors: <String>['https://cdn.jsdelivr.net/gh/WillRao/AngelLive-17live-plugin@main/docs/index.json'],
    ),
    AngelRecommendedSource(
      label: 'Stripchat（shi113）',
      url: 'https://raw.githubusercontent.com/shi113/AngelLive-Stripchat/main/plugins.json',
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
      label: '小平台合集 · laixiu',
      url: 'https://raw.githubusercontent.com/fengxue12579/angellive-plugins/main/laixiu-source.json',
    ),
    AngelRecommendedSource(
      label: '小平台合集 · stripchat',
      url: 'https://raw.githubusercontent.com/fengxue12579/angellive-plugins/main/stripchat-source.json',
    ),
    AngelRecommendedSource(
      label: '小平台合集 · twitcher',
      url: 'https://raw.githubusercontent.com/fengxue12579/angellive-plugins/main/twitcher-source.json',
    ),
    AngelRecommendedSource(
      label: '小平台合集 · xiaoxinxin',
      url: 'https://raw.githubusercontent.com/fengxue12579/angellive-plugins/main/xiaoxinxin-source.json',
    ),
  ];
}
