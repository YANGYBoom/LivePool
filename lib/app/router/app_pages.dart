import 'package:livepool/app/router/page_bindings.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/features/home/home_page.dart';
import 'package:livepool/domains/iptv/presentation/iptv_page.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/features/about/about_page.dart';
import 'package:livepool/domains/live/presentation/areas/areas_page.dart';
import 'package:livepool/domains/live/presentation/search/search_page.dart';
import 'package:livepool/features/backup/backup_page.dart';
import 'package:livepool/features/version/version_page.dart';
import 'package:livepool/features/web_dav/web_dav_page.dart';
import 'package:livepool/features/toolbox/toolbox_page.dart';
import 'package:livepool/domains/live/presentation/source_check/source_check_page.dart';
import 'package:livepool/domains/account/presentation/account/account_page.dart';
import 'package:livepool/domains/live/presentation/popular/popular_page.dart';
import 'package:livepool/domains/live/presentation/history/history_page.dart';
import 'package:livepool/features/about/version_history.dart';
import 'package:livepool/domains/live/presentation/search/web_search_page.dart';
import 'package:livepool/features/browser/browser_page.dart';
import 'package:livepool/domains/live/presentation/favorite/favorite_page.dart';
import 'package:livepool/features/settings/settings_page.dart';
import 'package:livepool/plugins/angel/presentation/angel_plugin_page.dart';
import 'package:livepool/domains/live/presentation/tags/tag_management_page.dart';
import 'package:livepool/domains/live/presentation/hot_areas/hot_areas_page.dart';
import 'package:livepool/domains/live/presentation/shield/danmu_shield_page.dart';
import 'package:livepool/domains/live/presentation/multiview/multiview_page.dart';
import 'package:livepool/domains/account/presentation/account/yy/yy_cookie_page.dart';
import 'package:livepool/domains/account/presentation/account/bigo/bigo_cookie_page.dart';
import 'package:livepool/domains/live/presentation/areas/favorite_areas_page.dart';
import 'package:livepool/domains/live/presentation/area_rooms/area_rooms_page.dart';
import 'package:livepool/domains/account/presentation/account/soop/soop_cookie_page.dart';
import 'package:livepool/domains/account/presentation/account/huya/huya_cookie_page.dart';
import 'package:livepool/domains/recorder/presentation/pages/recorder/recorder_page.dart';
import 'package:livepool/domains/account/presentation/account/bilibili/qr_login_page.dart';
import 'package:livepool/domains/live/presentation/playback/pages/live_play_page.dart';
import 'package:livepool/domains/account/presentation/account/douyu/douyu_cookie_page.dart';
import 'package:livepool/domains/account/presentation/account/bilibili/bilibili_bindings.dart';
import 'package:livepool/domains/account/presentation/account/bilibili/web_login_page.dart';
import 'package:livepool/features/remote_receiver/remote_sync_page.dart';
import 'package:livepool/domains/account/presentation/account/twitch/twitch_cookie_page.dart';
import 'package:livepool/domains/account/presentation/account/douyin/douyin_cookie_page.dart';
import 'package:livepool/domains/account/presentation/account/kuaishou/kuaishou_cookie_page.dart';
import 'package:livepool/domains/recorder/presentation/pages/record_settings/record_settings_page.dart';
import 'package:livepool/domains/recorder/presentation/pages/local_player/local_video_player_page.dart';

// auth

class AppPages {
  AppPages._();

  static Widget Function() _smoothPage(Widget Function() builder) {
    return () => LivePoolRouteScrollScope(child: builder());
  }

