import 'dart:async';
import 'dart:io';

import 'package:livepool/core/index.dart';
import 'package:livepool/core/network/http_client.dart';
import 'package:livepool/core/network/local_socks5_player_proxy.dart';
import 'package:livepool/core/network/proxy_routing.dart' as proxy_routing;
import 'package:livepool/core/platform/local_network_access.dart';

class ProxySettingsController extends GetxController {
  static const int defaultProxyPort = proxy_routing.defaultProxyPort;

  final RxBool enableProxy = hiveBool('enableProxy', false);
  final RxString proxyHost = hiveString('proxyHost', '');
  final RxInt proxyPort = hiveInt('proxyPort', defaultProxyPort);
  final RxString proxyProtocol = hiveString('proxyProtocol', 'http');
  final RxString proxyUsername = hiveString('proxyUsername', '');
  final RxString proxyPassword = hiveString('proxyPassword', '');

  // app proxy settings
  final RxBool enableAppProxy = hiveBool('enableAppProxy', false);
  final RxString appProxyHost = hiveString('appProxyHost', '');
  final RxInt appProxyPort = hiveInt('appProxyPort', defaultProxyPort);
  final RxString appProxyProtocol = hiveString('appProxyProtocol', 'http');
  final RxString appProxyUsername = hiveString('appProxyUsername', '');
  final RxString appProxyPassword = hiveString('appProxyPassword', '');

  // third-party plugin proxy settings：只控制 AngelLive 插件请求的出口，
  // 主机和端口沿用应用代理（同一台本机代理）。
  final RxBool enableAngelProxy = hiveBool('enableAngelProxy', false);

  @override
  void onInit() {
    super.onInit();

    final normalizedAppHost = proxy_routing.normalizeProxyHost(appProxyHost.v);
    if (normalizedAppHost != appProxyHost.v) appProxyHost.v = normalizedAppHost;
    final normalizedAppPort = proxy_routing.normalizeStoredProxyPort(appProxyPort.v);
    if (normalizedAppPort != appProxyPort.v) appProxyPort.v = normalizedAppPort;
    final normalizedPlayerHost = proxy_routing.normalizeProxyHost(proxyHost.v);
    if (normalizedPlayerHost != proxyHost.v) proxyHost.v = normalizedPlayerHost;
    final normalizedPlayerPort = proxy_routing.normalizeStoredProxyPort(proxyPort.v);
    if (normalizedPlayerPort != proxyPort.v) proxyPort.v = normalizedPlayerPort;

    ever<bool>(enableAppProxy, (_) => _refreshDioConnections());
    ever<String>(appProxyHost, (_) => _refreshDioConnections());
    ever<int>(appProxyPort, (_) => _refreshDioConnections());
    ever<String>(appProxyProtocol, (_) => _refreshDioConnections());
    ever<String>(appProxyUsername, (_) => _refreshDioConnections());
    ever<String>(appProxyPassword, (_) => _refreshDioConnections());
    ever<bool>(enableAngelProxy, (_) => _refreshDioConnections());
    ever<bool>(enableProxy, (_) => _syncPlayerSocksBridge());
    ever<String>(proxyHost, (_) => _syncPlayerSocksBridge());
    ever<int>(proxyPort, (_) => _syncPlayerSocksBridge());
    ever<String>(proxyProtocol, (_) => _syncPlayerSocksBridge());
    ever<String>(proxyUsername, (_) => _syncPlayerSocksBridge());
    ever<String>(proxyPassword, (_) => _syncPlayerSocksBridge());
    _syncPlayerSocksBridge();

    // Hosts are saved per keystroke; ask for local-network access once the
    // user has stopped typing, and at start-up for an existing LAN proxy.
    // The permission exists only on Android; other platforms get no timers.
    if (Platform.isAndroid) {
      const settle = Duration(seconds: 1);
      debounce<bool>(enableProxy, (_) => _ensureLocalNetworkAccess(), time: settle);
      debounce<String>(proxyHost, (_) => _ensureLocalNetworkAccess(), time: settle);
      debounce<bool>(enableAppProxy, (_) => _ensureLocalNetworkAccess(), time: settle);
      debounce<String>(appProxyHost, (_) => _ensureLocalNetworkAccess(), time: settle);
      debounce<bool>(enableAngelProxy, (_) => _ensureLocalNetworkAccess(), time: settle);
      Future<void>.delayed(const Duration(seconds: 2), _ensureLocalNetworkAccess);
    }
  }

