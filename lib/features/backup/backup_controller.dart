import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:livepool/get/get.dart';
import 'package:synchronized/synchronized.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/core/storage/hive_rx.dart';
import 'package:livepool/domains/live/presentation/tags/tag_management_controller.dart';
import 'package:livepool/features/web_dav/web_dav_settings_controller.dart';
import 'package:livepool/domains/live/data/history_controller.dart';
import 'package:livepool/core/config/startup_controller.dart';
import 'package:livepool/core/config/window_size_controller.dart';
import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:livepool/domains/live/data/area_visibility_store.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_override_store.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_pack_store.dart';
import 'package:livepool/plugins/angel/install/plugin_backup.dart';
import 'package:livepool/core/config/font_settings_controller.dart';
import 'package:livepool/domains/iptv/data/iptv_settings_controller.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/core/config/exit_settings_controller.dart';
import 'package:livepool/core/config/page_settings_controller.dart';
import 'package:livepool/core/config/refresh_config_controller.dart';
import 'package:livepool/core/config/theme_settings_controller.dart';
import 'package:livepool/domains/wallpaper/domain/background_controller.dart';
import 'package:livepool/core/config/proxy_settings_controller.dart';
import 'package:livepool/core/config/player_settings_controller.dart';
import 'package:livepool/core/config/volume_settings_controller.dart';
import 'package:livepool/core/config/cookie_settings_controller.dart';
import 'package:livepool/core/config/danmaku_settings_controller.dart';
import 'package:livepool/core/config/room_card_settings_controller.dart';
import 'package:livepool/features/browser/browser_history_controller.dart';
import 'package:livepool/features/browser/browser_settings_controller.dart';
import 'package:livepool/features/browser/browser_site_controller.dart';
import 'package:livepool/features/browser/web_bookmark_controller.dart';
import 'package:livepool/core/platform/file_system_bridge.dart';
import 'package:livepool/domains/recorder/data/recorder_backup.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/local_interaction/local_interaction_backup.dart';
import 'package:livepool/features/browser/browser_download_backup.dart';
import 'package:livepool/domains/iptv/data/iptv_database_backup.dart';

class BackupController extends GetxController {
  static BackupController get to => Get.find();

  static const int backupVersion = 4;

  /// 不展示在选择页、但导出时始终附带并随恢复写回的隐藏分区。
  static const String hiddenAngelSection = 'angelPluginState';

  /// 恢复后背景或字体文件本机不存在并已回退默认时为 true，供完成提示使用。
  final RxBool lastRestoreResetAttachments = false.obs;
  static bool _restoreInProgress = false;
  final Lock _directoryMutationLock = Lock();

  final RxString backupDirectory = hiveString('backupDirectory', '');

  Future<void> setBackupDirectoryDurably(String directory) {
    return _directoryMutationLock.synchronized(() async {
      final normalized = directory.trim();
      final previous = backupDirectory.v;
      backupDirectory.v = normalized;
      try {
        await HivePrefUtil.setString('backupDirectory', normalized);
        await HivePrefUtil.flush();
      } catch (_) {
        backupDirectory.v = previous;
        await HivePrefUtil.setString('backupDirectory', previous);
        await HivePrefUtil.flush();
        rethrow;
      }
    });
  }

  Map<String, dynamic> exportAllSettings({bool includeSensitiveData = true, Iterable<String>? sections}) {
    if (!Get.isRegistered<TagManagementController>()) {
      Get.put(TagManagementController());
    }

    final data = <String, dynamic>{
      'backupVersion': backupVersion,
      'sensitiveDataIncluded': includeSensitiveData,
      'app': Get.find<AppSettingsController>().toJson(),
      'theme': Get.find<ThemeSettingsController>().toJson(),
      'roomCard': Get.find<RoomCardSettingsController>().toJson(),
      'font': Get.find<FontSettingsController>().toJson(),
      'player': Get.find<PlayerSettingsController>().toJson(),
      'danmaku': Get.find<DanmakuSettingsController>().toJson(),
      'volume': Get.find<VolumeSettingsController>().toJson(),
      'favorite': Get.find<FavoriteRoomController>().toJson(),
      'history': Get.find<HistoryController>().toJson(),
      'iptv': Get.find<IptvSettingsController>().toJson(),
      'windowSize': Get.find<WindowSizeController>().toJson(),
      'exit': Get.find<ExitSettingsController>().toJson(),
      'startup': Get.find<StartupController>().toJson(),
      'tags': Get.find<TagManagementController>().exportToJson(),
      'refresh': Get.find<RefreshConfigController>().toJson(),
      'page': Get.find<PageSettingsController>().toJson(),
      'background': Get.find<BackgroundController>().toJson(),
    };

    // 平台显示与授权、分区管理与映射合集：这些设置不归单个 Rx 控制器管理，
    // 单独成节，选中任一模块即可独立导出/恢复。
    data['platformSettings'] = _exportPlatformSettings();
    data[hiddenAngelSection] = _exportHiddenAngelState(includeSensitiveData: includeSensitiveData);
    data['areaVisibility'] = AreaVisibilityStore.instance.exportState();
    data['areaCoverMapping'] = _exportAreaCoverMapping();
    data['recorder'] = RecorderBackup.exportState();
    data['localInteraction'] = LocalInteractionBackup.exportState();

    // 站点浏览器数据：设置、收藏、站点宫格与浏览记录，密码与站点登录态不进备份。
    data['browserSettings'] = _ensureBrowser(BrowserSettingsController.new).toJson();
    data['browserBookmarks'] = _ensureBrowser(WebBookmarkController.new).toJson();
    data['browserSites'] = _ensureBrowser(BrowserSiteController.new).toJson();
    data['browserHistory'] = _ensureBrowser(BrowserHistoryController.new).toJson();
    data['browserDownloads'] = BrowserDownloadBackup.exportState();
    if (Sites.supportsIptv) {
      data['iptvDatabase'] = IptvDatabaseBackup.exportState();
    }

    final proxy = Get.find<ProxySettingsController>().toJson();
    data['proxy'] = includeSensitiveData ? proxy : _stripProxyPasswords(proxy);

    if (includeSensitiveData) {
      data['webdav'] = Get.find<WebDavController>().toJson();
      data['cookie'] = Get.find<CookieSettingsController>().toJson();
    }

    final filtered = filterBackupSections(data, sections);
    if (!identical(filtered, data)) {
      filtered['sensitiveDataIncluded'] =
          includeSensitiveData &&
          (filtered.containsKey('webdav') ||
              filtered.containsKey('cookie') ||
              _platformSettingsIncludeCredentials(filtered['platformSettings']) ||
              _hiddenAngelIncludeCredentials(filtered[hiddenAngelSection]) ||
              _proxyIncludePasswords(filtered['proxy']));
    }
    return filtered;
  }

