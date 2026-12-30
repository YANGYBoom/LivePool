import 'package:livepool/shared/platforms/yy/yy_site.dart';
import 'package:dio/dio.dart';
import 'package:livepool/shared/platforms/bigo/bigo_site.dart';
import 'package:livepool/shared/platforms/inke/inke_site.dart';
import 'package:livepool/shared/platforms/soop/soop_site.dart';
import 'package:livepool/shared/platforms/huya/huya_site.dart';

import 'package:livepool/shared/platforms/live_site.dart';

import 'package:livepool/shared/platforms/chzzk/chzzk_site.dart';
import 'package:livepool/shared/platforms/fc2live/fc2_site.dart';
import 'package:livepool/shared/platforms/weibo/weibo_site.dart';
import 'package:livepool/shared/platforms/acfun/acfun_site.dart';
import 'package:livepool/shared/platforms/douyu/douyu_site.dart';
import 'package:livepool/shared/platforms/liveme/liveme_site.dart';
import 'package:livepool/shared/platforms/tiktok/tiktok_site.dart';
import 'package:livepool/shared/platforms/douyin/douyin_site.dart';
import 'package:livepool/shared/platforms/jdlive/jd_live_site.dart';
import 'package:livepool/shared/platforms/youtube/youtube_site.dart';
import 'package:livepool/shared/platforms/sixroom/sixroom_site.dart';
import 'package:livepool/shared/platforms/picarto/picarto_site.dart';
import 'package:livepool/shared/platforms/niconico/niconico_site.dart';
import 'package:livepool/shared/platforms/niconico/niconico_contract.dart';
import 'package:livepool/shared/platforms/showroom/showroom_site.dart';
import 'package:livepool/shared/platforms/missevan/missevan_site.dart';
import 'package:livepool/shared/platforms/kilakila/kilakila_site.dart';
import 'package:livepool/shared/platforms/looklive/look_live_site.dart';
import 'package:livepool/plugins/angel/model/retired_plugins.dart';
import 'package:livepool/shared/platforms/pandalive/pandalive_site.dart';
import 'package:livepool/shared/platforms/kugoulive/kugou_live_site.dart';
import 'package:livepool/shared/platforms/baidulive/baidu_live_site.dart';

import 'package:livepool/core/index.dart';
import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:livepool/plugins/angel/site/plugin_brand_icon.dart';
import 'package:livepool/plugins/angel/site/plugin_site_catalog.dart';

import 'package:livepool/shared/platforms/xiaohongshu/xiaohongshu_site.dart';
import 'package:livepool/shared/platforms/twitcasting/twitcasting_site.dart';
import 'package:livepool/shared/platforms/seventeenlive/seventeenlive_site.dart';

import 'package:livepool/shared/platforms/cc/cc_site.dart';

import 'package:livepool/shared/platforms/steambroadcast/steam_broadcast_site.dart';

import 'package:livepool/domains/iptv/data/platforms/iptv_site.dart';
import 'package:livepool/shared/platforms/twitch/twitch_site.dart';
import 'package:livepool/shared/platforms/kuaishou/kuaishou_site.dart';
import 'package:livepool/shared/platforms/bilibili/bilibili_site.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/core/consts/platform_ids.dart';
import 'package:livepool/core/platform/platform_utils.dart';
import 'package:livepool/shared/platforms/empty_danmaku.dart';
import 'package:livepool/shared/platforms/live_danmaku_capability.dart';

class Sites {
  static NiconicoMasterReader? niconicoMasterReader;

  static Future<String> _missingNiconicoMasterReader(
    Uri source,
    String? Function(Uri) cookies,
    CancelToken cancel,
    String Function(Uri) findProxy,
  ) => Future.error(StateError('Sites.niconicoMasterReader 未绑定：请在 App 装配层注入 readNiconicoMaster。'));

  static Future<String> _resolveNiconicoMaster(
    Uri source,
    String? Function(Uri) cookies,
    CancelToken cancel,
    String Function(Uri) findProxy,
  ) => (niconicoMasterReader ?? _missingNiconicoMasterReader)(source, cookies, cancel, findProxy);

  static bool supportsDanmakuTransport(String? platform) {
    final id = platform?.trim().toLowerCase() ?? '';
    if (id.isEmpty || !isSupported(id) || isRetired(id)) return false;
    return of(id).liveSite.getDanmaku() is! EmptyDanmaku;
  }