  static final routes = [
    GetPage(name: RoutePath.kInitial, page: HomePage.new, participatesInRootNavigator: true, preventDuplicates: true),
    GetPage(name: RoutePath.kFavorite, page: _smoothPage(FavoritePage.new)),
    GetPage(name: RoutePath.kPopular, page: _smoothPage(PopularPage.new)),
    GetPage(name: RoutePath.kAreas, page: _smoothPage(AreasPage.new)),
    GetPage(name: RoutePath.kSettings, page: _smoothPage(SettingsPage.new), bindings: [SettingsBinding()]),
    GetPage(name: RoutePath.kHistory, page: _smoothPage(HistoryPage.new)),
    GetPage(name: RoutePath.kSearch, page: _smoothPage(SearchPage.new), bindings: [SearchBinding()]),
    GetPage(name: RoutePath.kBackup, page: _smoothPage(BackupPage.new)),
    if (Sites.supportsIptv) GetPage(name: RoutePath.kIptv, page: _smoothPage(IptvPage.new)),
    GetPage(name: RoutePath.kAbout, page: _smoothPage(AboutPage.new)),
    GetPage(
      name: RoutePath.kAreaRooms,
      page: _smoothPage(() => AreasRoomPage(site: Get.arguments[0], subCategory: Get.arguments[1])),
      bindings: [AreaRoomsBinding()],
    ),
    GetPage(
      name: RoutePath.kLivePlay,
      page: () => LivePlayPage(),
      preventDuplicates: false,
      bindings: [LivePlayBinding()],
    ),
    GetPage(
      name: RoutePath.kMultiview,
      page: () => const MultiviewPage(),
      preventDuplicates: false,
      bindings: [MultiviewBinding()],
    ),
    GetPage(
      name: RoutePath.kSettingsAccount,
      page: _smoothPage(() => const AccountPage()),
      bindings: [AccountBinding()],
    ),
    GetPage(
      name: RoutePath.kBiliBiliWebLogin,
      page: _smoothPage(() => const BiliBiliWebLoginPage()),
      bindings: [BilibiliWebLoginBinding()],
    ),
    GetPage(
      name: RoutePath.kBiliBiliQRLogin,
      page: _smoothPage(() => const BiliBiliQRLoginPage()),
      bindings: [BilibiliQrLoginBinding()],
    ),
    GetPage(
      name: RoutePath.kSettingsDanmuShield,
      page: _smoothPage(() => const DanmuShieldPage()),
      bindings: [DanmuShieldBinding()],
    ),
    GetPage(
      name: RoutePath.kSettingsHotAreas,
      page: _smoothPage(() => const HotAreasPage()),
      bindings: [HotAreasBinding()],
    ),

    GetPage(name: RoutePath.kAngelPlugins, page: _smoothPage(() => const AngelPluginPage())),

    GetPage(name: RoutePath.kVersionHistory, page: _smoothPage(() => const VersionHistoryPage())),

    GetPage(name: RoutePath.kToolbox, page: _smoothPage(() => const ToolBoxPage()), bindings: [ToolBoxBinding()]),

    GetPage(
      name: RoutePath.kSourceCheck,
      page: _smoothPage(() => const SourceCheckPage()),
      bindings: [SourceCheckBinding()],
    ),

    GetPage(
      name: RoutePath.kFavoriteAreas,
      page: _smoothPage(() => const FavoriteAreasPage()),
      bindings: [FavoriteAreasBinding()],
    ),

    GetPage(
      name: RoutePath.kHuyaCookie,
      page: _smoothPage(() => const HuyaCookiePage()),
      bindings: [HuyaCookieBinding()],
    ),

    GetPage(
      name: RoutePath.kDouyuAccountCookie,
      page: _smoothPage(() => const DouyuCookiePage()),
      bindings: [DouyuCookieBinding()],
    ),

    GetPage(
      name: RoutePath.kDouyinCookie,
      page: _smoothPage(() => const DouyinCookiePage()),
      bindings: [DouyinCookieBinding()],
    ),

    // Preserve the historical misnamed deep link while all in-app navigation
    // uses the canonical Douyin path above.
    GetPage(
      name: RoutePath.kDouyuCookie,
      page: _smoothPage(() => const DouyinCookiePage()),
      bindings: [DouyinCookieBinding()],
    ),

    GetPage(
      name: RoutePath.kTwitchCookie,
      page: _smoothPage(() => const TwitchCookiePage()),
      bindings: [TwitchCookieBinding()],
    ),
    GetPage(name: RoutePath.kYyCookie, page: _smoothPage(() => const YyCookiePage()), bindings: [YyCookieBinding()]),
    GetPage(
      name: RoutePath.kBigoCookie,
      page: _smoothPage(() => const BigoCookiePage()),
      bindings: [BigoCookieBinding()],
    ),

    GetPage(name: RoutePath.kSoop, page: _smoothPage(() => const SoopCookiePage()), bindings: [SoopCookieBinding()]),

    GetPage(
      name: RoutePath.kKuaishouCookie,
      page: _smoothPage(() => const KuaishouCookiePage()),
      bindings: [KuaishouCookieBinding()],
    ),

    GetPage(name: RoutePath.kWebDavPage, page: _smoothPage(WebDavPage.new), bindings: [WebDavBinding()]),

    // 启动页已移除：原生启动层（ArkTS LaunchOverlay：app 图标 + 「LivePool」）
    // 在 Index 页盖住 Flutter 出首帧前的白底，首帧回调后再淡出。
    // 因此冷启动直接进 Home，不再有 Flutter 画的「欢迎使用」动画。
    // VersionPage
    GetPage(name: RoutePath.kVersionPage, page: _smoothPage(() => const VersionPage()), bindings: [VersionBinding()]),
    GetPage(name: RoutePath.kRecordPage, page: _smoothPage(() => const RecorderPage()), bindings: [RecorderBinding()]),
    GetPage(
      name: RoutePath.kRecordSettings,
      page: _smoothPage(() => const RecordSettingsPage()),
      bindings: [RecordSettingsBinding()],
    ),
    GetPage(
      name: RoutePath.kLocalVideoPlayer,
      page: _smoothPage(() => const LocalVideoPlayerPage()),
      bindings: [LocalVideoPlayerBinding()],
    ),
    GetPage(name: RoutePath.kWebSearch, page: _smoothPage(() => const WebSearchPage()), bindings: [WebSearchBinding()]),
    GetPage(
      name: RoutePath.kWebview,
      page: _smoothPage(() => BrowserPage(initialAddress: Get.arguments is String ? Get.arguments as String : null)),
    ),

    GetPage(
      name: RoutePath.kSettingsTags,
      page: _smoothPage(() => const TagManagementPage()),
      bindings: [TagManagementBinding()],
    ),
    GetPage(
      name: RoutePath.kRemoteSync,
      page: _smoothPage(() => const RemoteSyncPage()),
      bindings: [RemoteSyncBinding()],
    ),
  ];
}