  Future<void> _ensureLocalNetworkAccess() {
    if (isClosed) return Future<void>.value();
    return LocalNetworkAccess.ensureForProxies([
      (enabled: enableAppProxy.v, host: appProxyHost.v),
      // 插件代理没有自己的地址：沿用应用代理的主机，开关独立。
      (enabled: enableAngelProxy.v, host: appProxyHost.v),
      (enabled: enableProxy.v, host: proxyHost.v),
    ]);
  }

  proxy_routing.ProxyConfig get appProxyConfig => proxy_routing.ProxyConfig(
    enabled: enableAppProxy.v,
    protocol: proxy_routing.parseProxyProtocol(appProxyProtocol.v),
    host: appProxyHost.v,
    port: appProxyPort.v,
    username: appProxyUsername.v,
    password: appProxyPassword.v,
  );

  proxy_routing.ProxyConfig get pluginProxyConfig => proxy_routing.ProxyConfig(
    enabled: enableAngelProxy.v || enableAppProxy.v,
    protocol: proxy_routing.parseProxyProtocol(appProxyProtocol.v),
    host: appProxyHost.v,
    port: appProxyPort.v,
    username: appProxyUsername.v,
    password: appProxyPassword.v,
  );

  proxy_routing.ProxyConfig get playerProxyConfig => proxy_routing.ProxyConfig(
    enabled: enableProxy.v,
    protocol: proxy_routing.parseProxyProtocol(proxyProtocol.v),
    host: proxyHost.v,
    port: proxyPort.v,
    username: proxyUsername.v,
    password: proxyPassword.v,
  );

  void _syncPlayerSocksBridge() {
    unawaited(LocalSocks5PlayerProxy.instance.configure(playerProxyConfig));
  }

  void _refreshDioConnections() {
    try {
      HttpClient.instance.rebuildDio();
    } catch (_) {}
  }

  Map<String, dynamic> toJson() {
    return {
      'enableProxy': enableProxy.v,
      'proxyHost': proxy_routing.normalizeProxyHost(proxyHost.v),
      'proxyPort': proxy_routing.normalizeStoredProxyPort(proxyPort.v),
      'proxyProtocol': proxy_routing.encodeProxyProtocol(proxy_routing.parseProxyProtocol(proxyProtocol.v)),
      'proxyUsername': proxyUsername.v,
      'proxyPassword': proxyPassword.v,
      'enableAppProxy': enableAppProxy.v,
      'appProxyHost': proxy_routing.normalizeProxyHost(appProxyHost.v),
      'appProxyPort': proxy_routing.normalizeStoredProxyPort(appProxyPort.v),
      'appProxyProtocol': proxy_routing.encodeProxyProtocol(proxy_routing.parseProxyProtocol(appProxyProtocol.v)),
      'appProxyUsername': appProxyUsername.v,
      'appProxyPassword': appProxyPassword.v,
      'enableAngelProxy': enableAngelProxy.v,
    };
  }