  static LiveDanmakuCapability? danmakuCapability(String? platform) {
    final id = platform?.trim().toLowerCase() ?? '';
    if (id.isEmpty || !isSupported(id) || isRetired(id)) return null;
    final Object site = of(id).liveSite;
    return site is LiveDanmakuCapability ? site : null;
  }

  static const String weiboSite = 'weibo';
  static const String niconicoSite = 'niconico';
  static const String allSite = "all";
  static const String bilibiliSite = PlatformIds.bilibili;
  static const String douyuSite = PlatformIds.douyu;
  static const String huyaSite = PlatformIds.huya;
  static const String douyinSite = PlatformIds.douyin;
  static const String kuaishouSite = PlatformIds.kuaishou;
  static const String ccSite = PlatformIds.cc;
  static const String iptvSite = PlatformIds.iptv;
  static const String twitchSite = PlatformIds.twitch;
  static const String soopSite = PlatformIds.soop;
  static const String yySite = PlatformIds.yy;
  static const String acfunSite = PlatformIds.acfun;
  static const String picartoSite = PlatformIds.picarto;
  static const String twitcastingSite = PlatformIds.twitcasting;
  static const String missevanSite = 'missevan';
  static const String inkeSite = 'inke';
  static const String kilakilaSite = 'kilakila';
  static const String xiaohongshuSite = 'xiaohongshu';
  static const String showroomSite = 'showroom';
  static const String chzzkSite = 'chzzk';
  static const String liveMeSite = 'liveme';
  static const String tiktokSite = 'tiktok';
  static const String youtubeSite = 'youtube';
  static const String bigoSite = 'bigo';
  static const String pandaLiveSite = 'pandalive';
  static const String fc2LiveSite = 'fc2live';
  static const String steamBroadcastSite = 'steambroadcast';
  static const String jdLiveSite = 'jdlive';
  static const String kugouLiveSite = 'kugoulive';
  static const String baiduLiveSite = 'baidulive';
  static const String sixRoomSite = 'sixroom';
  static const String lookLiveSite = 'looklive';
  static const String seventeenLiveSite = '17live';

  static const Set<String> supportedSiteIds = {
    weiboSite,
    bilibiliSite,
    douyuSite,
    huyaSite,
    douyinSite,
    kuaishouSite,
    ccSite,
    twitchSite,
    soopSite,
    yySite,
    acfunSite,
    picartoSite,
    twitcastingSite,
    missevanSite,
    inkeSite,
    kilakilaSite,
    showroomSite,
    chzzkSite,
    liveMeSite,
    bigoSite,
    pandaLiveSite,
    fc2LiveSite,
    steamBroadcastSite,
    jdLiveSite,
    kugouLiveSite,
    baiduLiveSite,
    sixRoomSite,
    seventeenLiveSite,
    iptvSite,
  };

  /// Root directory for all platform artwork.
  static const String _assetRoot = 'assets/images';

  /// Logo of the "all platforms" entry that [availableSites] can prepend.
  static const String allLogo = '$_assetRoot/all.png';

  /// Keep all platform logos in one place.
  ///
  /// Every supported platform must resolve to its own asset here; the generic
  /// `logo.png` is only the safety net in [logoForId] for future additions
  /// that have not received artwork yet.
  static const Map<String, String> _logos = {
    bilibiliSite: '$_assetRoot/bilibili_2.png',
    douyuSite: '$_assetRoot/douyu.png',
    huyaSite: '$_assetRoot/huya.png',
    douyinSite: '$_assetRoot/douyin.png',
    kuaishouSite: '$_assetRoot/kuaishou.png',
    ccSite: '$_assetRoot/cc.png',
    iptvSite: '$_assetRoot/iptv.png',
    twitchSite: '$_assetRoot/twitch.png',
    soopSite: '$_assetRoot/soop.png',
    yySite: '$_assetRoot/yy.png',
    acfunSite: '$_assetRoot/acfun.png',
    picartoSite: '$_assetRoot/picarto.png',
    twitcastingSite: '$_assetRoot/twitcasting.png',
    missevanSite: '$_assetRoot/missevan.png',
    inkeSite: '$_assetRoot/inke.png',
    kilakilaSite: '$_assetRoot/kilakila.png',
    xiaohongshuSite: '$_assetRoot/xiaohongshu.png',
    niconicoSite: '$_assetRoot/niconico.png',
    weiboSite: '$_assetRoot/weibo.png',
    showroomSite: '$_assetRoot/showroom.png',
    chzzkSite: '$_assetRoot/chzzk.png',
    pandaLiveSite: '$_assetRoot/panda.png',
    fc2LiveSite: '$_assetRoot/fc2.png',
    steamBroadcastSite: '$_assetRoot/steam.png',
    jdLiveSite: '$_assetRoot/jd.png',
    kugouLiveSite: '$_assetRoot/kugou.png',
    baiduLiveSite: '$_assetRoot/baidu.png',
    lookLiveSite: '$_assetRoot/look.png',
    seventeenLiveSite: '$_assetRoot/17live.png',
    sixRoomSite: '$_assetRoot/sixroom.png',
    youtubeSite: '$_assetRoot/youtube.png',
    bigoSite: '$_assetRoot/bigo.png',
    liveMeSite: '$_assetRoot/liveme.png',
    tiktokSite: '$_assetRoot/tiktok.png',
  };