  static Map<String, dynamic> _exportPlatformSettings() {
    final favorites = Get.find<FavoriteRoomController>();
    return <String, dynamic>{
      'hotAreasList': List<String>.from(favorites.hotAreasList),
      'hiddenPlatformIds': List<String>.from(favorites.hiddenPlatformIds),
      'preferPlatform': favorites.preferPlatform.v,
    };
  }

  static Map<String, dynamic> _exportHiddenAngelState({required bool includeSensitiveData}) {
    return <String, dynamic>{
      'optionVisible': Get.find<AppSettingsController>().angelPluginOptionVisible.v,
      'plugins': AngelPluginBackup.exportState(includeCredentials: includeSensitiveData),
      'installedVersions': AngelPluginBackup.exportInstalledVersions(),
      'bundledMarkers': AngelPluginBackup.exportBundledMarkers(),
    };
  }

  static Map<String, dynamic> parseHiddenAngelState(Object? raw) {
    if (raw is! Map || raw.keys.any((Object? key) => key is! String)) {
      throw const FormatException('Invalid backup section: hiddenPluginState');
    }
    final Object? optionVisible = raw['optionVisible'];
    if (optionVisible != null && optionVisible is! bool) {
      throw const FormatException('Invalid backup field: hiddenPluginState.optionVisible');
    }
    final Object? pluginsRaw = raw['plugins'];
    return <String, dynamic>{
      'optionVisible': optionVisible as bool?,
      'plugins': pluginsRaw == null ? null : AngelPluginBackup.parseState(pluginsRaw),
      'installedVersions': AngelPluginBackup.parseInstalledVersions(raw['installedVersions']),
      'bundledMarkers': AngelPluginBackup.parseBundledMarkers(raw['bundledMarkers']),
    };
  }

  static void _importHiddenAngelState(Map<String, dynamic> parsed) {
    final Object? optionVisible = parsed['optionVisible'];
    if (optionVisible is bool) {
      Get.find<AppSettingsController>().angelPluginOptionVisible.v = optionVisible;
    }
    final Object? plugins = parsed['plugins'];
    if (plugins != null) {
      AngelPluginBackup.importState(plugins);
    }
    AngelPluginBackup.importBundledMarkers(parsed['bundledMarkers'] as List<String>);
  }

  static bool _hiddenAngelIncludeCredentials(Object? hidden) {
    if (hidden is! Map) return false;
    final Object? plugins = hidden['plugins'];
    return plugins is Map && plugins.containsKey('credentials');
  }

  static Map<String, dynamic> _stripProxyPasswords(Object? proxy) {
    if (proxy is! Map) return <String, dynamic>{};
    final cleaned = Map<String, dynamic>.from(proxy);
    cleaned.forEach((String key, dynamic value) {
      if (key.toLowerCase().contains('password') && value is String) {
        cleaned[key] = '';
      }
    });
    final Object? profiles = cleaned['proxyProfiles'];
    if (profiles is List) {
      cleaned['proxyProfiles'] = profiles.map((dynamic item) {
        if (item is! Map) return item;
        final Map<String, dynamic> copy = Map<String, dynamic>.from(item);
        if (copy['password'] is String) copy['password'] = '';
        return copy;
      }).toList();
    }
    return cleaned;
  }

  static bool _proxyIncludePasswords(Object? proxy) {
    if (proxy is! Map) return false;
    for (final MapEntry<dynamic, dynamic> entry in proxy.entries) {
      if (entry.key.toString().toLowerCase().contains('password') &&
          entry.value is String &&
          (entry.value as String).isNotEmpty) {
        return true;
      }
    }
    final Object? profiles = proxy['proxyProfiles'];
    if (profiles is List) {
      for (final Object? item in profiles) {
        if (item is Map && item['password'] is String && (item['password'] as String).isNotEmpty) {
          return true;
        }
      }
    }
    return false;
  }

