import 'dart:io';
import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/platform_utils.dart';
import 'package:livepool/core/consts/app_consts.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/core/consts/platform_ids.dart';

class AppSettingsController extends GetxController {
  static const int maxSleepMinutes = 525600;
  static const List<String> defaultRealOnlinePlatforms = [
    PlatformIds.douyin,
    PlatformIds.kuaishou,
    PlatformIds.cc,
    PlatformIds.twitch,
    PlatformIds.soop,
    PlatformIds.acfun,
    PlatformIds.picarto,
    PlatformIds.twitcasting,
  ];

  Worker? _refreshRateModeWorker;
  Worker? _realOnlinePlatformsWorker;

  static AppRefreshRateMode _legacyRefreshRateMode(Object? enabled) {
    return enabled == true ? AppRefreshRateMode.balanced : AppRefreshRateMode.powerSaving;
  }

  static AppRefreshRateMode refreshRateModeFromConfig(Map<String, dynamic> json) {
    if (json.containsKey('refreshRateMode')) {
      return AppRefreshRateMode.parse(json['refreshRateMode']);
    }
    return _legacyRefreshRateMode(json['enableHighRefreshRate']);
  }

  static String _initialRefreshRateMode() {
    final stored = HivePrefUtil.getString('refreshRateMode');
    if (stored != null) return AppRefreshRateMode.parse(stored).storageValue;
    return _legacyRefreshRateMode(HivePrefUtil.getBool('enableHighRefreshRate')).storageValue;
  }

  final RxBool enableDenseFavorites = hiveBool('enableDenseFavorites', true);

  /// 关注页内容显示方式：list（设计图列表行）/ grid（双列卡片）。
  final RxString favoriteRoomViewMode = hiveString('favoriteRoomViewMode', 'list');

  void toggleFavoriteRoomViewMode() {
    favoriteRoomViewMode.value = favoriteRoomViewMode.value == 'list' ? 'grid' : 'list';
  }

  final RxBool enableBackgroundPlay = hiveBool('enableBackgroundPlay', false);
  final RxBool enableAsmrSleepMode = hiveBool('enableAsmrSleepMode', false);
  final RxInt asmrSleepMinutes = hiveInt('asmrSleepMinutes', 60);
  final RxBool enableScreenKeepOn = hiveBool('enableScreenKeepOn', true);
  // 自动更新功能已全局关闭，默认保持关闭且不从历史配置中恢复为开启。
  final RxBool enableAutoCheckUpdate = hiveBool('enableAutoCheckUpdate', false);
  final RxBool useGitHubOriginForUpdates = hiveBool('useGitHubOriginForUpdates', false);
  final RxBool enableFullScreenDefault = hiveBool('enableFullScreenDefault', false);
  final RxBool showSplashPage = hiveBool('showSplashPage', true);
  late final RxString refreshRateModeName = hiveString('refreshRateMode', _initialRefreshRateMode());
  final RxBool preferRealOnlineCounts = hiveBool('preferRealOnlineCounts', false);
  late final RxList<String> realOnlinePlatforms = hiveStringList('realOnlinePlatforms', defaultRealOnlinePlatforms);
  final RxInt audienceMetricMigration = hiveInt('audienceMetricMigration', 0);
  // 鸿蒙版把默认底部导航顺序改为 热门→分区→关注→录制。旧版本安装里
  // Hive 已存了旧顺序，这里只升级"仍是旧默认排列"的安装；用户自己拖过
  // 顺序就不动，避免覆盖其设置。
  final RxInt menuOrderMigration = hiveInt('menuOrderMigration', 0);
  // These entry points existed before they became configurable upstream.
  // Defaulting missing keys to true keeps upgrades feature-compatible while
  // still allowing users to hide either entry explicitly.
  final RxBool enableMultiView = hiveBool('enableMultiView', true);
  final RxBool enableNewWindowPlay = hiveBool('enableNewWindowPlay', true);

  /// 开播提醒：关注页刷新发现新增开播时发送本地通知，默认关闭。
  final RxBool enableLiveStartNotification = hiveBool('enableLiveStartNotification', false);

  /// 「设置 → 平台显示与授权 → Angel 插件」入口是否已解锁。
  ///
  /// 默认隐藏；在「我的」页身份卡的应用名称上连续点击 [angelPluginUnlockTapCount]
  /// 次后才会显示并持久化。未解锁时 Angel 插件平台也不出现在平台显示、首选
  /// 直播平台和关注列表中。
  static const String angelPluginOptionStorageKey = 'angelPluginOptionVisible';
  static const int angelPluginUnlockTapCount = 7;
  final RxBool angelPluginOptionVisible = hiveBool(angelPluginOptionStorageKey, false);
  int _angelPluginUnlockTapCount = 0;