  /// 某平台在当前系统形态下是否可用。
  ///
  /// IPTV 已从应用中整体隐藏：平台入口、播放页的电视专属控件、设置里的
  /// IPTV 管理入口，以及历史和备份里的 IPTV 内容都不再展示；相关代码保留，
  /// 以后需要恢复时只需重新放开这里的开关。原先仅鸿蒙端关闭，现在所有端统一关闭。
  static bool isSiteAvailableOnPlatform(String siteId, {required bool isOhos}) {
    if (siteId.trim().toLowerCase() == iptvSite) return false;
    return true;
  }

  /// 当前运行环境是否提供 IPTV 平台。
  static bool get supportsIptv => isSiteAvailableOnPlatform(iptvSite, isOhos: PlatformUtils.isOhos);

  /// 首次安装时默认启用的热门平台（按平台栏展示顺序）。
  ///
  /// 其余平台不预置到平台栏，用户可在平台栏的搜索/选择面板「更多平台」中按需启用；
  /// 老用户已保存的 [hotAreasList] 不受影响。
  static const List<String> defaultHotSiteIds = <String>[bilibiliSite, huyaSite, douyuSite, douyinSite, kuaishouSite];

  /// 当前系统形态下首次安装默认启用的平台列表。
  static List<String> get defaultEnabledSiteIds => <String>[
    for (final String id in defaultHotSiteIds)
      if (isSiteAvailableOnPlatform(id, isOhos: PlatformUtils.isOhos) && isSupported(id)) id,
  ];

  /// 内置站点，或已安装的 Angel Live 插件站点。
  static bool isSupported(String id) {
    final String normalized = id.trim().toLowerCase();
    if (normalized == iptvSite && !supportsIptv) return false;
    if (isRetiredAngelPluginId(normalized)) return false;
    return supportedSiteIds.contains(normalized) || AngelPluginCatalog.instance.contains(id);
  }

  /// Platforms removed in 3.2.8 (hard to maintain, niche or no longer usable),
  /// 3.2.11 (Kick: Cloudflare blocks it outside Android/Windows TLS), and the
  /// 2026-12-30 platform health check (LOOK Live's directory API now returns an
  /// empty `itemList`; niconico's room detail/quality steps keep failing) and
  /// the link-only platforms TikTok / Xiaohongshu / YouTube hidden by request.
  /// Saved follows, history and links for them stay readable and are shown as
  /// retired instead of failing as unknown.
  static const Set<String> retiredSiteIds = {
    'looklive',
    'niconico',
    'tiktok',
    'xiaohongshu',
    'youtube',
    'huajiao',
    'openrec',
    'ttinglive',
    'popkontv',
    'shopeelive',
    'vkvideolive',
    'nimotv',
    'dailymotion',
    'rumble',
    'goodgame',
    'taobaolive',
    'kick',
  };

  static bool isRetired(String id) {
    final String normalized = id.trim().toLowerCase();
    return retiredSiteIds.contains(normalized) || isRetiredAngelPluginId(normalized);
  }

  /// Web hosts of the retired platforms, so a shared link can be answered with
  /// "retired" instead of being ignored as unrecognised text.
  static const Set<String> _retiredHosts = {
    'look.163.com',
    'live.nicovideo.jp',
    'nicovideo.jp',
    'stripchat.com',
    'tiktok.com',
    'xiaohongshu.com',
    'xhslink.com',
    'youtube.com',
    'youtu.be',
    'huajiao.com',
    'openrec.tv',
    'flextv.co.kr',
    'ttinglive.com',
    'popkontv.com',
    'goodgame.ru',
    'vkvideo.ru',
    'vkplay.live',
    'dailymotion.com',
    'dai.ly',
    'rumble.com',
    'nimo.tv',
    'shopee.co.id',
    'taobao.com',
    'm.tb.cn',
    'kick.com',
  };

