import 'package:flutter/foundation.dart';

import 'package:livepool/core/config/cookie_settings_controller.dart';
import 'package:livepool/core/storage/hive_rx.dart';
import 'package:livepool/plugins/angel/install/plugin_credentials.dart';
import 'package:livepool/plugins/angel/site/plugin_site_catalog.dart';

/// 把 livepool 里已经登录的平台 Cookie 交给 Angel 插件。
///
/// 两条路都要用：
/// - `Host.http.request` 带 `authMode: platform_cookie` 时，宿主按请求里的
///   `platformId` 找 Cookie 头；
/// - 插件在普通函数里同步调 `Host.session.getCookieHeader(platformId)`，所以
///   每次调用前把整张表注入 JS（`__lpSetSession`）。
///
/// 键同时给插件 id 和 livepool 的内置 id，插件里两种写法都有（`ks` 与
/// `kuaishou`、`cc` 与 `cc`）。
abstract final class AngelCookieBridge {
  /// 读取当前 Cookie 快照。控制器还没注册（启动早期、测试环境）时返回空表。
  static Map<String, String> snapshot() {
    try {
      final CookieSettingsController cookies = CookieSettingsController.to;
      final Map<String, String> bySite = <String, String>{
        'bilibili': cookies.bilibiliCookie.v.trim(),
        'douyu': cookies.douyuCookie.v.trim(),
        'huya': cookies.huyaCookie.v.trim(),
        'douyin': cookies.douyinCookie.v.trim(),
        'kuaishou': cookies.kuaishouCookie.v.trim(),
        'ks': cookies.kuaishouCookie.v.trim(),
        'yy': cookies.yyCookie.v.trim(),
        'soop': cookies.soopCookie.v.trim(),
        'twitch': cookies.twitchCookie.v.trim(),
        'bigo': cookies.bigoCookie.v.trim(),
      };
      // 插件自己登录过的 Cookie 优先：同名平台（bilibili/douyu）在插件里
      // 可能是另一个账号，用户刚在插件登录页登录过就以它为准；没登录过才回退
      // 到内置平台的登录态。
      for (final AngelPluginSiteHandle handle in AngelPluginCatalog.instance.handles) {
        final String pluginCookie = AngelPluginCredentialStore.cookieFor(handle.plugin.pluginId);
        if (pluginCookie.isNotEmpty) {
          bySite[handle.plugin.pluginId] = pluginCookie;
        }
      }
      // 空串不要占位：插件据此判断「有没有登录态」，空串和缺键对它一样。
      bySite.removeWhere((String key, String value) => value.isEmpty);
      return bySite;
    } on Object catch (error) {
      debugPrint('Angel Cookie 读取失败（按未登录处理）: $error');
      return const <String, String>{};
    }
  }
}