  void revealAngelPluginOption() {
    if (angelPluginOptionVisible.value) return;
    angelPluginOptionVisible.value = true;
  }

  /// 记录一次应用名称上的隐藏点击；第 7 次时立即解锁并返回 true。
  bool recordAngelPluginUnlockTap() {
    if (angelPluginOptionVisible.value) return false;
    _angelPluginUnlockTapCount++;
    if (_angelPluginUnlockTapCount < angelPluginUnlockTapCount) return false;
    _angelPluginUnlockTapCount = 0;
    revealAngelPluginOption();
    return true;
  }

  AppRefreshRateMode get refreshRateMode => AppRefreshRateMode.parse(refreshRateModeName.v);

  void setRefreshRateMode(AppRefreshRateMode mode) {
    refreshRateModeName.v = mode.storageValue;
  }

  late final RxList<String> savedMenuIds = hiveStringList('savedMenuIds', HomeMenu.defaultIds);

  @override
  void onInit() {
    super.onInit();
    enableAutoCheckUpdate.v = false;
    final normalizedMenus = normalizeMenuIds(savedMenuIds.v);
    if (!listEquals(savedMenuIds.v, normalizedMenus)) savedMenuIds.v = normalizedMenus;
    if (menuOrderMigration.v < 1) {
      const legacyDefaultOrder = ['favorites', 'popular', 'areas', 'record'];
      // 上面已经归一化过，末尾会带上固定的 settings，比较时先排除它。
      final orderedIds = savedMenuIds.v.where((id) => id != HomeMenu.settings.id).toList();
      if (listEquals(orderedIds, legacyDefaultOrder)) {
        savedMenuIds.v = HomeMenu.defaultIds;
      }
      menuOrderMigration.v = 1;
    }
    if (audienceMetricMigration.v < 1) {
      if (!realOnlinePlatforms.contains('twitch')) realOnlinePlatforms.add('twitch');
      audienceMetricMigration.v = 1;
    }
    if (audienceMetricMigration.v < 2) {
      if (!realOnlinePlatforms.contains('soop')) realOnlinePlatforms.add('soop');
      audienceMetricMigration.v = 2;
    }
    if (audienceMetricMigration.v < 3) {
      if (!realOnlinePlatforms.contains(PlatformIds.acfun)) realOnlinePlatforms.add(PlatformIds.acfun);
      audienceMetricMigration.v = 3;
    }
    if (audienceMetricMigration.v < 4) {
      if (!realOnlinePlatforms.contains(PlatformIds.picarto)) realOnlinePlatforms.add(PlatformIds.picarto);
      audienceMetricMigration.v = 4;
    }
    if (audienceMetricMigration.v < 5) {
      if (!realOnlinePlatforms.contains(PlatformIds.twitcasting)) realOnlinePlatforms.add(PlatformIds.twitcasting);
      audienceMetricMigration.v = 5;
    }
    if (audienceMetricMigration.v < 6) {
      // v6 enabled OPENREC, retired in 3.2.8.
      audienceMetricMigration.v = 6;
    }
    if (audienceMetricMigration.v < 7) {
      // v7 enabled TTingLive, retired in 3.2.8.
      audienceMetricMigration.v = 7;
    }
    _repairRealOnlinePlatforms();
    _realOnlinePlatformsWorker = ever<List<String>>(realOnlinePlatforms, (_) => _repairRealOnlinePlatforms());
    if (Platform.isAndroid || Platform.isWindows) {
      // Persist the migrated value once so later upgrades no longer depend on
      // the legacy boolean. Existing `true` maps to balanced; a fresh install
      // starts in power-saving mode.
      if (!HivePrefUtil.containsKey('refreshRateMode')) {
        unawaited(HivePrefUtil.setString('refreshRateMode', refreshRateMode.storageValue));
      }
    }
    if (Platform.isAndroid || PlatformUtils.isOhos) {
      AdaptiveRefreshRateController.setMode(refreshRateMode);
      _refreshRateModeWorker = ever<String>(
        refreshRateModeName,
        (value) => AdaptiveRefreshRateController.setMode(AppRefreshRateMode.parse(value)),
      );
      if (PlatformUtils.isOhos) {
        // 鸿蒙桥接负责读取屏幕信息并应用帧率请求；启动时先拿一次，
        // 设置页进入时即可展示当前/最高 Hz，不必等首次切换。
        unawaited(DisplayModeService.refreshInfo());
      }
    } else if (Platform.isWindows) {
      // Flutter follows the active Windows monitor's vsync. The native runner
      // reports that monitor's current/supported modes and pushes updates when
      // the window moves between displays or Windows changes display mode.
      unawaited(DisplayModeService.refreshInfo());
    }
  }

  List<String> get resolvedRealOnlinePlatforms => normalizeRealOnlinePlatforms(realOnlinePlatforms);