  static bool isRetiredLink(String text) {
    for (final match in RegExp(r'https?://[^\s]+', caseSensitive: false).allMatches(text)) {
      final host = Uri.tryParse(match.group(0)!)?.host.toLowerCase() ?? '';
      if (_retiredHosts.any((h) => host == h || host.endsWith('.$h'))) return true;
    }
    return false;
  }

  static String logoForId(String id) {
    final normalizedId = id.trim().toLowerCase();
    // Retired platforms keep a neutral badge so saved follows still render.
    if (isRetired(normalizedId)) return '$_assetRoot/logo.png';
    final AngelPluginSiteHandle? pluginHandle = AngelPluginCatalog.instance.handleFor(normalizedId);
    if (pluginHandle != null) return pluginHandle.logoAsset;
    if (!supportedSiteIds.contains(normalizedId)) {
      // 插件平台在启动扫描完成前或插件被卸掉时仍可能有存量关注；用品牌
      // 图标兜底，不能因为查不到注册表就让整张关注卡片构建失败。
      if (normalizedId.startsWith('angel_')) {
        return angelPluginBrandIcon(normalizedId) ?? '$_assetRoot/logo.png';
      }
      throw StateError('Unsupported live site: $normalizedId');
    }
    return _logos[normalizedId] ?? '$_assetRoot/logo.png';
  }

