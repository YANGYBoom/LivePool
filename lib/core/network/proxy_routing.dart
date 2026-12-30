const int defaultProxyPort = 7897;
const int minProxyPort = 1;
const int maxProxyPort = 65535;

bool isValidProxyPort(int port) => port >= minProxyPort && port <= maxProxyPort;

/// Repairs a persisted or imported port instead of passing an invalid socket
/// endpoint into every application, player and recorder proxy consumer.
int normalizeStoredProxyPort(int port) => isValidProxyPort(port) ? port : defaultProxyPort;

/// Normalizes a proxy host typed with a Chinese keyboard: an ASCII dot often
/// arrives as U+3002 or U+FF0E, and the whole string then gets resolved as one
/// DNS name, which silently breaks an otherwise valid 127.0.0.1 proxy.
String normalizeProxyHost(String value) {
  return value
      .trim()
      .replaceAll('。', '.')
      .replaceAll('．', '.')
      .replaceAll('：', ':')
      .replaceAll('［', '[')
      .replaceAll('］', ']')
      .replaceAll(RegExp(r'\s+'), '');
}

/// Returns a usable TCP port while an auto-saved settings field is edited.
///
/// An empty, partial or out-of-range value stays in the text field for the
/// user to finish, but must not replace the last working proxy endpoint.
int? parseProxyPortInput(String value) {
  final port = int.tryParse(value.trim());
  if (port == null || !isValidProxyPort(port)) return null;
  return port;
}

/// Builds the directive accepted by `dart:io`'s `HttpClient.findProxy`.
///
/// Invalid or incomplete values deliberately remain direct. This keeps a
/// half-edited settings field from turning all application requests into an
/// invalid proxy lookup.

enum ProxyProtocol { http, socks5 }

ProxyProtocol parseProxyProtocol(String? value) {
  return value?.trim().toLowerCase() == 'socks5' ? ProxyProtocol.socks5 : ProxyProtocol.http;
}

String encodeProxyProtocol(ProxyProtocol protocol) => protocol == ProxyProtocol.socks5 ? 'socks5' : 'http';

enum ProxyChannel { app, plugin, player }

/// A reusable, user-editable proxy endpoint. Multiple profiles can be stored
/// and each traffic channel (app / plugin / player) selects one independently.
class ProxyProfile {
  const ProxyProfile({
    required this.id,
    this.name = '',
    this.protocol = ProxyProtocol.http,
    this.host = '',
    this.port = defaultProxyPort,
    this.username = '',
    this.password = '',
  });

  final String id;
  final String name;
  final ProxyProtocol protocol;
  final String host;
  final int port;
  final String username;
  final String password;

  String get normalizedHost => normalizeProxyHost(host);

  bool get hasCredentials => username.isNotEmpty || password.isNotEmpty;

  String get displayName {
    final trimmed = name.trim();
    if (trimmed.isNotEmpty) return trimmed;
    return '$normalizedHost:$port';
  }

  String get endpointLabel {
    final hostText = normalizedHost.contains(':') && !normalizedHost.startsWith('[') && !normalizedHost.endsWith(']')
        ? '[$normalizedHost]'
        : normalizedHost;
    return '${encodeProxyProtocol(protocol).toUpperCase()} · $hostText:$port';
  }

  ProxyConfig toConfig({bool enabled = true}) {
    return ProxyConfig(
      enabled: enabled,
      protocol: protocol,
      host: normalizedHost,
      port: port,
      username: username,
      password: password,
    );
  }

  bool sameEndpoint(ProxyProfile other) {
    return protocol == other.protocol &&
        normalizedHost == other.normalizedHost &&
        port == other.port &&
        username == other.username &&
        password == other.password;
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name.trim(),
      'protocol': encodeProxyProtocol(protocol),
      'host': normalizedHost,
      'port': normalizeStoredProxyPort(port),
      'username': username,
      'password': password,
    };
  }

  static ProxyProfile? fromJson(dynamic raw, {String fallbackId = ''}) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final host = normalizeProxyHost((map['host'] ?? '').toString());
    if (host.isEmpty) return null;
    var id = (map['id'] ?? '').toString().trim();
    if (id.isEmpty) id = fallbackId;
    if (id.isEmpty) return null;
    final rawPort = map['port'];
    final port = normalizeStoredProxyPort(
      rawPort is num ? rawPort.toInt() : int.tryParse('$rawPort') ?? defaultProxyPort,
    );
    return ProxyProfile(
      id: id,
      name: (map['name'] ?? '').toString().trim(),
      protocol: parseProxyProtocol((map['protocol'] ?? 'http').toString()),
      host: host,
      port: port,
      username: (map['username'] ?? '').toString(),
      password: (map['password'] ?? '').toString(),
    );
  }

  static List<ProxyProfile> parseList(dynamic raw) {
    if (raw is! List) return const [];
    final result = <ProxyProfile>[];
    final seen = <String>{};
    for (var i = 0; i < raw.length; i++) {
      final profile = fromJson(raw[i], fallbackId: 'profile-${i + 1}');
      if (profile == null || !seen.add(profile.id)) continue;
      result.add(profile);
    }
    return result;
  }
}