  void _repairRealOnlinePlatforms() {
    final normalized = resolvedRealOnlinePlatforms;
    if (!listEquals(realOnlinePlatforms, normalized)) {
      realOnlinePlatforms.v = normalized;
    }
  }

  static List<String> normalizeRealOnlinePlatforms(Iterable<String> platforms) {
    return platforms
        .map((platform) => platform.trim().toLowerCase())
        .where((platform) => LiveRoom.audienceCapabilityFor(platform).supportsConcurrentOnline)
        .toSet()
        .toList();
  }

  static List<String> normalizeMenuIds(Iterable<String> menuIds) {
    final supported = HomeMenu.values.where((menu) => !menu.isPinned).map((menu) => menu.id).toSet();
    final normalized = <String>[];
    for (final rawId in menuIds) {
      final id = rawId.trim().toLowerCase();
      // 固定栏目由下面统一追加，无论历史存档里排在哪儿都不会留在原位置。
      if (HomeMenu.fromId(id)?.isPinned ?? false) continue;
      if (supported.contains(id) && !normalized.contains(id)) normalized.add(id);
    }
    if (normalized.isEmpty || normalized.every((id) => id == HomeMenu.browser.id)) {
      normalized.add(HomeMenu.popular.id);
    }
    normalized.add(HomeMenu.settings.id);
    return normalized;
  }

  @override
  void onClose() {
    _refreshRateModeWorker?.dispose();
    _refreshRateModeWorker = null;
    _realOnlinePlatformsWorker?.dispose();
    _realOnlinePlatformsWorker = null;
    super.onClose();
  }

  void toggleMenuVisibility(HomeMenu menu, bool visible) {
    // 设置是固定入口，隐藏它会让「关于 / 历史 / 备份 / 社区」全部失联。
    if (menu.isPinned) return;
    final current = normalizeMenuIds(savedMenuIds.v);
    if (visible) {
      if (!current.contains(menu.id)) current.insert(current.length - 1, menu.id);
    } else {
      if (current.length <= 2 && current.contains(menu.id)) {
        return;
      }
      current.removeWhere((id) => id == menu.id);
    }
    savedMenuIds.v = current;
  }

  bool isRealOnlineEnabledFor(String? platform) => resolvedRealOnlinePlatforms.contains(platform?.trim().toLowerCase());

  void setRealOnlineEnabledFor(String platform, bool enabled) {
    final normalized = platform.trim().toLowerCase();
    if (!LiveRoom.audienceCapabilityFor(normalized).supportsConcurrentOnline) return;
    final next = resolvedRealOnlinePlatforms;
    if (enabled) {
      if (!next.contains(normalized)) next.add(normalized);
    } else {
      next.remove(normalized);
    }
    realOnlinePlatforms.v = next;
  }

  // ======================
  // ======================
  Map<String, dynamic> toJson() {
    return {
      'enableDenseFavorites': enableDenseFavorites.v,
      'favoriteRoomViewMode': favoriteRoomViewMode.v,
      'enableBackgroundPlay': enableBackgroundPlay.v,
      'enableAsmrSleepMode': enableAsmrSleepMode.v,
      'asmrSleepMinutes': asmrSleepMinutes.v,
      'enableScreenKeepOn': enableScreenKeepOn.v,
      'enableAutoCheckUpdate': false,
      'useGitHubOriginForUpdates': useGitHubOriginForUpdates.v,
      'enableFullScreenDefault': enableFullScreenDefault.v,
      'showSplashPage': showSplashPage.v,
      'refreshRateMode': refreshRateMode.storageValue,
      'enableHighRefreshRate': refreshRateMode != AppRefreshRateMode.powerSaving,
      'preferRealOnlineCounts': preferRealOnlineCounts.v,
      'realOnlinePlatforms': resolvedRealOnlinePlatforms,
      'savedMenuIds': savedMenuIds.v,
      'enableMultiView': enableMultiView.v,
      'enableNewWindowPlay': enableNewWindowPlay.v,
    };
  }