  /// Create a single platform adapter.
  ///
  /// Keeping construction in one switch prevents `supportSites`,
  /// `availableSites` and `of` from drifting apart when a new platform
  /// is added, and guarantees every site picks up its logo through
  /// [logoForId] instead of hard-coding asset paths in three places.
  static Site _createSite(String id) {
    final normalizedId = id.trim().toLowerCase();
    return switch (normalizedId) {
      weiboSite => Site(id: weiboSite, name: i18n('site_weibo'), logo: logoForId(weiboSite), liveSite: WeiboSite()),
      niconicoSite => Site(
        id: niconicoSite,
        name: 'niconico',
        logo: logoForId(niconicoSite),
        liveSite: NiconicoSite(readMaster: _resolveNiconicoMaster),
      ),
      bilibiliSite => Site(
        id: bilibiliSite,
        name: i18n("site_bilibili"),
        logo: logoForId(bilibiliSite),
        liveSite: BiliBiliSite(),
      ),
      douyuSite => Site(id: douyuSite, name: i18n("site_douyu"), logo: logoForId(douyuSite), liveSite: DouyuSite()),
      huyaSite => Site(id: huyaSite, name: i18n("site_huya"), logo: logoForId(huyaSite), liveSite: HuyaSite()),
      douyinSite => Site(
        id: douyinSite,
        name: i18n("site_douyin"),
        logo: logoForId(douyinSite),
        liveSite: DouyinSite(),
      ),
      kuaishouSite => Site(
        id: kuaishouSite,
        name: i18n("site_kuaishou"),
        logo: logoForId(kuaishouSite),
        liveSite: KuaishouSite(),
      ),
      ccSite => Site(id: ccSite, name: i18n("site_cc"), logo: logoForId(ccSite), liveSite: CCSite()),
      twitchSite => Site(
        id: twitchSite,
        name: i18n("site_twitch"),
        logo: logoForId(twitchSite),
        liveSite: TwitchSite(),
      ),
      soopSite => Site(id: soopSite, name: i18n("site_soop"), logo: logoForId(soopSite), liveSite: SoopSite()),
      yySite => Site(id: yySite, name: i18n("site_yy"), logo: logoForId(yySite), liveSite: YYSite()),
      acfunSite => Site(id: acfunSite, name: i18n('site_acfun'), logo: logoForId(acfunSite), liveSite: AcfunSite()),
      picartoSite => Site(id: picartoSite, name: 'Picarto', logo: logoForId(picartoSite), liveSite: PicartoSite()),
      twitcastingSite => Site(
        id: twitcastingSite,
        name: 'TwitCasting',
        logo: logoForId(twitcastingSite),
        liveSite: TwitcastingSite(),
      ),
      missevanSite => Site(
        id: missevanSite,
        name: i18n('site_missevan'),
        logo: logoForId(missevanSite),
        liveSite: MissevanSite(),
      ),
      iptvSite => Site(id: iptvSite, name: i18n("site_iptv"), logo: logoForId(iptvSite), liveSite: IptvSite()),
      inkeSite => Site(id: inkeSite, name: i18n('site_inke'), logo: logoForId(inkeSite), liveSite: InkeSite()),
      kilakilaSite => Site(
        id: kilakilaSite,
        name: i18n('site_kilakila'),
        logo: logoForId(kilakilaSite),
        liveSite: KilakilaSite(),
      ),
      xiaohongshuSite => Site(
        id: xiaohongshuSite,
        name: i18n('site_xiaohongshu'),
        logo: logoForId(xiaohongshuSite),
        liveSite: XiaohongshuSite(),
      ),
      showroomSite => Site(
        id: showroomSite,
        name: i18n('site_showroom'),
        logo: logoForId(showroomSite),
        liveSite: ShowroomSite(),
      ),
      chzzkSite => Site(id: chzzkSite, name: i18n('site_chzzk'), logo: logoForId(chzzkSite), liveSite: ChzzkSite()),
      liveMeSite => Site(
        id: liveMeSite,
        name: i18n('site_liveme'),
        logo: logoForId(liveMeSite),
        liveSite: LiveMeSite(),
      ),
      tiktokSite => Site(
        id: tiktokSite,
        name: i18n('site_tiktok'),
        logo: logoForId(tiktokSite),
        liveSite: TikTokSite(),
      ),
      youtubeSite => Site(
        id: youtubeSite,
        name: i18n('site_youtube'),
        logo: logoForId(youtubeSite),
        liveSite: YouTubeSite(),
      ),
      bigoSite => Site(id: bigoSite, name: i18n('site_bigo'), logo: logoForId(bigoSite), liveSite: BigoSite()),
      pandaLiveSite => Site(
        id: pandaLiveSite,
        name: i18n('site_pandalive'),
        logo: logoForId(pandaLiveSite),
        liveSite: PandaLiveSite(),
      ),
      fc2LiveSite => Site(
        id: fc2LiveSite,
        name: i18n('site_fc2live'),
        logo: logoForId(fc2LiveSite),
        liveSite: Fc2Site(),
      ),
      steamBroadcastSite => Site(
        id: steamBroadcastSite,
        name: i18n('site_steambroadcast'),
        logo: logoForId(steamBroadcastSite),
        liveSite: SteamBroadcastSite(),
      ),
      jdLiveSite => Site(
        id: jdLiveSite,
        name: i18n('site_jdlive'),
        logo: logoForId(jdLiveSite),
        liveSite: JdLiveSite(),
      ),
      kugouLiveSite => Site(
        id: kugouLiveSite,
        name: i18n('site_kugoulive'),
        logo: logoForId(kugouLiveSite),
        liveSite: KugouLiveSite(),
      ),
      baiduLiveSite => Site(
        id: baiduLiveSite,
        name: i18n('site_baidulive'),
        logo: logoForId(baiduLiveSite),
        liveSite: BaiduLiveSite(),
      ),
      sixRoomSite => Site(
        id: sixRoomSite,
        name: i18n('site_sixroom'),
        logo: logoForId(sixRoomSite),
        liveSite: SixRoomSite(),
      ),
      lookLiveSite => Site(
        id: lookLiveSite,
        name: i18n('site_looklive'),
        logo: logoForId(lookLiveSite),
        liveSite: LookLiveSite(),
      ),
      seventeenLiveSite => Site(
        id: seventeenLiveSite,
        name: i18n('site_17live'),
        logo: logoForId(seventeenLiveSite),
        liveSite: SeventeenLiveSite(),
      ),
      _ => throw StateError('Unsupported live site: $normalizedId'),
    };
  }

  /// Build the complete supported-site list.
  ///
  /// The list is cached because platform adapters can contain session,
  /// authentication or request-related state. Recreating them every time
  /// `supportSites` is accessed would unnecessarily discard that state.
  static final List<Site> _supportedSites = List<Site>.unmodifiable([
    for (final id in [
      bilibiliSite,
      douyuSite,
      huyaSite,
      douyinSite,
      kuaishouSite,
      ccSite,
      twitchSite,
      soopSite,
      yySite,
      acfunSite,
      picartoSite,
      twitcastingSite,
      missevanSite,
      inkeSite,
      kilakilaSite,
      weiboSite,
      showroomSite,
      chzzkSite,
      liveMeSite,
      bigoSite,
      pandaLiveSite,
      fc2LiveSite,
      steamBroadcastSite,
      jdLiveSite,
      kugouLiveSite,
      baiduLiveSite,
      sixRoomSite,
      seventeenLiveSite,
      iptvSite,
    ])
      if (isSiteAvailableOnPlatform(id, isOhos: PlatformUtils.isOhos)) _createSite(id),
  ]);

