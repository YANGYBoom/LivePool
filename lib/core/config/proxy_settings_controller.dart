import 'dart:io';

import 'package:livepool/core/index.dart';
import 'package:livepool/core/network/http_client.dart';
import 'package:livepool/core/network/proxy_routing.dart' as proxy_routing;
import 'package:livepool/core/platform/local_network_access.dart';

class ProxySettingsController extends GetxController {
  static const int defaultProxyPort = proxy_routing.defaultProxyPort;

  final RxBool enableProxy = hiveBool('enableProxy', false);
  final RxString proxyHost = hiveString('proxyHost', '');
  final RxInt proxyPort = hiveInt('proxyPort', defaultProxyPort);

  // app proxy settings
  final RxBool enableAppProxy = hiveBool('enableAppProxy', false);
  final RxString appProxyHost = hiveString('appProxyHost', '');
  final RxInt appProxyPort = hiveInt('appProxyPort', defaultProxyPort);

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
    ever<bool>(enableAngelProxy, (_) => _refreshDioConnections());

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
      'enableAppProxy': enableAppProxy.v,
      'appProxyHost': proxy_routing.normalizeProxyHost(appProxyHost.v),
      'appProxyPort': proxy_routing.normalizeStoredProxyPort(appProxyPort.v),
      'enableAngelProxy': enableAngelProxy.v,
    };
  }

  /// Parse the complete section without notifying observers or persisting values.
  static Map<String, dynamic> parseConfig(Map<String, dynamic> json) {
    return {
      'enableProxy': (json['enableProxy'] ?? false) as bool,
      'proxyHost': proxy_routing.normalizeProxyHost((json['proxyHost'] ?? '') as String),
      'proxyPort': proxy_routing.normalizeStoredProxyPort((json['proxyPort'] ?? defaultProxyPort) as int),
      'enableAppProxy': (json['enableAppProxy'] ?? false) as bool,
      'appProxyHost': proxy_routing.normalizeProxyHost((json['appProxyHost'] ?? '') as String),
      'appProxyPort': proxy_routing.normalizeStoredProxyPort((json['appProxyPort'] ?? defaultProxyPort) as int),
      // 旧备份里没有这一项：默认关闭，插件请求保持直连。
      'enableAngelProxy': (json['enableAngelProxy'] ?? false) as bool,
    };
  }

  void fromJson(Map<String, dynamic> json) {
    final parsed = parseConfig(json);
    enableProxy.v = parsed['enableProxy'];
    proxyHost.v = parsed['proxyHost'];
    proxyPort.v = parsed['proxyPort'];
    enableAppProxy.v = parsed['enableAppProxy'];
    appProxyHost.v = parsed['appProxyHost'];
    appProxyPort.v = parsed['appProxyPort'];
    enableAngelProxy.v = parsed['enableAngelProxy'];
  }

  static Map<String, dynamic> extractConfig(Map<String, dynamic>? rootConfig) {
    final proxy = rootConfig?['proxy'] as Map<String, dynamic>? ?? {};
    return {
      'enableProxy': proxy['enableProxy'] ?? false,
      'proxyHost': proxy_routing.normalizeProxyHost((proxy['proxyHost'] ?? '') as String),
      'proxyPort': proxy_routing.normalizeStoredProxyPort((proxy['proxyPort'] ?? defaultProxyPort) as int),
      'enableAppProxy': proxy['enableAppProxy'] ?? false,
      'appProxyHost': proxy_routing.normalizeProxyHost((proxy['appProxyHost'] ?? '') as String),
      'appProxyPort': proxy_routing.normalizeStoredProxyPort((proxy['appProxyPort'] ?? defaultProxyPort) as int),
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