  /// Parse the complete section without notifying observers or persisting values.
  static Map<String, dynamic> parseConfig(Map<String, dynamic> json) {
    T typed<T>(dynamic value) => value as T;
    return {
      'refreshRateMode': refreshRateModeFromConfig(json),
      'enableDenseFavorites': typed<bool>(json['enableDenseFavorites'] ?? true),
      'favoriteRoomViewMode': <String>['list', 'grid'].contains(json['favoriteRoomViewMode'])
          ? typed<String>(json['favoriteRoomViewMode'])
          : 'list',
      'enableBackgroundPlay': typed<bool>(json['enableBackgroundPlay'] ?? false),
      'enableAsmrSleepMode': typed<bool>(json['enableAsmrSleepMode'] ?? false),
      'asmrSleepMinutes': typed<int>(
        (((json['asmrSleepMinutes'] as num?)?.toInt() ?? 60).clamp(1, maxSleepMinutes)).toInt(),
      ),
      'enableScreenKeepOn': typed<bool>(json['enableScreenKeepOn'] ?? true),
      'enableAutoCheckUpdate': false,
      'useGitHubOriginForUpdates': typed<bool>(json['useGitHubOriginForUpdates'] ?? false),
      'enableFullScreenDefault': typed<bool>(json['enableFullScreenDefault'] ?? false),
      'showSplashPage': typed<bool>(json['showSplashPage'] ?? true),
      'preferRealOnlineCounts': typed<bool>(json['preferRealOnlineCounts'] ?? false),
      'realOnlinePlatforms': typed<List<String>>(
        normalizeRealOnlinePlatforms(List<String>.from(json['realOnlinePlatforms'] ?? defaultRealOnlinePlatforms)),
      ),
      'savedMenuIds': typed<List<String>>(
        normalizeMenuIds(List<String>.from(json['savedMenuIds'] ?? HomeMenu.defaultIds)),
      ),
      'enableMultiView': typed<bool>(json['enableMultiView'] ?? true),
      'enableNewWindowPlay': typed<bool>(json['enableNewWindowPlay'] ?? true),
    };
  }

  void fromJson(Map<String, dynamic> json) {
    final parsed = parseConfig(json);
    enableDenseFavorites.v = parsed['enableDenseFavorites'];
    favoriteRoomViewMode.v = parsed['favoriteRoomViewMode'];
    enableBackgroundPlay.v = parsed['enableBackgroundPlay'];
    enableAsmrSleepMode.v = parsed['enableAsmrSleepMode'];
    asmrSleepMinutes.v = parsed['asmrSleepMinutes'];
    enableScreenKeepOn.v = parsed['enableScreenKeepOn'];
    enableAutoCheckUpdate.v = false;
    useGitHubOriginForUpdates.v = parsed['useGitHubOriginForUpdates'];
    enableFullScreenDefault.v = parsed['enableFullScreenDefault'];
    showSplashPage.v = parsed['showSplashPage'];
    setRefreshRateMode(parsed['refreshRateMode']);
    preferRealOnlineCounts.v = parsed['preferRealOnlineCounts'];
    realOnlinePlatforms.v = parsed['realOnlinePlatforms'];
    _repairRealOnlinePlatforms();
    savedMenuIds.v = parsed['savedMenuIds'];
    enableMultiView.v = parsed['enableMultiView'];
    enableNewWindowPlay.v = parsed['enableNewWindowPlay'];
  }

  static Map<String, dynamic> extractConfig(Map<String, dynamic>? rootConfig) {
    final app = rootConfig?['app'] as Map<String, dynamic>? ?? {};
    return {
      'enableDenseFavorites': app['enableDenseFavorites'] ?? true,
      'favoriteRoomViewMode': <String>['list', 'grid'].contains(app['favoriteRoomViewMode'])
          ? app['favoriteRoomViewMode']
          : 'list',
      'enableBackgroundPlay': app['enableBackgroundPlay'] ?? false,
      'enableAsmrSleepMode': app['enableAsmrSleepMode'] ?? false,
      'asmrSleepMinutes': (((app['asmrSleepMinutes'] as num?)?.toInt() ?? 60).clamp(1, maxSleepMinutes)).toInt(),
      'enableScreenKeepOn': app['enableScreenKeepOn'] ?? true,
      'enableAutoCheckUpdate': false,
      'useGitHubOriginForUpdates': app['useGitHubOriginForUpdates'] ?? false,
      'enableFullScreenDefault': app['enableFullScreenDefault'] ?? false,
      'showSplashPage': app['showSplashPage'] ?? true,
      'refreshRateMode': refreshRateModeFromConfig(app).storageValue,
      'enableHighRefreshRate': refreshRateModeFromConfig(app) != AppRefreshRateMode.powerSaving,
      'preferRealOnlineCounts': app['preferRealOnlineCounts'] ?? false,
      'realOnlinePlatforms': normalizeRealOnlinePlatforms(
        List<String>.from(app['realOnlinePlatforms'] ?? defaultRealOnlinePlatforms),
      ),
      'savedMenuIds': normalizeMenuIds(
        List<String>.from(app['savedMenuIds'] ?? HomeMenu.values.map((menu) => menu.id).toList()),
      ),
      'enableMultiView': app['enableMultiView'] ?? true,
      'enableNewWindowPlay': app['enableNewWindowPlay'] ?? true,
    };
  }

  static Map<String, dynamic> mergeConfig(Map<String, dynamic> rootConfig, Map<String, dynamic> updateFields) {
    final app = Map<String, dynamic>.from(rootConfig['app'] ?? {});
    updateFields.forEach((k, v) => app[k] = v);
    rootConfig['app'] = app;
    return rootConfig;
  }
}
