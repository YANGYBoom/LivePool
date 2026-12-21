import 'package:livepool/core/network/cookie_sanitizer.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';

/// 插件自己的登录 Cookie。
///
/// 内置平台的登录态存在 [CookieSettingsController] 里（按平台一组 Rx），插件
/// 的数量是运行期才知道的，所以单独按 `angelCookie_<pluginId>` 存一份，格式和
/// 内置一致：整串 Cookie 头，用 `;` 分隔。
abstract final class AngelPluginCredentialStore {
  static String _key(String pluginId) => 'angelCookie_${pluginId.trim().toLowerCase()}';

  static String cookieFor(String pluginId) {
    try {
      final String raw = HivePrefUtil.getString(_key(pluginId))?.trim() ?? '';
      return normalizeAccountCookie(raw).trim();
    } on Object {
      // 启动早期 / 测试环境里 Hive 还没打开，按未登录处理。
      return '';
    }
  }

  static Future<void> save(String pluginId, String cookieHeader) async {
    final String normalized = normalizeAccountCookie(cookieHeader).trim();
    if (normalized.isEmpty) {
      return;
    }
    await HivePrefUtil.setString(_key(pluginId), normalized);
  }

  static Future<void> clear(String pluginId) async {
    await HivePrefUtil.remove(_key(pluginId));
  }
}