  static const String _coverPackActiveKey = 'area_cover_pack_active_id';
  static const String _coverPackCacheKey = 'area_cover_pack_manifest_cache';
  static const String _coverPackUpdatedAtKey = 'area_cover_pack_manifest_updated_at';
  static const int _coverPackManifestMaxChars = 256 * 1024;

  static Map<String, dynamic> _exportAreaCoverMapping() {
    final Map<String, dynamic> mapping = AreaCoverOverrideStore.instance.exportState();
    final String? activeId = HivePrefUtil.getString(_coverPackActiveKey)?.trim();
    final String? manifest = HivePrefUtil.getString(_coverPackCacheKey);
    final int? updatedAt = HivePrefUtil.getInt(_coverPackUpdatedAtKey);
    final Map<String, dynamic> coverPack = <String, dynamic>{
      if (activeId != null && activeId.isNotEmpty) 'activeId': activeId,
      if (manifest != null && manifest.isNotEmpty) 'manifest': manifest,
      if (updatedAt != null && updatedAt > 0) 'updatedAt': updatedAt,
    };
    if (coverPack.isNotEmpty) mapping['coverPack'] = coverPack;
    return mapping;
  }

  /// 校验并规范化映射合集备份；[coverPack] 为可选字段，兼容没有封面风格的旧备份。
  static Map<String, dynamic> parseAreaCoverMapping(Object? raw) {
    final Map<String, dynamic> base = AreaCoverOverrideStore.parseState(raw);
    final Object? coverPackRaw = raw is Map ? raw['coverPack'] : null;
    if (coverPackRaw == null) return <String, dynamic>{...base, 'coverPack': null};
    if (coverPackRaw is! Map || coverPackRaw.keys.any((Object? key) => key is! String)) {
      throw const FormatException('Invalid backup field: coverPack');
    }
    final Object? activeIdRaw = coverPackRaw['activeId'];
    final Object? manifestRaw = coverPackRaw['manifest'];
    final Object? updatedAtRaw = coverPackRaw['updatedAt'];
    if (activeIdRaw != null && activeIdRaw is! String) {
      throw const FormatException('Invalid backup field: coverPack.activeId');
    }
    if (manifestRaw != null && manifestRaw is! String) {
      throw const FormatException('Invalid backup field: coverPack.manifest');
    }
    if (updatedAtRaw != null && updatedAtRaw is! int) {
      throw const FormatException('Invalid backup field: coverPack.updatedAt');
    }
    final String manifest = manifestRaw as String? ?? '';
    if (manifest.length > _coverPackManifestMaxChars) {
      throw const FormatException('Invalid backup field: coverPack.manifest');
    }
    final int updatedAt = updatedAtRaw as int? ?? 0;
    if (updatedAt < 0) {
      throw const FormatException('Invalid backup field: coverPack.updatedAt');
    }
    return <String, dynamic>{
      ...base,
      'coverPack': <String, dynamic>{
        'activeId': (activeIdRaw as String? ?? '').trim(),
        'manifest': manifest,
        'updatedAt': updatedAt,
      },
    };
  }

  static bool _platformSettingsIncludeCredentials(Object? platformSettings) {
    if (platformSettings is! Map) return false;
    final Object? angelPlugins = platformSettings['angelPlugins'];
    return angelPlugins is Map && angelPlugins.containsKey('credentials');
  }

  /// Removes credentials and session cookies before a backup leaves the device.
  static Map<String, dynamic> redactSensitiveData(Map<String, dynamic> source) {
    final result = Map<String, dynamic>.from(source)
      ..remove('webdav')
      ..remove('cookie');
    final Object? platformSettings = result['platformSettings'];
    if (platformSettings is Map) {
      final Map<String, dynamic> cleaned = Map<String, dynamic>.from(platformSettings);
      final Object? angelPlugins = cleaned['angelPlugins'];
      if (angelPlugins is Map) {
        cleaned['angelPlugins'] = Map<String, dynamic>.from(angelPlugins)..remove('credentials');
      }
      result['platformSettings'] = cleaned;
    }
    final Object? hidden = result[hiddenAngelSection];
    if (hidden is Map) {
      final Map<String, dynamic> cleaned = Map<String, dynamic>.from(hidden);
      final Object? plugins = cleaned['plugins'];
      if (plugins is Map) {
        cleaned['plugins'] = Map<String, dynamic>.from(plugins)..remove('credentials');
      }
      result[hiddenAngelSection] = cleaned;
    }
    if (result['proxy'] is Map) {
      result['proxy'] = _stripProxyPasswords(result['proxy']);
    }
    result['sensitiveDataIncluded'] = false;
    return result;
  }

  static bool _sectionVisible(String name) => (name != 'iptv' && name != 'iptvDatabase') || Sites.supportsIptv;

  static List<String> get sectionNames => List<String>.unmodifiable(_sectionKeys.keys.where(_sectionVisible));

  /// IPTV 被整体隐藏时，备份分区选择页不再列出 IPTV 项。
  static List<String> get tvSectionNames => <String>[
    'danmaku',
    'favorite',
    'history',
    if (Sites.supportsIptv) 'iptv',
    'cookie',
  ];

  static List<String> presentSections(Map<String, dynamic> data) {
    return [
      for (final name in _sectionKeys.keys)
        if (data.containsKey(name) && _sectionVisible(name)) name,
    ];
  }