class ProxyConfig {
  const ProxyConfig({
    this.enabled = false,
    this.protocol = ProxyProtocol.http,
    this.host = '',
    this.port = defaultProxyPort,
    this.username = '',
    this.password = '',
  });

  final bool enabled;
  final ProxyProtocol protocol;
  final String host;
  final int port;
  final String username;
  final String password;

  String get normalizedHost => normalizeProxyHost(host);

  bool get usable => enabled && normalizedHost.isNotEmpty && isValidProxyPort(port);

  bool get hasCredentials => username.isNotEmpty || password.isNotEmpty;

  bool get isSocks5 => protocol == ProxyProtocol.socks5;
}

/// Global resolvers registered at bootstrap so network helpers (image cache,
/// WebSocket, relays) can follow live settings without importing controllers.
typedef ProxyConfigProvider = ProxyConfig Function();

ProxyConfigProvider? _appProxyConfigProvider;
ProxyConfigProvider? _pluginProxyConfigProvider;
ProxyConfigProvider? _playerProxyConfigProvider;

void configureProxyConfigProviders({
  required ProxyConfigProvider app,
  required ProxyConfigProvider plugin,
  required ProxyConfigProvider player,
}) {
  _appProxyConfigProvider = app;
  _pluginProxyConfigProvider = plugin;
  _playerProxyConfigProvider = player;
}

ProxyConfig currentAppProxyConfig() => _appProxyConfigProvider?.call() ?? const ProxyConfig();

ProxyConfig currentPluginProxyConfig() => _pluginProxyConfigProvider?.call() ?? currentAppProxyConfig();

ProxyConfig currentPlayerProxyConfig() => _playerProxyConfigProvider?.call() ?? currentAppProxyConfig();

String buildProxyDirective({required bool enabled, required String host, required int port}) {
  if (host.contains(';') || host.contains('\r') || host.contains('\n')) {
    return 'DIRECT';
  }
  final normalizedHost = normalizeProxyHost(host);
  if (!enabled || normalizedHost.isEmpty || !isValidProxyPort(port)) {
    return 'DIRECT';
  }

  final endpointHost = normalizedHost.contains(':') && !normalizedHost.startsWith('[') && !normalizedHost.endsWith(']')
      ? '[$normalizedHost]'
      : normalizedHost;
  return 'PROXY $endpointHost:$port';
}

String buildProxyDirectiveFromConfig(ProxyConfig config) {
  if (!config.usable || config.isSocks5) return 'DIRECT';
  return buildProxyDirective(enabled: true, host: config.host, port: config.port);
}

/// Native player / WebView style proxy URL. Credentials are percent-encoded.
String buildProxyUrlFromConfig(ProxyConfig config, {bool socks5Scheme = false}) {
  if (!config.usable) return '';
  final host = config.normalizedHost;
  final endpointHost = host.contains(':') && !host.startsWith('[') && !host.endsWith(']') ? '[$host]' : host;
  final auth = config.hasCredentials
      ? '${Uri.encodeComponent(config.username)}:${Uri.encodeComponent(config.password)}@'
      : '';
  final scheme = socks5Scheme && config.isSocks5 ? 'socks5' : 'http';
  return '$scheme://$auth$endpointHost:${config.port}';
}

/// 「软件应用层代理」卡片里的主机/端口字段是否要显示。
///
/// 插件代理没有自己的地址，沿用应用代理的主机与端口，所以两个开关只要有一个是开的，
/// 这组字段就必须出现在页面上：否则用户开了「插件请求走代理」却无处填写地址，
/// 页面还会提示「尚未填写应用层代理地址」。
bool showAppProxyEndpoint({required bool appProxyEnabled, required bool pluginProxyEnabled}) {
  return appProxyEnabled || pluginProxyEnabled;
}

/// Whether a proxy host is on the local network (a Clash instance on the PC,
/// a soft router), which Android 17 gates behind ACCESS_LOCAL_NETWORK for apps
/// targeting API 37. Loopback is the device itself and is not gated.
bool isLocalNetworkProxyHost(String value) {
  var host = normalizeProxyHost(value).toLowerCase();
  if (host.startsWith('[') && host.endsWith(']')) host = host.substring(1, host.length - 1);
  if (host.isEmpty) return false;
  if (host.endsWith('.local') || host.endsWith('.lan') || host.endsWith('.home.arpa')) return true;
  final v4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$').firstMatch(host);
  if (v4 != null) {
    final a = int.parse(v4.group(1)!);
    final b = int.parse(v4.group(2)!);
    if (a > 255 || b > 255) return false;
    return a == 10 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168) || (a == 169 && b == 254);
  }
  if (host.contains(':')) {
    // IPv6 unique-local (fc00::/7) and link-local (fe80::/10).
    return RegExp(r'^f[cd][0-9a-f]{0,2}:').hasMatch(host) || RegExp(r'^fe[89ab][0-9a-f]?:').hasMatch(host);
  }
  return false;
}
