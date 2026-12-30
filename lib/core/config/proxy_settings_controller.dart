import 'dart:async';
import 'dart:convert';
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

  // app proxy settings (also kept in sync with the selected app profile so
  // older callers that read these fields keep working).
  final RxBool enableAppProxy = hiveBool('enableAppProxy', false);
  final RxString appProxyHost = hiveString('appProxyHost', '');
  final RxInt appProxyPort = hiveInt('appProxyPort', defaultProxyPort);
  final RxString appProxyProtocol = hiveString('appProxyProtocol', 'http');
  final RxString appProxyUsername = hiveString('appProxyUsername', '');
  final RxString appProxyPassword = hiveString('appProxyPassword', '');

  // Third-party plugin proxy switch. It has its own selected profile now, so
  // it no longer shares the app proxy as a fallback.
  final RxBool enableAngelProxy = hiveBool('enableAngelProxy', false);

  final RxString proxyProfilesJson = hiveString('proxyProfilesJson', '');
  final RxString appProxyProfileId = hiveString('appProxyProfileId', '');
  final RxString pluginProxyProfileId = hiveString('pluginProxyProfileId', '');
  final RxString playerProxyProfileId = hiveString('playerProxyProfileId', '');
  final RxList<proxy_routing.ProxyProfile> profiles = <proxy_routing.ProxyProfile>[].obs;

  @override
  void onInit() {
    super.onInit();

    _initializeProfiles();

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

    ever<List<proxy_routing.ProxyProfile>>(profiles, (_) => _onProfilesChanged());
    ever<String>(appProxyProfileId, (_) => _onProfilesChanged());
    ever<String>(pluginProxyProfileId, (_) => _onProfilesChanged());
    ever<String>(playerProxyProfileId, (_) => _onProfilesChanged());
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

  void _initializeProfiles() {
    final stored = _decodeStoredProfiles(proxyProfilesJson.v);
    final base = _normalizeState(
      profiles: stored,
      appId: appProxyProfileId.v,
      pluginId: pluginProxyProfileId.v,
      playerId: playerProxyProfileId.v,
      legacy: _currentLegacyFields(),
    );
    final normalizedProfiles = proxy_routing.ProxyProfile.parseList(base['proxyProfiles']);
    profiles.assignAll(normalizedProfiles);
    final encoded = _encodeProfiles(normalizedProfiles);
    if (proxyProfilesJson.v != encoded) proxyProfilesJson.v = encoded;
    final appId = base['appProxyProfileId'] as String;
    final pluginId = base['pluginProxyProfileId'] as String;
    final playerId = base['playerProxyProfileId'] as String;
    if (appProxyProfileId.v != appId) appProxyProfileId.v = appId;
    if (pluginProxyProfileId.v != pluginId) pluginProxyProfileId.v = pluginId;
    if (playerProxyProfileId.v != playerId) playerProxyProfileId.v = playerId;
    _applyProfilesToLegacy();
  }

  List<proxy_routing.ProxyProfile> _decodeStoredProfiles(String raw) {
    if (raw.trim().isEmpty) return const [];
    try {
      return proxy_routing.ProxyProfile.parseList(jsonDecode(raw));
    } catch (_) {
      return const [];
    }
  }

  String _encodeProfiles(List<proxy_routing.ProxyProfile> items) {
    return jsonEncode(items.map((profile) => profile.toJson()).toList());
  }

  Map<String, dynamic> _currentLegacyFields() {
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

  void _onProfilesChanged() {
    _applyProfilesToLegacy();
    _refreshDioConnections();
    _syncPlayerSocksBridge();
    if (Platform.isAndroid) unawaited(_ensureLocalNetworkAccess());
  }

  Future<void> _ensureLocalNetworkAccess() {
    if (isClosed) return Future<void>.value();
    return LocalNetworkAccess.ensureForProxies([
      (enabled: appProxyConfig.usable, host: appProxyConfig.normalizedHost),
      (enabled: pluginProxyConfig.usable, host: pluginProxyConfig.normalizedHost),
      (enabled: playerProxyConfig.usable, host: playerProxyConfig.normalizedHost),
    ]);
  }

  proxy_routing.ProxyProfile? profileById(String id) {
    if (id.isEmpty) return null;
    for (final profile in profiles) {
      if (profile.id == id) return profile;
    }
    return null;
  }

  String profileIdFor(proxy_routing.ProxyChannel channel) {
    switch (channel) {
      case proxy_routing.ProxyChannel.app:
        return appProxyProfileId.v;
      case proxy_routing.ProxyChannel.plugin:
        return pluginProxyProfileId.v;
      case proxy_routing.ProxyChannel.player:
        return playerProxyProfileId.v;
    }
  }

  proxy_routing.ProxyProfile? selectedProfile(proxy_routing.ProxyChannel channel) {
    return profileById(profileIdFor(channel));
  }

  void selectProfile(proxy_routing.ProxyChannel channel, String profileId) {
    if (profileById(profileId) == null) return;
    switch (channel) {
      case proxy_routing.ProxyChannel.app:
        appProxyProfileId.v = profileId;
      case proxy_routing.ProxyChannel.plugin:
        pluginProxyProfileId.v = profileId;
      case proxy_routing.ProxyChannel.player:
        playerProxyProfileId.v = profileId;
    }
  }

  proxy_routing.ProxyProfile addProfile({
    String name = '',
    proxy_routing.ProxyProtocol protocol = proxy_routing.ProxyProtocol.http,
    required String host,
    required int port,
    String username = '',
    String password = '',
  }) {
    var id = 'p-${DateTime.now().microsecondsSinceEpoch}';
    var suffix = 1;
    while (profileById(id) != null) {
      id = 'p-${DateTime.now().microsecondsSinceEpoch}-${suffix++}';
    }
    final profile = proxy_routing.ProxyProfile(
      id: id,
      name: name.trim(),
      protocol: protocol,
      host: proxy_routing.normalizeProxyHost(host),
      port: proxy_routing.normalizeStoredProxyPort(port),
      username: username,
      password: password,
    );
    profiles.add(profile);
    _persistProfiles();
    return profile;
  }

  void updateProfile(proxy_routing.ProxyProfile updated) {
    final index = profiles.indexWhere((profile) => profile.id == updated.id);
    if (index < 0) return;
    profiles[index] = updated;
    _persistProfiles();
  }

  void deleteProfile(String profileId) {
    final removed = profiles.any((profile) => profile.id == profileId);
    if (!removed) return;
    final affected = [
      proxy_routing.ProxyChannel.app,
      proxy_routing.ProxyChannel.plugin,
      proxy_routing.ProxyChannel.player,
    ].where((channel) => profileIdFor(channel) == profileId).toList();
    profiles.removeWhere((profile) => profile.id == profileId);
    for (final channel in affected) {
      switch (channel) {
        case proxy_routing.ProxyChannel.app:
          appProxyProfileId.v = '';
          enableAppProxy.v = false;
        case proxy_routing.ProxyChannel.plugin:
          pluginProxyProfileId.v = '';
          enableAngelProxy.v = false;
        case proxy_routing.ProxyChannel.player:
          playerProxyProfileId.v = '';
          enableProxy.v = false;
      }
    }
    _persistProfiles();
    _applyProfilesToLegacy();
    _refreshDioConnections();
    _syncPlayerSocksBridge();
  }

  void _persistProfiles() {
    proxyProfilesJson.v = _encodeProfiles(profiles.toList());
  }

  void _copyProfileToAppFields(proxy_routing.ProxyProfile profile) {
    appProxyProtocol.v = proxy_routing.encodeProxyProtocol(profile.protocol);
    appProxyHost.v = profile.normalizedHost;
    appProxyPort.v = profile.port;
    appProxyUsername.v = profile.username;
    appProxyPassword.v = profile.password;
  }

  void _copyProfileToPlayerFields(proxy_routing.ProxyProfile profile) {
    proxyProtocol.v = proxy_routing.encodeProxyProtocol(profile.protocol);
    proxyHost.v = profile.normalizedHost;
    proxyPort.v = profile.port;
    proxyUsername.v = profile.username;
    proxyPassword.v = profile.password;
  }

  void _applyProfilesToLegacy() {
    final app = profileById(appProxyProfileId.v);
    if (app != null) _copyProfileToAppFields(app);
    final player = profileById(playerProxyProfileId.v);
    if (player != null) _copyProfileToPlayerFields(player);
  }

  proxy_routing.ProxyConfig get appProxyConfig {
    final profile = profileById(appProxyProfileId.v);
    if (profile != null) return profile.toConfig(enabled: enableAppProxy.v);
    return proxy_routing.ProxyConfig(
      enabled: enableAppProxy.v,
      protocol: proxy_routing.parseProxyProtocol(appProxyProtocol.v),
      host: appProxyHost.v,
      port: appProxyPort.v,
      username: appProxyUsername.v,
      password: appProxyPassword.v,
    );
  }

  proxy_routing.ProxyConfig get pluginProxyConfig {
    final profile = profileById(pluginProxyProfileId.v);
    if (profile != null) return profile.toConfig(enabled: enableAngelProxy.v);
    return proxy_routing.ProxyConfig(
      enabled: enableAngelProxy.v,
      protocol: proxy_routing.parseProxyProtocol(appProxyProtocol.v),
      host: appProxyHost.v,
      port: appProxyPort.v,
      username: appProxyUsername.v,
      password: appProxyPassword.v,
    );
  }

  proxy_routing.ProxyConfig get playerProxyConfig {
    final profile = profileById(playerProxyProfileId.v);
    if (profile != null) return profile.toConfig(enabled: enableProxy.v);
    return proxy_routing.ProxyConfig(
      enabled: enableProxy.v,
      protocol: proxy_routing.parseProxyProtocol(proxyProtocol.v),
      host: proxyHost.v,
      port: proxyPort.v,
      username: proxyUsername.v,
      password: proxyPassword.v,
    );
  }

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
      'proxyProfiles': profiles.map((profile) => profile.toJson()).toList(),
      'appProxyProfileId': appProxyProfileId.v,
      'pluginProxyProfileId': pluginProxyProfileId.v,
      'playerProxyProfileId': playerProxyProfileId.v,
      ..._currentLegacyFields(),
    };
  }

  static Map<String, dynamic> _normalizeState({
    required List<proxy_routing.ProxyProfile> profiles,
    required String appId,
    required String pluginId,
    required String playerId,
    required Map<String, dynamic> legacy,
  }) {
    final list = List<proxy_routing.ProxyProfile>.from(profiles);
    var normalizedAppId = appId.trim();
    var normalizedPluginId = pluginId.trim();
    var normalizedPlayerId = playerId.trim();

    bool contains(String id) => id.isNotEmpty && list.any((profile) => profile.id == id);

    proxy_routing.ProxyProfile? matchingLegacy({
      required String host,
      required int port,
      required String protocol,
      required String username,
      required String password,
    }) {
      if (host.isEmpty) return null;
      final candidate = proxy_routing.ProxyProfile(
        id: '__match__',
        protocol: proxy_routing.parseProxyProtocol(protocol),
        host: host,
        port: port,
        username: username,
        password: password,
      );
      for (final profile in list) {
        if (profile.sameEndpoint(candidate)) return profile;
      }
      return null;
    }

    if (list.isEmpty) {
      final appProfile = matchingLegacy(
        host: proxy_routing.normalizeProxyHost((legacy['appProxyHost'] ?? '').toString()),
        port: proxy_routing.normalizeStoredProxyPort((legacy['appProxyPort'] as num?)?.toInt() ?? defaultProxyPort),
        protocol: (legacy['appProxyProtocol'] ?? 'http').toString(),
        username: (legacy['appProxyUsername'] ?? '').toString(),
        password: (legacy['appProxyPassword'] ?? '').toString(),
      );
      if (appProfile == null &&
          proxy_routing.normalizeProxyHost((legacy['appProxyHost'] ?? '').toString()).isNotEmpty) {
        final created = proxy_routing.ProxyProfile(
          id: 'legacy-app',
          protocol: proxy_routing.parseProxyProtocol((legacy['appProxyProtocol'] ?? 'http').toString()),
          host: proxy_routing.normalizeProxyHost((legacy['appProxyHost'] ?? '').toString()),
          port: proxy_routing.normalizeStoredProxyPort((legacy['appProxyPort'] as num?)?.toInt() ?? defaultProxyPort),
          username: (legacy['appProxyUsername'] ?? '').toString(),
          password: (legacy['appProxyPassword'] ?? '').toString(),
        );
        list.add(created);
        normalizedAppId = created.id;
        // Old plugin proxy reused the app endpoint when enabled.
        normalizedPluginId = created.id;
      }
      final playerHost = proxy_routing.normalizeProxyHost((legacy['proxyHost'] ?? '').toString());
      if (playerHost.isNotEmpty) {
        final playerProfile = matchingLegacy(
          host: playerHost,
          port: proxy_routing.normalizeStoredProxyPort((legacy['proxyPort'] as num?)?.toInt() ?? defaultProxyPort),
          protocol: (legacy['proxyProtocol'] ?? 'http').toString(),
          username: (legacy['proxyUsername'] ?? '').toString(),
          password: (legacy['proxyPassword'] ?? '').toString(),
        );
        if (playerProfile != null) {
          normalizedPlayerId = playerProfile.id;
        } else {
          final created = proxy_routing.ProxyProfile(
            id: 'legacy-player',
            protocol: proxy_routing.parseProxyProtocol((legacy['proxyProtocol'] ?? 'http').toString()),
            host: playerHost,
            port: proxy_routing.normalizeStoredProxyPort((legacy['proxyPort'] as num?)?.toInt() ?? defaultProxyPort),
            username: (legacy['proxyUsername'] ?? '').toString(),
            password: (legacy['proxyPassword'] ?? '').toString(),
          );
          list.add(created);
          normalizedPlayerId = created.id;
        }
      }
    } else {
      if (!contains(normalizedAppId)) {
        final matched = matchingLegacy(
          host: proxy_routing.normalizeProxyHost((legacy['appProxyHost'] ?? '').toString()),
          port: proxy_routing.normalizeStoredProxyPort((legacy['appProxyPort'] as num?)?.toInt() ?? defaultProxyPort),
          protocol: (legacy['appProxyProtocol'] ?? 'http').toString(),
          username: (legacy['appProxyUsername'] ?? '').toString(),
          password: (legacy['appProxyPassword'] ?? '').toString(),
        );
        normalizedAppId = matched?.id ?? '';
      }
      if (!contains(normalizedPluginId)) normalizedPluginId = '';
      if (!contains(normalizedPlayerId)) {
        final matched = matchingLegacy(
          host: proxy_routing.normalizeProxyHost((legacy['proxyHost'] ?? '').toString()),
          port: proxy_routing.normalizeStoredProxyPort((legacy['proxyPort'] as num?)?.toInt() ?? defaultProxyPort),
          protocol: (legacy['proxyProtocol'] ?? 'http').toString(),
          username: (legacy['proxyUsername'] ?? '').toString(),
          password: (legacy['proxyPassword'] ?? '').toString(),
        );
        normalizedPlayerId = matched?.id ?? '';
      }
    }

    if (!contains(normalizedAppId)) normalizedAppId = '';
    if (!contains(normalizedPluginId)) normalizedPluginId = '';
    if (!contains(normalizedPlayerId)) normalizedPlayerId = '';

    return {
      ...legacy,
      'proxyProfiles': list.map((profile) => profile.toJson()).toList(),
      'appProxyProfileId': normalizedAppId,
      'pluginProxyProfileId': normalizedPluginId,
      'playerProxyProfileId': normalizedPlayerId,
    };
  }

  /// Parse the complete section without notifying observers or persisting values.
  static Map<String, dynamic> parseConfig(Map<String, dynamic> json) {
    final legacy = <String, dynamic>{
      'enableProxy': (json['enableProxy'] ?? false) as bool,
      'proxyHost': proxy_routing.normalizeProxyHost((json['proxyHost'] ?? '') as String),
      'proxyPort': proxy_routing.normalizeStoredProxyPort((json['proxyPort'] as num?)?.toInt() ?? defaultProxyPort),
      'proxyProtocol': proxy_routing.encodeProxyProtocol(
        proxy_routing.parseProxyProtocol((json['proxyProtocol'] ?? 'http').toString()),
      ),
      'proxyUsername': (json['proxyUsername'] ?? '').toString(),
      'proxyPassword': (json['proxyPassword'] ?? '').toString(),
      'enableAppProxy': (json['enableAppProxy'] ?? false) as bool,
      'appProxyHost': proxy_routing.normalizeProxyHost((json['appProxyHost'] ?? '') as String),
      'appProxyPort': proxy_routing.normalizeStoredProxyPort(
        (json['appProxyPort'] as num?)?.toInt() ?? defaultProxyPort,
      ),
      'appProxyProtocol': proxy_routing.encodeProxyProtocol(
        proxy_routing.parseProxyProtocol((json['appProxyProtocol'] ?? 'http').toString()),
      ),
      'appProxyUsername': (json['appProxyUsername'] ?? '').toString(),
      'appProxyPassword': (json['appProxyPassword'] ?? '').toString(),
      // 旧备份里没有这一项：默认关闭，插件请求保持直连。
      'enableAngelProxy': (json['enableAngelProxy'] ?? false) as bool,
    };

    final base = _normalizeState(
      profiles: proxy_routing.ProxyProfile.parseList(json['proxyProfiles']),
      appId: (json['appProxyProfileId'] ?? '').toString(),
      pluginId: (json['pluginProxyProfileId'] ?? '').toString(),
      playerId: (json['playerProxyProfileId'] ?? '').toString(),
      legacy: legacy,
    );
    final normalizedProfiles = proxy_routing.ProxyProfile.parseList(base['proxyProfiles']);
    proxy_routing.ProxyProfile? findProfile(String id) {
      for (final profile in normalizedProfiles) {
        if (profile.id == id) return profile;
      }
      return null;
    }

    final appProfile = findProfile(base['appProxyProfileId'] as String);
    if (appProfile != null) {
      base['appProxyProtocol'] = proxy_routing.encodeProxyProtocol(appProfile.protocol);
      base['appProxyHost'] = appProfile.normalizedHost;
      base['appProxyPort'] = appProfile.port;
      base['appProxyUsername'] = appProfile.username;
      base['appProxyPassword'] = appProfile.password;
    }
    final playerProfile = findProfile(base['playerProxyProfileId'] as String);
    if (playerProfile != null) {
      base['proxyProtocol'] = proxy_routing.encodeProxyProtocol(playerProfile.protocol);
      base['proxyHost'] = playerProfile.normalizedHost;
      base['proxyPort'] = playerProfile.port;
      base['proxyUsername'] = playerProfile.username;
      base['proxyPassword'] = playerProfile.password;
    }
    return base;
  }

  void fromJson(Map<String, dynamic> json) {
    final parsed = parseConfig(json);
    final parsedProfiles = proxy_routing.ProxyProfile.parseList(parsed['proxyProfiles']);
    profiles.assignAll(parsedProfiles);
    proxyProfilesJson.v = _encodeProfiles(parsedProfiles);
    appProxyProfileId.v = parsed['appProxyProfileId'] as String;
    pluginProxyProfileId.v = parsed['pluginProxyProfileId'] as String;
    playerProxyProfileId.v = parsed['playerProxyProfileId'] as String;
    enableProxy.v = parsed['enableProxy'] as bool;
    proxyHost.v = parsed['proxyHost'] as String;
    proxyPort.v = parsed['proxyPort'] as int;
    proxyProtocol.v = parsed['proxyProtocol'] as String;
    proxyUsername.v = parsed['proxyUsername'] as String;
    proxyPassword.v = parsed['proxyPassword'] as String;
    enableAppProxy.v = parsed['enableAppProxy'] as bool;
    appProxyHost.v = parsed['appProxyHost'] as String;
    appProxyPort.v = parsed['appProxyPort'] as int;
    appProxyProtocol.v = parsed['appProxyProtocol'] as String;
    appProxyUsername.v = parsed['appProxyUsername'] as String;
    appProxyPassword.v = parsed['appProxyPassword'] as String;
    enableAngelProxy.v = parsed['enableAngelProxy'] as bool;
    _applyProfilesToLegacy();
    _refreshDioConnections();
    _syncPlayerSocksBridge();
  }

  static Map<String, dynamic> extractConfig(Map<String, dynamic>? rootConfig) {
    final proxy = rootConfig?['proxy'] as Map? ?? const {};
    return parseConfig(Map<String, dynamic>.from(proxy));
  }

  static Map<String, dynamic> mergeConfig(Map<String, dynamic> rootConfig, Map<String, dynamic> updateFields) {
    final proxy = Map<String, dynamic>.from(rootConfig['proxy'] ?? {});
    updateFields.forEach((k, v) => proxy[k] = v);
    rootConfig['proxy'] = proxy;
    return rootConfig;
  }
}
