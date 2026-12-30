import 'package:livepool/core/config/settings_service.dart';
import 'package:livepool/core/network/local_socks5_player_proxy.dart';
import 'package:livepool/core/network/proxy_routing.dart';
import 'package:livepool/core/platform/windows_system_proxy.dart';

const List<String> proxyDirectHostSuffixes = ['steamcontent.com'];

bool playsDirectBehindProxy(Uri uri) {
  final host = uri.host.toLowerCase();
  return proxyDirectHostSuffixes.any((suffix) => host == suffix || host.endsWith('.$suffix'));
}

/// Media transport settings, deliberately independent of the application/API
/// proxy used by recording's existing HTTP relay.
class PlaybackProxyPolicy {
  const PlaybackProxyPolicy._();

  static ProxyConfig currentConfig() {
    try {
      return SettingsService.to.proxy.playerProxyConfig;
    } catch (_) {
      return currentPlayerProxyConfig();
    }
  }

  static String currentDirective() {
    try {
      final directive = buildProxyDirectiveFromConfig(currentConfig());
      if (directive != 'DIRECT') return directive;
      return WindowsSystemProxy.directive();
    } catch (_) {
      return 'DIRECT';
    }
  }

  static String nativeUrl(String directive, {required bool privateInput}) {
    if (privateInput || !directive.startsWith('PROXY ')) return '';
    return 'http://${directive.substring(6)}';
  }

  static String currentNativeUrl({required bool privateInput}) {
    if (privateInput) return '';
    final config = currentConfig();
    if (config.usable) {
      if (config.isSocks5) {
        return LocalSocks5PlayerProxy.instance.url;
      }
      return buildProxyUrlFromConfig(config);
    }
    return nativeUrl(currentDirective(), privateInput: false);
  }
}