  static Future<List<String>?> readBackupSections(File file) async {
    try {
      final data = jsonDecode(await file.readAsString());
      if (data is! Map) return null;
      return presentSections(Map<String, dynamic>.from(data));
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic> filterBackupSections(Map<String, dynamic> data, Iterable<String>? sections) {
    if (sections == null) return data;
    final selected = sections.toSet();
    return <String, dynamic>{
      for (final entry in data.entries)
        if (_metaKeys.contains(entry.key) || entry.key == hiddenAngelSection || selected.contains(entry.key))
          entry.key: entry.value,
    };
  }

  static const Set<String> _metaKeys = <String>{'backupVersion', 'backupScope', 'sensitiveDataIncluded'};

  // Derive recognized wire keys from the existing canonical configuration
  // extractors, rather than maintaining another list of hundreds of fields.
  static final Map<String, Set<String>> _sectionKeys = {
    'app': AppSettingsController.extractConfig(null).keys.toSet(),
    'theme': ThemeSettingsController.extractConfig(null).keys.toSet()..add('languageName'),
    'roomCard': RoomCardSettingsController.extractConfig(null).keys.toSet()
      ..addAll({
        'room_card_mobile_preset',
        'room_card_desktop_preset',
        'room_card_mobile_config',
        'room_card_desktop_config',
      }),
    'font': FontSettingsController.extractConfig(null).keys.toSet(),
    'player': PlayerSettingsController.extractConfig(null).keys.toSet(),
    'danmaku': DanmakuSettingsController.extractConfig(null).keys.toSet()..add('pipDanmaNoEmojiMode'),
    'volume': VolumeSettingsController.extractConfig(null).keys.toSet(),
    'favorite': FavoriteRoomController.extractConfig(null).keys.toSet(),
    'history': HistoryController.extractConfig(null).keys.toSet(),
    'platformSettings': <String>{'hotAreasList', 'hiddenPlatformIds', 'preferPlatform'},
    'areaVisibility': <String>{'hiddenAreas', 'hiddenAll', 'allowedAreas'},
    'areaCoverMapping': <String>{'platforms', 'saved'},
    'webdav': WebDavController.extractConfig(null).keys.toSet(),
    'iptv': IptvSettingsController.extractConfig(null).keys.toSet(),
    'iptvDatabase': IptvDatabaseBackup.sectionKeys,
    'cookie': CookieSettingsController.extractConfig(null).keys.toSet(),
    'proxy': ProxySettingsController.extractConfig(null).keys.toSet(),
    'windowSize': WindowSizeController.extractConfig(null).keys.toSet(),
    'exit': ExitSettingsController.extractConfig(null).keys.toSet(),
    'startup': StartupController.extractConfig(null).keys.toSet(),
    'recorder': RecorderBackup.sectionKeys,
    'localInteraction': LocalInteractionBackup.sectionKeys,
    'refresh': RefreshConfigController.extractConfig(null).keys.toSet(),
    'page': PageSettingsController.extractConfig(null).keys.toSet(),
    'background': BackgroundController.extractConfig(null).keys.toSet(),
    'browserSettings': BrowserSettingsController.extractConfig(null).keys.toSet(),
    'browserBookmarks': WebBookmarkController.extractConfig(null).keys.toSet(),
    'browserSites': BrowserSiteController.extractConfig(null).keys.toSet(),
    'browserHistory': BrowserHistoryController.extractConfig(null).keys.toSet(),
    'browserDownloads': BrowserDownloadBackup.sectionKeys,
    'tags': {'tags', 'roomTagsMap'},
  };

  static const Map<String, Set<String>> _hiddenSectionKeys = <String, Set<String>>{
    hiddenAngelSection: <String>{'optionVisible', 'plugins', 'installedVersions', 'bundledMarkers'},
  };

  static int countConfigSections(Map<String, dynamic> data) {
    return _sectionKeys.keys.where(data.containsKey).length;
  }

  static void validateBackupIdentity(Map<String, dynamic> data) {
    final version = data['backupVersion'];
    if (version != null && (version is! int || version < 1)) {
      throw const FormatException('Invalid backup version');
    }
    bool recognized = false;
    if (version == null) {
      final legacyTags = data['custom_tags_data'];
      recognized =
          (legacyTags is Map && legacyTags.keys.any(_sectionKeys['tags']!.contains)) ||
          data.containsKey('pipDanmaNoEmojiMode') ||
          _sectionKeys.entries
              .where((entry) => entry.key != 'tags')
              .any((entry) => data.keys.any(entry.value.contains));
    } else {
      validateSectionStructure(data);
      recognized = _sectionKeys.entries.any((entry) {
        final section = data[entry.key];
        return section is Map && section.keys.any(entry.value.contains);
      });
      if (!recognized) {
        final Object? hidden = data[hiddenAngelSection];
        recognized = hidden is Map && hidden.keys.any(_hiddenSectionKeys[hiddenAngelSection]!.contains);
      }
    }
    if (!recognized) throw const FormatException('No recognized backup settings');
  }

  void importAllSettings(Map<String, dynamic> data, {Iterable<String>? sections}) {
    _importSettings(filterBackupSections(data, sections));
  }

  void _importSettings(Map<String, dynamic> data) {
    if (data['backupScope'] == 'favorites') {
      throw const FormatException('Favorites-only backup requires favorites restore');
    }
    validateBackupIdentity(data);
    final version = data['backupVersion'];

    // Validate input before any controller notifies observers or persists it.
    // This does not make asynchronous storage failures transactional.
    if (version != null) validateSectionStructure(data);
    final parsers = <String, Map<String, dynamic> Function(Map<String, dynamic>)>{
      'app': AppSettingsController.parseConfig,
      'player': PlayerSettingsController.parseConfig,
      'danmaku': DanmakuSettingsController.parseConfig,
      'windowSize': WindowSizeController.parseConfig,
      'theme': ThemeSettingsController.parseConfig,
      'roomCard': RoomCardSettingsController.parseConfig,
      'font': FontSettingsController.parseConfig,
      'exit': ExitSettingsController.parseConfig,
      'iptv': IptvSettingsController.parseConfig,
      'startup': StartupController.parseConfig,
      'proxy': ProxySettingsController.parseConfig,
      'refresh': RefreshConfigController.parseConfig,
      'cookie': CookieSettingsController.parseConfig,
      'favorite': FavoriteRoomController.parseConfig,
      'history': HistoryController.parseConfig,
      'webdav': WebDavController.parseConfig,
      'page': PageSettingsController.parseConfig,
      'background': BackgroundController.parseConfig,
      'recorder': RecorderBackup.parseConfig,
      'localInteraction': LocalInteractionBackup.parseConfig,
      'browserDownloads': BrowserDownloadBackup.parseConfig,
      'iptvDatabase': IptvDatabaseBackup.parseConfig,
    };
    for (final entry in parsers.entries) {
      if (version == null) {
        entry.value(data);
      } else if (data.containsKey(entry.key)) {
        entry.value(Map<String, dynamic>.from(data[entry.key] ?? {}));
      }
    }
    final tags = version == null ? data['custom_tags_data'] : data['tags'];
    if (tags != null) {
      TagManagementController.parseConfig(Map<String, dynamic>.from(tags));
    }
    if (version == null) {
      VolumeSettingsController.parseConfig(data);
    } else {
      VolumeSettingsController.parseConfig(Map<String, dynamic>.from(data['volume'] ?? {}));
      // Validate the legacy player-owned flag after normalizing its ownership.
      WindowSizeController.parseConfig(WindowSizeController.extractConfig(data));
    }

    if (version == null) {
      _importLegacy(data);
      return;
    }

    switch (version) {
      case 2:
      case 3:
        _importV2(data);
        break;

      default:
        _importLatestCompatible(data);
        break;
    }
  }

  void _importLatestCompatible(Map<String, dynamic> data) {
    _importV2(data);
  }

  void _importV2(Map<String, dynamic> data) {
    validateSectionStructure(data);
    final AppSettingsController appSettings = Get.find<AppSettingsController>();
    appSettings.fromJson(Map<String, dynamic>.from(data['app'] ?? {}));

    final Map<String, dynamic>? platformSettings = data.containsKey('platformSettings')
        ? parsePlatformSettings(data['platformSettings'])
        : null;
    final Map<String, dynamic>? hiddenAngelState = data.containsKey(hiddenAngelSection)
        ? parseHiddenAngelState(data[hiddenAngelSection])
        : null;
    if (platformSettings != null) {
      // 旧备份把解锁标记与插件状态放在 platformSettings 里，继续兼容恢复。
      final Object? legacyVisible = platformSettings['angelPluginOptionVisible'];
      if (legacyVisible is bool) {
        appSettings.angelPluginOptionVisible.v = legacyVisible;
      }
      final Object? legacyAngelPlugins = platformSettings['angelPlugins'];
      if (legacyAngelPlugins != null) {
        AngelPluginBackup.importState(legacyAngelPlugins);
      }
    }
    if (hiddenAngelState != null) {
      // 隐藏分区在旧备份兼容字段之后写入，以新备份的值为准。
      _importHiddenAngelState(hiddenAngelState);
    }

    Get.find<ThemeSettingsController>().fromJson(Map<String, dynamic>.from(data['theme'] ?? {}));

    Get.find<RoomCardSettingsController>().fromJson(Map<String, dynamic>.from(data['roomCard'] ?? {}));

    Get.find<FontSettingsController>().fromJson(Map<String, dynamic>.from(data['font'] ?? {}));

    Get.find<PlayerSettingsController>().fromJson(Map<String, dynamic>.from(data['player'] ?? {}));

    Get.find<DanmakuSettingsController>().fromJson(Map<String, dynamic>.from(data['danmaku'] ?? {}));

    Get.find<VolumeSettingsController>().fromJson(Map<String, dynamic>.from(data['volume'] ?? {}));

    final FavoriteRoomController favorites = Get.find<FavoriteRoomController>();
    favorites.fromJson(Map<String, dynamic>.from(data['favorite'] ?? {}));
    if (platformSettings != null) {
      favorites.restorePlatformDisplay(
        hotAreasList: platformSettings['hotAreasList'] as List<String>,
        hiddenPlatformIds: platformSettings['hiddenPlatformIds'] as List<String>,
        preferPlatform: platformSettings['preferPlatform'] as String,
      );
    }

    Get.find<HistoryController>().fromJson(Map<String, dynamic>.from(data['history'] ?? {}));

    if (data.containsKey('webdav')) {
      Get.find<WebDavController>().fromJson(Map<String, dynamic>.from(data['webdav'] ?? {}));
    }

    Get.find<IptvSettingsController>().fromJson(Map<String, dynamic>.from(data['iptv'] ?? {}));

    if (data.containsKey('cookie')) {
      Get.find<CookieSettingsController>().fromJson(Map<String, dynamic>.from(data['cookie'] ?? {}));
    }

    Get.find<ProxySettingsController>().fromJson(Map<String, dynamic>.from(data['proxy'] ?? {}));

    // Normalize both the old flat PiP rectangle and the former player-owned
    // rememberPipPosition flag before importing the current window settings.
    Get.find<WindowSizeController>().fromJson(WindowSizeController.extractConfig(data));

    Get.find<ExitSettingsController>().fromJson(Map<String, dynamic>.from(data['exit'] ?? {}));

    Get.find<StartupController>().fromJson(Map<String, dynamic>.from(data['startup'] ?? {}));

    Get.find<RefreshConfigController>().fromJson(Map<String, dynamic>.from(data['refresh'] ?? {}));

    Get.find<PageSettingsController>().fromJson(Map<String, dynamic>.from(data['page'] ?? {}));

    // Only when present: a backup taken before the background feature existed
    // must not wipe the wallpaper the device is using.
    if (data.containsKey('background')) {
      Get.find<BackgroundController>().fromJson(Map<String, dynamic>.from(data['background'] ?? {}));
    }

    _importBrowserSections(data);
    _importPlatformFeatureSections(data);
    _importAdditionalSections(data);

    if (!Get.isRegistered<TagManagementController>()) {
      Get.put(TagManagementController());
    }

    final tagsData = data['tags'];
    if (tagsData is Map) {
      Get.find<TagManagementController>().importFromJson(Map<String, dynamic>.from(tagsData));
    }
  }

  /// 站点浏览器分区：每条都只在备份里真的存在时才覆盖。
  void _importBrowserSections(Map<String, dynamic> data) {
    if (data['browserSettings'] is Map) {
      _ensureBrowser(BrowserSettingsController.new).fromJson(Map<String, dynamic>.from(data['browserSettings'] as Map));
    }
    if (data['browserBookmarks'] is Map) {
      _ensureBrowser(WebBookmarkController.new).fromJson(Map<String, dynamic>.from(data['browserBookmarks'] as Map));
    }
    if (data['browserSites'] is Map) {
      _ensureBrowser(BrowserSiteController.new).fromJson(Map<String, dynamic>.from(data['browserSites'] as Map));
    }
    if (data['browserHistory'] is Map) {
      _ensureBrowser(BrowserHistoryController.new).fromJson(Map<String, dynamic>.from(data['browserHistory'] as Map));
    }
  }

  /// 录制、本地互动与浏览器下载记录只在出现在备份里时覆盖。
  void _importAdditionalSections(Map<String, dynamic> data) {
    if (data.containsKey('recorder')) {
      RecorderBackup.importState(data['recorder']);
    }
    if (data.containsKey('localInteraction')) {
      LocalInteractionBackup.importState(data['localInteraction']);
    }
    if (data.containsKey('browserDownloads')) {
      BrowserDownloadBackup.importState(data['browserDownloads']);
    }
  }

  /// 分区显隐与映射合集只在本节真的出现在备份里时才覆盖。
  void _importPlatformFeatureSections(Map<String, dynamic> data) {
    if (data.containsKey('areaVisibility')) {
      AreaVisibilityStore.instance.importState(data['areaVisibility']);
    }
    if (data.containsKey('areaCoverMapping')) {
      _importAreaCoverMapping(data['areaCoverMapping']);
    }
  }

  static void _importAreaCoverMapping(Object? raw) {
    final Map<String, dynamic> parsed = parseAreaCoverMapping(raw);
    AreaCoverOverrideStore.instance.importState(raw);
    final Object? coverPack = parsed['coverPack'];
    if (coverPack is! Map) return;
    final String activeId = coverPack['activeId'] as String? ?? '';
    final String manifest = coverPack['manifest'] as String? ?? '';
    final int updatedAt = coverPack['updatedAt'] as int? ?? 0;
    unawaited(
      HivePrefUtil.setPrefs(<String, dynamic>{
        _coverPackActiveKey: activeId,
        _coverPackCacheKey: manifest,
        _coverPackUpdatedAtKey: updatedAt,
      }),
    );
    AreaCoverPackStore.instance.restoreFromBackup(activeId: activeId, manifest: manifest, updatedAt: updatedAt);
  }

  /// 浏览器控制器平时按需创建，备份/恢复时需要确保它们已经注册。
  static T _ensureBrowser<T extends GetxController>(T Function() create) {
    if (Get.isRegistered<T>()) return Get.find<T>();
    return Get.put(create());
  }

  /// Reject malformed sections before any controller persists an earlier one.
  /// Missing/null sections keep their historical default-import behavior.
  static void validateSectionStructure(Map<String, dynamic> data) {
    const sections = <String>[
      'app',
      'theme',
      'roomCard',
      'font',
      'player',
      'danmaku',
      'volume',
      'favorite',
      'history',
      'platformSettings',
      'areaVisibility',
      'areaCoverMapping',
      'webdav',
      'iptv',
      'cookie',
      'proxy',
      'windowSize',
      'exit',
      'startup',
      'refresh',
      'page',
      'background',
      'browserSettings',
      'browserBookmarks',
      'browserSites',
      'browserHistory',
      'browserDownloads',
      'recorder',
      'localInteraction',
      'iptvDatabase',
      'tags',
    ];
    for (final name in sections) {
      final section = data[name];
      if (section == null) continue;
      if (section is! Map || section.keys.any((key) => key is! String)) {
        throw FormatException('Invalid backup section: $name');
      }
    }
    if (data['platformSettings'] != null) parsePlatformSettings(data['platformSettings']);
    if (data[hiddenAngelSection] != null) parseHiddenAngelState(data[hiddenAngelSection]);
    if (data['areaVisibility'] != null) AreaVisibilityStore.validateState(data['areaVisibility']);
    if (data['areaCoverMapping'] != null) parseAreaCoverMapping(data['areaCoverMapping']);
    if (data['recorder'] is Map) {
      RecorderBackup.parseConfig(Map<String, dynamic>.from(data['recorder'] as Map));
    }
    if (data['localInteraction'] is Map) {
      LocalInteractionBackup.parseConfig(Map<String, dynamic>.from(data['localInteraction'] as Map));
    }
    if (data['browserDownloads'] is Map) {
      BrowserDownloadBackup.parseConfig(Map<String, dynamic>.from(data['browserDownloads'] as Map));
    }
    if (data['iptvDatabase'] is Map) {
      IptvDatabaseBackup.parseConfig(Map<String, dynamic>.from(data['iptvDatabase'] as Map));
    }
  }

  static Map<String, dynamic> parsePlatformSettings(Object? raw) {
    if (raw is! Map || raw.keys.any((Object? key) => key is! String)) {
      throw const FormatException('Invalid backup section: platformSettings');
    }
    final Object? hotAreasList = raw['hotAreasList'];
    final Object? hiddenPlatformIds = raw['hiddenPlatformIds'];
    final Object? preferPlatform = raw['preferPlatform'];
    final Object? angelPluginOptionVisible = raw['angelPluginOptionVisible'];
    final Object? angelPlugins = raw['angelPlugins'];
    if (hotAreasList is! List || hotAreasList.any((Object? item) => item is! String)) {
      throw const FormatException('Invalid backup field: hotAreasList');
    }
    if (hiddenPlatformIds is! List || hiddenPlatformIds.any((Object? item) => item is! String)) {
      throw const FormatException('Invalid backup field: hiddenPlatformIds');
    }
    if (preferPlatform is! String || preferPlatform.trim().isEmpty) {
      throw const FormatException('Invalid backup field: preferPlatform');
    }
    if (angelPluginOptionVisible != null && angelPluginOptionVisible is! bool) {
      throw const FormatException('Invalid backup field: angelPluginOptionVisible');
    }
    Map<String, dynamic>? parsedAngelPlugins;
    if (angelPlugins != null) {
      parsedAngelPlugins = AngelPluginBackup.parseState(angelPlugins);
    }
    return <String, dynamic>{
      'hotAreasList': List<String>.from(hotAreasList.cast<String>()),
      'hiddenPlatformIds': List<String>.from(hiddenPlatformIds.cast<String>()),
      'preferPlatform': preferPlatform,
      'angelPluginOptionVisible': ?angelPluginOptionVisible,
      'angelPlugins': ?parsedAngelPlugins,
    };
  }

  void _importLegacy(Map<String, dynamic> data) {
    Get.find<AppSettingsController>().fromJson(data);
    Get.find<ThemeSettingsController>().fromJson(data);
    Get.find<RoomCardSettingsController>().fromJson(data);
    Get.find<FontSettingsController>().fromJson(data);
    Get.find<PlayerSettingsController>().fromJson(data);
    Get.find<DanmakuSettingsController>().fromJson(data);
    Get.find<VolumeSettingsController>().fromJson(data);
    Get.find<FavoriteRoomController>().fromJson(data);
    Get.find<HistoryController>().fromJson(data);
    Get.find<WebDavController>().fromJson(data);
    Get.find<IptvSettingsController>().fromJson(data);
    Get.find<CookieSettingsController>().fromJson(data);
    Get.find<ProxySettingsController>().fromJson(data);
    Get.find<WindowSizeController>().fromJson(data);
    Get.find<ExitSettingsController>().fromJson(data);
    Get.find<StartupController>().fromJson(data);
    Get.find<RefreshConfigController>().fromJson(data);
    Get.find<PageSettingsController>().fromJson(data);
    if (!Get.isRegistered<TagManagementController>()) {
      Get.put(TagManagementController());
    }

    final legacyTags = data['custom_tags_data'];
    if (legacyTags is Map) {
      Get.find<TagManagementController>().importFromJson(Map<String, dynamic>.from(legacyTags));
    }
  }

  Future<bool> backup(File file, {Iterable<String>? sections}) async {
    return _writeBackup(file, exportAllSettings(sections: sections));
  }

  /// 鸿蒙目录选择器返回的是文档 URI，无法用 dart:io 直接写文件。
  Future<bool> backupToDirectory(String directory, String fileName, {Iterable<String>? sections}) async {
    final data = exportAllSettings(sections: sections);
    if (directory.startsWith('file://')) {
      final content = const JsonEncoder.withIndent('  ').convert(data);
      return FileSystemBridge.writeTextFile(directory: directory, fileName: fileName, content: content);
    }
    return _writeBackup(File('$directory/$fileName'), data);
  }

  Future<bool> _writeBackup(File file, Map<String, dynamic> data) async {
    final staged = File('${file.path}.part');
    final previous = File('${file.path}.previous');
    try {
      if (!await file.parent.exists()) await file.parent.create(recursive: true);

      // Recover an interrupted replacement before starting a new one.
      if (await previous.exists()) {
        if (await file.exists()) {
          await previous.delete();
        } else {
          await previous.rename(file.path);
        }
      }
      if (await staged.exists()) await staged.delete();
      await staged.writeAsString(const JsonEncoder.withIndent('  ').convert(data), flush: true);

      final hadPrevious = await file.exists();
      if (hadPrevious) await file.rename(previous.path);
      try {
        await staged.rename(file.path);
      } catch (_) {
        if (hadPrevious && await previous.exists() && !await file.exists()) {
          await previous.rename(file.path);
        }
        rethrow;
      }
      if (await previous.exists()) {
        try {
          await previous.delete();
        } catch (_) {
          // The completed backup is authoritative; stale rollback cleanup is
          // retried by the next backup targeting the same path.
        }
      }
      return true;
    } catch (_) {
      try {
        if (await staged.exists()) await staged.delete();
      } catch (_) {}
      return false;
    }
  }

  Future<void> restoreAllSettings(Map<String, dynamic> data, {Iterable<String>? sections}) async {
    if (data['backupScope'] == 'favorites') {
      throw const FormatException('Favorites-only backup requires favorites restore');
    }
    lastRestoreResetAttachments.v = false;
    await _persistRestore(() => importAllSettings(data, sections: sections));
    final Map<String, dynamic> filtered = filterBackupSections(data, sections);
    if (Sites.supportsIptv && filtered.containsKey('iptvDatabase')) {
      await IptvDatabaseBackup.restoreState(filtered['iptvDatabase']);
    }
    lastRestoreResetAttachments.v = await _repairMissingAttachmentsAfterRestore();
  }

  /// 本地背景/壁纸文件与自定义字体文件不随备份打包；恢复后本机缺失时回退默认。
  Future<bool> _repairMissingAttachmentsAfterRestore() async {
    bool repaired = false;
    if (Get.isRegistered<BackgroundController>()) {
      final BackgroundController background = Get.find<BackgroundController>();
      final state = background.state;
      if (state.isImage && state.imagePath.isNotEmpty && !File(state.imagePath).existsSync()) {
        background.setNone();
        repaired = true;
      } else if (state.isVideo && state.videoPath.isNotEmpty && !File(state.videoPath).existsSync()) {
        background.setNone();
        repaired = true;
      }
    }
    if (Get.isRegistered<FontSettingsController>()) {
      try {
        if (await Get.find<FontSettingsController>().repairMissingAttachmentsAfterRestore()) {
          repaired = true;
        }
      } catch (_) {}
    }
    return repaired;
  }

  Future<void> _persistRestore(void Function() restore) async {
    if (_restoreInProgress) throw StateError('A settings restore is already running');
    final previous = exportAllSettings(includeSensitiveData: true);
    _restoreInProgress = true;
    try {
      await HivePrefUtil.persistBatch(restore);
    } catch (_) {
      try {
        // Restore the complete in-memory controller graph as well as storage.
        // This also covers failures thrown after an earlier controller already
        // notified its observers during an otherwise valid import.
        await HivePrefUtil.persistBatch(() => importAllSettings(previous));
      } catch (_) {
        // Preserve the original restore failure for the caller. A later app
        // startup still reads the last successfully committed Hive snapshot.
      }
      rethrow;
    } finally {
      _restoreInProgress = false;
    }
  }

  Future<bool> recover(File file, {Iterable<String>? sections}) async {
    try {
      final json = await file.readAsString();
      final data = jsonDecode(json);

      if (data is! Map<String, dynamic>) {
        return false;
      }

      await restoreAllSettings(data, sections: sections);

      return true;
    } catch (_) {
      return false;
    }
  }

  /// Imports the settings a new Windows window received from its launcher,
  /// then removes the temporary file and its folder.
  Future<bool> recoverAndDelete(File file) async {
    try {
      if (!await file.exists()) {
        return false;
      }
      final json = await file.readAsString();
      final data = jsonDecode(json);
      if (data is! Map<String, dynamic>) {
        return false;
      }
      importAllSettings(data);
      if (Sites.supportsIptv && data['iptvDatabase'] is Map) {
        try {
          await IptvDatabaseBackup.restoreState(data['iptvDatabase']);
        } catch (_) {}
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      try {
        if (await file.exists()) {
          await file.delete();
        }
        final parent = file.parent;
        if (await parent.exists()) {
          try {
            await parent.delete();
          } catch (_) {}
        }
      } catch (_) {}
    }
  }

  Map<String, dynamic> exportToTVSettings({bool includeSensitiveData = true, Iterable<String>? sections}) {
    final selected = sections?.toSet();
    bool wanted(String name) => selected == null || selected.contains(name);

    final data = <String, dynamic>{};
    if (wanted('danmaku')) data.addAll(Get.find<DanmakuSettingsController>().toJson());
    if (wanted('favorite')) data.addAll(Get.find<FavoriteRoomController>().toJson());
    if (wanted('history')) data.addAll(Get.find<HistoryController>().toJson());
    if (wanted('iptv')) {
      data['customIptvUserAgent'] = Get.find<IptvSettingsController>().toJson()['customIptvUserAgent'];
    }
    if (includeSensitiveData && wanted('cookie')) {
      data.addAll(Get.find<CookieSettingsController>().toJson());
    }
    return data;
  }
}