  /// Parse the complete section without notifying observers or persisting values.
  static Map<String, dynamic> parseConfig(Map<String, dynamic> json) {
    return {
      'enableProxy': (json['enableProxy'] ?? false) as bool,
      'proxyHost': proxy_routing.normalizeProxyHost((json['proxyHost'] ?? '') as String),
      'proxyPort': proxy_routing.normalizeStoredProxyPort((json['proxyPort'] ?? defaultProxyPort) as int),
      'proxyProtocol': proxy_routing.encodeProxyProtocol(
        proxy_routing.parseProxyProtocol((json['proxyProtocol'] ?? 'http').toString()),
      ),
      'proxyUsername': (json['proxyUsername'] ?? '').toString(),
      'proxyPassword': (json['proxyPassword'] ?? '').toString(),
      'enableAppProxy': (json['enableAppProxy'] ?? false) as bool,
      'appProxyHost': proxy_routing.normalizeProxyHost((json['appProxyHost'] ?? '') as String),
      'appProxyPort': proxy_routing.normalizeStoredProxyPort((json['appProxyPort'] ?? defaultProxyPort) as int),
      'appProxyProtocol': proxy_routing.encodeProxyProtocol(
        proxy_routing.parseProxyProtocol((json['appProxyProtocol'] ?? 'http').toString()),
      ),
      'appProxyUsername': (json['appProxyUsername'] ?? '').toString(),
      'appProxyPassword': (json['appProxyPassword'] ?? '').toString(),
      // 旧备份里没有这一项：默认关闭，插件请求保持直连。
      'enableAngelProxy': (json['enableAngelProxy'] ?? false) as bool,
    };
  }

  void fromJson(Map<String, dynamic> json) {
    final parsed = parseConfig(json);
    enableProxy.v = parsed['enableProxy'];
    proxyHost.v = parsed['proxyHost'];
    proxyPort.v = parsed['proxyPort'];
    proxyProtocol.v = parsed['proxyProtocol'];
    proxyUsername.v = parsed['proxyUsername'];
    proxyPassword.v = parsed['proxyPassword'];
    enableAppProxy.v = parsed['enableAppProxy'];
    appProxyHost.v = parsed['appProxyHost'];
    appProxyPort.v = parsed['appProxyPort'];
    appProxyProtocol.v = parsed['appProxyProtocol'];
    appProxyUsername.v = parsed['appProxyUsername'];
    appProxyPassword.v = parsed['appProxyPassword'];
    enableAngelProxy.v = parsed['enableAngelProxy'];
  }

  static Map<String, dynamic> extractConfig(Map<String, dynamic>? rootConfig) {
    final proxy = rootConfig?['proxy'] as Map<String, dynamic>? ?? {};
    return {
      'enableProxy': proxy['enableProxy'] ?? false,
      'proxyHost': proxy_routing.normalizeProxyHost((proxy['proxyHost'] ?? '') as String),
      'proxyPort': proxy_routing.normalizeStoredProxyPort((proxy['proxyPort'] ?? defaultProxyPort) as int),
      'proxyProtocol': proxy_routing.encodeProxyProtocol(
        proxy_routing.parseProxyProtocol((proxy['proxyProtocol'] ?? 'http').toString()),
      ),
      'proxyUsername': (proxy['proxyUsername'] ?? '').toString(),
      'proxyPassword': (proxy['proxyPassword'] ?? '').toString(),
      'enableAppProxy': proxy['enableAppProxy'] ?? false,
      'appProxyHost': proxy_routing.normalizeProxyHost((proxy['appProxyHost'] ?? '') as String),
      'appProxyPort': proxy_routing.normalizeStoredProxyPort((proxy['appProxyPort'] ?? defaultProxyPort) as int),
      'appProxyProtocol': proxy_routing.encodeProxyProtocol(
        proxy_routing.parseProxyProtocol((proxy['appProxyProtocol'] ?? 'http').toString()),
      ),
      'appProxyUsername': (proxy['appProxyUsername'] ?? '').toString(),
      'appProxyPassword': (proxy['appProxyPassword'] ?? '').toString(),
      'enableAngelProxy': proxy['enableAngelProxy'] ?? false,
    };
  }

  static Map<String, dynamic> mergeConfig(Map<String, dynamic> rootConfig, Map<String, dynamic> updateFields) {
    final proxy = Map<String, dynamic>.from(rootConfig['proxy'] ?? {});
    updateFields.forEach((k, v) => proxy[k] = v);
    rootConfig['proxy'] = proxy;
    return rootConfig;
  }
}