  /// Built-in sites plus enabled plugin sites. Plugin registrations are dynamic,
  /// so they cannot be cached in [_supportedSites].
  ///
  /// Angel 插件平台只在「Angel 插件」入口解锁后才会进入可选平台集合，未解锁
  /// 时平台显示、首选直播平台、首页页签与关注列表都看不到它们。
  static List<Site> get supportSites => <Site>[
    ..._supportedSites,
    if (isAngelPluginOptionVisible())
      for (final AngelPluginSiteHandle handle in AngelPluginCatalog.instance.handles)
        if (handle.enabled)
          Site(id: handle.siteId, name: handle.displayName, logo: handle.logoAsset, liveSite: handle.liveSite),
  ];

  static Site of(String id) {
    final normalizedId = id.trim().toLowerCase();
    final AngelPluginSiteHandle? pluginHandle = AngelPluginCatalog.instance.handleFor(normalizedId);
    if (pluginHandle != null) {
      return Site(
        id: pluginHandle.siteId,
        name: pluginHandle.displayName,
        logo: pluginHandle.logoAsset,
        liveSite: pluginHandle.liveSite,
      );
    }
    // Do not construct every platform adapter for a single lookup. Favourite
    // verification performs this operation for every saved room; the previous
    // list scan allocated nine adapters per card and also discarded platform
    // session caches immediately afterwards. Reusing the cached adapter keeps
    // both allocations and platform session state intact.
    for (final site in _supportedSites) {
      if (site.id == normalizedId) return site;
    }
    return _createSite(normalizedId);
  }

  List<Site> availableSites({bool containsAll = false}) {
    final List<String> savedIds = FavoriteRoomController.to.hotAreasList.v;
    final supportedById = {for (final site in supportSites) site.id: site};
    final List<Site> result = [];
    final seen = <String>{};
    for (String rawId in savedIds) {
      final id = rawId.trim().toLowerCase();
      if (!seen.add(id)) continue;
      final match = supportedById[id];
      if (match != null) {
        result.add(match);
      }
    }
    if (containsAll) {
      result.insert(0, Site(id: allSite, name: i18n("site_all"), logo: allLogo, liveSite: LiveSite()));
    }
    return result;
  }
}

/// 是否为 Angel 插件平台（站点 id 统一以 `angel_` 开头）。
bool isAngelPluginPlatformId(String? platformId) => (platformId ?? '').trim().toLowerCase().startsWith('angel_');

/// 「Angel 插件」入口是否已解锁；未注册设置控制器时按未解锁处理，默认隐藏。
bool isAngelPluginOptionVisible() {
  if (Get.isRegistered<AppSettingsController>()) {
    return Get.find<AppSettingsController>().angelPluginOptionVisible.value;
  }
  return false;
}

/// 平台显示名。
///
/// 内置平台查翻译；Angel 插件平台的 id 是 `angel_<pluginId>`，没有翻译键，
/// 直接用插件 manifest 里的名字，避免界面把内部 id（`site_angel_xiaoxinxin`）
/// 当标题画出来。
String platformDisplayName(String platformId) {
  final String normalizedId = platformId.trim().toLowerCase();
  final AngelPluginSiteHandle? handle = AngelPluginCatalog.instance.handleFor(normalizedId);
  final String pluginName = handle?.displayName.trim() ?? '';
  if (pluginName.isNotEmpty) {
    return pluginName;
  }
  final String? brandName = angelPluginBrandName(normalizedId);
  if (brandName != null) {
    return brandName;
  }
  return i18nOr('site_$normalizedId', normalizedId);
}

class Site {
  final String id;
  final String _fallbackName;
  final String logo;
  final LiveSite liveSite;

  Site({required this.id, required this.liveSite, required this.logo, required String name}) : _fallbackName = name;

  /// Resolve registry labels when they are painted instead of freezing the
  /// locale that happened to be active when an adapter was constructed.
  /// Popular and search controllers deliberately retain their [Site]
  /// instances so pagination/session state stays stable; the label must still
  /// follow an in-app language change without rebuilding those adapters.
  String get name {
    final normalizedId = id.trim().toLowerCase();
    if (normalizedId != Sites.allSite && !Sites.isSupported(normalizedId)) return _fallbackName;
    return i18nOr('site_$normalizedId', _fallbackName);
  }
}
