import 'dart:convert';

import 'package:livepool/core/index.dart';
import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:livepool/core/config/migrations/backup_migration_util.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/core/utils/event_bus.dart';
import 'package:livepool/plugins/angel/site/xiaoxinxin_room_identity.dart';
import 'package:synchronized/synchronized.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';

/// 只保留「平台显示」中打开的平台下的关注直播间。
///
/// 平台字段缺失的旧数据不隐藏，避免误伤；隐藏平台的关注记录本身仍保留。
List<LiveRoom> favoriteRoomsOnShownPlatforms(Iterable<LiveRoom> rooms, Iterable<String> shownPlatformIds) {
  final Set<String> shown = shownPlatformIds
      .map((String id) => id.trim().toLowerCase())
      .where((String id) => id.isNotEmpty)
      .toSet();
  return rooms
      .where((LiveRoom room) {
        final String platformId = room.normalizedPlatformId;
        return platformId.isEmpty || shown.contains(platformId);
      })
      .toList(growable: false);
}

class FavoriteRoomController extends GetxController {
  static FavoriteRoomController get to => Get.find();
  static const int maxShieldKeywordLength = 40;

  /// Hard cap on favourite areas per platform.
  ///
  /// The favourites page is a dense grid of square cards. Without a ceiling an
  /// enthusiastic user turns it back into the directory it was meant to replace,
  /// so the store refuses growth beyond this budget.
  static const int maxFavoriteAreasPerPlatform = 8;
  static const String _favoriteRoomsStorageKey = 'favoriteRooms';
  static const String _favoriteAreasStorageKey = 'favoriteAreas';

  final Lock _favoriteMutationLock = Lock();

  final RxList<String> shieldList = hiveStringList('shieldList', <String>[]);

  final RxList<String> blockedDanmakuUsers = hiveStringList('blockedDanmakuUsers', <String>[]);

  /// 「重点关注」的房间，按 `platform:roomId` 存。
  ///
  /// 只挑一部分关注主播置为重点关注，关注页顶部的头像横排只画这一批，所以这里
  /// 存的是整个关注集合的**子集**；取消关注时由 [removeRoom] 顺手清掉，避免留下
  /// 指向已不存在的房间的孤儿键。顺序即用户点选顺序，横排按它排。
  final RxList<String> importantRoomKeys = hiveStringList('importantRoomKeys', <String>[]);

  final RxList<String> hotAreasList = hiveStringList('hotAreasList', Sites.defaultEnabledSiteIds);

  /// 在「平台显示」里明确关掉的平台 id。只记录插件平台：内置平台不在启动扫描里，
  /// 关掉后本来就不会自己回来；插件平台每次启动都会被 addRuntimeSites 重新补进
  /// hotAreasList，必须独立记住「这是用户关掉的」，别再补回来。
  final RxList<String> hiddenPlatformIds = hiveStringList('hiddenPlatformIds', <String>[]);

  /// 插件平台在运行期注册/变更后递增，让已经构建的关注页平台栏重新计算。
  final RxInt runtimeSitesRevision = 0.obs;

  final RxInt siteCatalogMigration = hiveInt('siteCatalogMigration', 0);

  final RxString preferPlatform = hiveString('preferPlatform', Sites.bilibiliSite);

  final Rx<List<LiveRoom>> favoriteRooms = hiveObject(
    'favoriteRooms',
    <LiveRoom>[],
    fromJson: (json) {
      return List<LiveRoom>.from((json['list'] ?? []).map((e) => LiveRoom.fromJson(e)));
    },
    toJson: (list) {
      return {'list': list.map((e) => e.toJson()).toList()};
    },
  );

  final Rx<List<LiveArea>> favoriteAreas = hiveObject(
    'favoriteAreas',
    <LiveArea>[],
    fromJson: (json) {
      return List<LiveArea>.from((json['list'] ?? []).map((e) => LiveArea.fromJson(e)));
    },
    toJson: (list) {
      return {'list': list.map((e) => e.toJson()).toList()};
    },
  );

  Worker? _angelPluginOptionWorker;

  /// 当前真正可见的已开启平台集合。
  ///
  /// [hotAreasList] 仍保留 Angel 插件平台的排序与开关配置，方便入口解锁后
  /// 原样恢复；入口未解锁时对外统一过滤掉 `angel_*` 平台，平台显示、首选
  /// 直播平台和关注列表都以此为准。
  List<String> get visibleHotAreasList {
    final List<String> raw = List<String>.from(hotAreasList.v);
    if (isAngelPluginOptionVisible()) return raw;
    return raw.where((String id) => !isAngelPluginPlatformId(id)).toList(growable: false);
  }

  /// 当前「平台显示」里打开的平台下的关注直播间。
  ///
  /// 关掉显示的平台，其关注记录仍保留在 [favoriteRooms] 里（重新打开平台会
  /// 恢复展示），但在关注列表、关注数量、其他直播间与多窗口选择器里都不算数。
  List<LiveRoom> get visibleFavoriteRooms => favoriteRoomsOnShownPlatforms(favoriteRooms.v, visibleHotAreasList);

  @override
  void onInit() {
    super.onInit();
    _normalizeDanmakuBlocks();
    _normalizeSiteCatalogIds();
    _migrateXiaoxinxinRoomIdentities();
    _normalizeFavoriteRoomIdentities();
    _migrateSiteCatalog();
    _normalizePreferredPlatform();
    _bindAngelPluginOptionGate();
  }

  void _bindAngelPluginOptionGate() {
    if (!Get.isRegistered<AppSettingsController>()) return;
    _angelPluginOptionWorker = ever(
      Get.find<AppSettingsController>().angelPluginOptionVisible,
      (_) => _handleAngelPluginOptionChanged(),
    );
  }

  /// 入口解锁状态变化后重新整理偏好平台，并通知依赖平台列表的页面刷新。
  void _handleAngelPluginOptionChanged() {
    _normalizeSiteCatalogIds();
    _normalizePreferredPlatform();
    // 换一份等值列表叫醒关注页、首页与分区页对 hotAreasList 的监听。
    if (hotAreasList.isNotEmpty) {
      hotAreasList.assignAll(List<String>.from(hotAreasList));
    }
    runtimeSitesRevision.value++;
  }

  @override
  void onClose() {
    _angelPluginOptionWorker?.dispose();
    _angelPluginOptionWorker = null;
    super.onClose();
  }

  /// 把小心心旧格式的房间身份收敛成「主播级」身份，并同步重点关注键。
  ///
  /// 旧插件把每场直播的场次 id 编进 `roomId`，主播换一场后已存的关注记录就指向
  /// 一个不存在的场次。这里改写存量数据；[importantRoomKeys] 存的是同样格式的
  /// identityKey，必须一起改，否则「重点关注」会在下次取消关注时被清掉。
  void _migrateXiaoxinxinRoomIdentities() {
    final current = List<LiveRoom>.from(favoriteRooms.v);

    if (current.isNotEmpty) {
      final migrated = migrateXiaoxinxinRoomIdentities(current);
      if (migrated.changed) {
        favoriteRooms.v = List<LiveRoom>.from(migrated.rooms);
      }
    }

    if (importantRoomKeys.isEmpty) return;
    final next = <String>[];
    final seen = <String>{};
    var keysChanged = false;
    for (final String rawKey in importantRoomKeys) {
      final int separator = rawKey.indexOf(':');
      if (separator <= 0) {
        if (seen.add(rawKey)) next.add(rawKey);
        continue;
      }
      final String platform = rawKey.substring(0, separator);
      final String roomId = rawKey.substring(separator + 1);
      final String? canonicalRoomId = platform == kAngelXiaoxinxinPlatformPrefix
          ? canonicalXiaoxinxinRoomId(roomId)
          : null;
      final String key = canonicalRoomId == null ? rawKey : '$platform:$canonicalRoomId';
      if (key != rawKey) keysChanged = true;
      if (seen.add(key)) next.add(key);
    }
    if (keysChanged || next.length != importantRoomKeys.length) {
      importantRoomKeys.v = next;
    }
  }

  static const List<String> _catalogAdditions = [
    Sites.acfunSite, // v3
    Sites.picartoSite, // v4
    Sites.twitcastingSite, // v5
    Sites.missevanSite, // v6
    Sites.inkeSite, // v7
    Sites.kilakilaSite, // v8
    'huajiao', // v9 (retired in 3.2.8; keeps later versions aligned)
    'openrec', // v10 (retired in 3.2.8; keeps later versions aligned)
    'ttinglive', // v11 (retired in 3.2.8; keeps later versions aligned)
    Sites.xiaohongshuSite, // v12
    Sites.niconicoSite, // v13
    Sites.weiboSite, // v14
    Sites.showroomSite, // v15
    Sites.chzzkSite, // v16
    'kick', // v17 (retired in 3.2.11; keeps later versions aligned)
    Sites.seventeenLiveSite, // v18
    Sites.liveMeSite, // v19
    Sites.tiktokSite, // v20
    Sites.youtubeSite, // v21
    Sites.bigoSite, // v22
    Sites.pandaLiveSite, // v23
    'popkontv', // v24 (retired in 3.2.8; keeps later versions aligned)
    'shopeelive', // v25 (retired in 3.2.8; keeps later versions aligned)
    'vkvideolive', // v26 (retired in 3.2.8; keeps later versions aligned)
    'nimotv', // v27 (retired in 3.2.8; keeps later versions aligned)
    'dailymotion', // v28 (retired in 3.2.8; keeps later versions aligned)
    'rumble', // v29 (retired in 3.2.8; keeps later versions aligned)
    'goodgame', // v30 (retired in 3.2.8; keeps later versions aligned)
    Sites.fc2LiveSite, // v31
    Sites.steamBroadcastSite, // v32
    Sites.jdLiveSite, // v33
    'taobaolive', // v34 (retired in 3.2.8; keeps later versions aligned)
    Sites.kugouLiveSite, // v35
    Sites.baiduLiveSite, // v36
    Sites.sixRoomSite, // v37
    Sites.lookLiveSite, // v38
  ];
  static const int currentSiteCatalogMigration = 38;

  void _migrateSiteCatalog() {
    assert(currentSiteCatalogMigration == 2 + _catalogAdditions.length);
    final previous = siteCatalogMigration.v;
    if (previous >= currentSiteCatalogMigration) return;
    // 全新安装：既没有目录迁移记录，也没有用户保存过的平台列表。
    // 只启用热门平台，其余平台留给平台栏的「更多平台」按需添加。
    // 老用户（已保存 hotAreasList）继续按原逻辑补齐新增平台，配置不丢。
    final bool freshInstall = previous == 0 && !HivePrefUtil.containsKey('hotAreasList');
    final updated = List<String>.from(hotAreasList);
    final seen = updated.toSet();
    if (previous < 2 && !freshInstall) {
      for (final site in Sites.supportSites) {
        if (seen.add(site.id)) updated.add(site.id);
      }
    }
    if (freshInstall) {
      for (final siteId in Sites.defaultEnabledSiteIds) {
        if (seen.add(siteId)) updated.add(siteId);
      }
    }
    // Each post-v2 migration only adds its own site. One final Rx update and
    // version write avoid a disk-write storm when an older installation jumps
    // across many catalog versions, while preserving hidden older sites.
    if (!freshInstall) {
      for (var index = 0; index < _catalogAdditions.length; index++) {
        if (Sites.isRetired(_catalogAdditions[index])) continue;
        if (previous < index + 3 && seen.add(_catalogAdditions[index])) {
          updated.add(_catalogAdditions[index]);
        }
      }
    }
    if (!_sameStrings(hotAreasList, updated)) hotAreasList.assignAll(updated);
    siteCatalogMigration.v = currentSiteCatalogMigration;
  }

  void _normalizeSiteCatalogIds() {
    final seen = <String>{};
    final normalized = <String>[];

    for (final rawId in hotAreasList) {
      final id = rawId.trim().toLowerCase();

      // 插件站点是运行时注册的，不在静态 supportedSiteIds 里。
      // 插件目录在应用控制器初始化后才扫描，启动阶段先保留已保存的插件 ID，
      // 避免清掉用户设置的平台顺序；插件扫描后再补齐可用站点。
      if ((Sites.isSupported(id) || id.startsWith('angel_')) && seen.add(id)) {
        normalized.add(id);
      }
    }

    if (!_sameStrings(hotAreasList, normalized)) {
      hotAreasList.assignAll(normalized);
    }

    final preferred = preferPlatform.v.trim().toLowerCase();
    final bool preferredAvailable =
        Sites.isSupported(preferred) && (!isAngelPluginPlatformId(preferred) || isAngelPluginOptionVisible());

    preferPlatform.v = preferredAvailable ? preferred : Sites.bilibiliSite;
  }

  /// 按当前 Angel 插件注册表同步运行时平台。
  ///
  /// - 已卸载的 `angel_*` 平台会从 [hotAreasList] 移除，并清理首选平台；
  /// - 仍存在的插件平台按原顺序保留，新发现且未被「平台显示」隐藏的补到末尾；
  /// - 通过 [runtimeSitesRevision] 与事件通知首页、关注页立即刷新平台栏和列表。
  void syncRuntimeSites(Iterable<String> ids) {
    final Set<String> registered = <String>{};
    for (final String rawId in ids) {
      final String id = rawId.trim().toLowerCase();
      if (id.isEmpty || !Sites.isSupported(id)) continue;
      registered.add(id);
    }

    final Set<String> hidden = hiddenPlatformIds.map((String id) => id.trim().toLowerCase()).toSet();
    final List<String> updated = <String>[];
    final List<String> removed = <String>[];
    for (final String rawId in hotAreasList) {
      final String id = rawId.trim().toLowerCase();
      if (isAngelPluginPlatformId(id) && !registered.contains(id)) {
        if (!removed.contains(id)) removed.add(id);
        continue;
      }
      updated.add(rawId);
    }

    final Set<String> seen = updated.map((String id) => id.trim().toLowerCase()).toSet();
    for (final String id in registered) {
      // 用户在「平台显示」里关掉的插件平台，重启/重装后不能再冒出来。
      if (hidden.contains(id)) continue;
      if (seen.add(id)) updated.add(id);
    }

    if (!_sameStrings(hotAreasList, updated)) {
      hotAreasList.assignAll(updated);
    }
    _normalizePreferredPlatform();

    if (registered.isNotEmpty) {
      runtimeSitesRevision.value++;
      EventBus.instance.emit('angel_runtime_sites_registered', List<String>.unmodifiable(registered));
    }
    if (removed.isNotEmpty) {
      runtimeSitesRevision.value++;
      EventBus.instance.emit('angel_runtime_sites_removed', List<String>.unmodifiable(removed));
    }
  }

  /// 补入启动后扫描到的插件平台，保留已保存的平台顺序和隐藏状态。
  void addRuntimeSites(Iterable<String> ids) {
    final List<String> updated = List<String>.from(hotAreasList);
    final Set<String> seen = updated.toSet();
    final Set<String> hidden = hiddenPlatformIds.map((id) => id.trim().toLowerCase()).toSet();
    final List<String> registered = <String>[];
    bool changed = false;
    for (final String rawId in ids) {
      final String id = rawId.trim().toLowerCase();
      if (id.isEmpty || !Sites.isSupported(id)) continue;
      registered.add(id);
      // 用户在「平台显示」里关掉的插件平台，重启后不能再冒出来。
      if (hidden.contains(id)) continue;
      if (seen.add(id)) {
        updated.add(id);
        changed = true;
      }
    }
    if (changed) hotAreasList.assignAll(updated);
    if (registered.isNotEmpty) {
      runtimeSitesRevision.value++;
      EventBus.instance.emit('angel_runtime_sites_registered', List<String>.unmodifiable(registered));
    }
  }

  /// 「平台显示」开关：同时维护可见列表与显式隐藏记录。
  void setPlatformShown(String id, {required bool shown}) {
    final String normalized = id.trim().toLowerCase();
    if (normalized.isEmpty) return;
    final List<String> updated = List<String>.from(hotAreasList);
    final int index = updated.indexOf(normalized);
    if (shown) {
      if (index < 0) updated.add(normalized);
    } else if (index >= 0) {
      updated.removeAt(index);
    }
    if (!_sameStrings(hotAreasList, updated)) hotAreasList.assignAll(updated);

    final List<String> hidden = List<String>.from(hiddenPlatformIds);
    final bool wasHidden = hidden.any((String item) => item.trim().toLowerCase() == normalized);
    if (!shown && !wasHidden) {
      hidden.add(normalized);
      hiddenPlatformIds.assignAll(hidden);
    } else if (shown && wasHidden) {
      hidden.removeWhere((String item) => item.trim().toLowerCase() == normalized);
      hiddenPlatformIds.assignAll(hidden);
    }
  }

  void _normalizePreferredPlatform() {
    final List<String> visible = visibleHotAreasList;
    if (visible.isNotEmpty && !visible.contains(preferPlatform.v)) {
      preferPlatform.v = visible.first;
    }
  }

  bool _sameStrings(List<String> left, List<String> right) {
    if (left.length != right.length) return false;

    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) {
        return false;
      }
    }

    return true;
  }

  bool _isValidFavoriteRoom(LiveRoom liveroom) {
    final platform = liveroom.normalizedPlatformId.trim();
    final roomId = liveroom.normalizedRoomId.trim().toLowerCase();

    if (platform.isEmpty || roomId.isEmpty) {
      return false;
    }

    switch (roomId) {
      case '0':
      case 'null':
      case 'undefined':
      case 'nan':
      case 'none':
        return false;
    }

    return true;
  }

  void _normalizeFavoriteRoomIdentities() {
    final current = List<LiveRoom>.from(favoriteRooms.v);

    if (current.isEmpty) return;

    final normalized = <LiveRoom>[];
    final identities = <String>{};
    var changed = false;

    for (final room in current) {
      final next = room.normalizedIdentityCopy();

      if (!identical(next, room)) {
        changed = true;
      }

      if (!_isValidFavoriteRoom(next)) {
        changed = true;
        continue;
      }

      if (!identities.add(next.identityKey)) {
        changed = true;
        continue;
      }

      normalized.add(next);
    }

    if (changed) {
      favoriteRooms.v = List<LiveRoom>.from(normalized);
    }
  }

  void removeInvalidFavoriteRooms() {
    final current = List<LiveRoom>.from(favoriteRooms.v);

    if (current.isEmpty) return;

    final validRooms = <LiveRoom>[];
    final identities = <String>{};

    for (final room in current) {
      final normalized = room.normalizedIdentityCopy();

      if (!_isValidFavoriteRoom(normalized)) {
        continue;
      }

      if (!identities.add(normalized.identityKey)) {
        continue;
      }

      validRooms.add(normalized);
    }

    if (_sameFavoriteRoomSnapshot(current, validRooms)) {
      return;
    }

    favoriteRooms.v = List<LiveRoom>.from(validRooms);
  }

  bool _sameFavoriteRoomSnapshot(List<LiveRoom> left, List<LiveRoom> right) {
    if (left.length != right.length) {
      return false;
    }

    for (var index = 0; index < left.length; index++) {
      if (left[index].identityKey != right[index].identityKey) {
        return false;
      }
    }

    return true;
  }

  bool isFavorite(LiveRoom liveroom) {
    return favoriteRooms.v.any((candidate) => candidate.hasSameIdentity(liveroom));
  }

  /// Whether the room is one of the user's hand-picked priority favourites.
  ///
  /// Membership is stored as an identity key, so it survives a refresh that
  /// replaces the room object with a fresh snapshot.
  bool isImportant(LiveRoom liveroom) {
    return importantRoomKeys.contains(liveroom.identityKey);
  }

  /// Adds or removes the room from the priority set.
  ///
  /// Returns `null` when the room is not a favourite: priority is a subset of
  /// the follow list, so the caller has to follow it first. The rail builds its
  /// membership from the stored keys, so a stale key for an unfollowed room can
  /// never surface a card.
  bool? toggleImportant(LiveRoom liveroom) {
    if (!isFavorite(liveroom)) return null;
    final key = liveroom.identityKey;
    final next = List<String>.from(importantRoomKeys.v);
    final bool nowImportant = !next.remove(key);
    if (nowImportant) next.add(key);
    importantRoomKeys.v = next;
    return nowImportant;
  }

  /// Favourites in priority order, resolved against the live favourite list.
  ///
  /// Unknown keys (a room the user unfollowed before this existed) are skipped
  /// rather than resurrected from a stale snapshot.
  List<LiveRoom> get importantRooms {
    if (importantRoomKeys.isEmpty) return const [];
    final byKey = <String, LiveRoom>{for (final room in visibleFavoriteRooms) room.identityKey: room};
    return [for (final key in importantRoomKeys) ?byKey[key]];
  }

  void _forgetImportant(String identityKey) {
    if (!importantRoomKeys.contains(identityKey)) return;
    final next = List<String>.from(importantRoomKeys.v)..remove(identityKey);
    importantRoomKeys.v = next;
  }

  bool isFavoriteArea(LiveArea area) {
    return favoriteAreas.v.any((candidate) => candidate.hasSameIdentity(area));
  }

  bool addRoom(LiveRoom liveroom) {
    final normalized = liveroom.normalizedIdentityCopy();

    if (!_isValidFavoriteRoom(normalized)) {
      return false;
    }

    if (isFavorite(normalized)) {
      return false;
    }

    final updated = List<LiveRoom>.from(favoriteRooms.v);
    updated.add(normalized);
    favoriteRooms.v = updated;

    return true;
  }

  Future<bool> addRoomDurably(LiveRoom liveroom) {
    return _favoriteMutationLock.synchronized(() async {
      final before = List<LiveRoom>.from(favoriteRooms.v);
      if (!addRoom(liveroom)) return false;
      await _persistRoomsOrRollback(before);
      return true;
    });
  }

  bool removeRoom(LiveRoom liveroom) {
    final index = favoriteRooms.v.indexWhere((candidate) => candidate.hasSameIdentity(liveroom));

    if (index < 0) return false;

    final updated = List<LiveRoom>.from(favoriteRooms.v);
    updated.removeAt(index);
    favoriteRooms.v = updated;
    // Priority is a subset of the follow list; an unfollowed room must not keep
    // a key that would silently come back if the user re-follows it later.
    _forgetImportant(liveroom.identityKey);

    return true;
  }

  Future<bool> removeRoomDurably(LiveRoom liveroom) {
    return _favoriteMutationLock.synchronized(() async {
      final before = List<LiveRoom>.from(favoriteRooms.v);
      if (!removeRoom(liveroom)) return false;
      await _persistRoomsOrRollback(before);
      return true;
    });
  }

  bool updateRoom(LiveRoom liveroom) {
    final normalized = liveroom.normalizedIdentityCopy();

    if (!_isValidFavoriteRoom(normalized)) {
      return false;
    }

    final index = favoriteRooms.v.indexWhere((candidate) => candidate.hasSameIdentity(normalized));

    if (index < 0) return false;

    final updated = List<LiveRoom>.from(favoriteRooms.v);
    updated[index] = updated[index].mergeFrom(normalized);
    favoriteRooms.v = updated;

    return true;
  }

  Future<bool> updateRoomDurably(LiveRoom liveroom) {
    return _favoriteMutationLock.synchronized(() async {
      final before = List<LiveRoom>.from(favoriteRooms.v);
      if (!updateRoom(liveroom)) return false;
      await _persistRoomsOrRollback(before);
      return true;
    });
  }

  Future<bool> replaceRoomsDurably(Iterable<LiveRoom> rooms) {
    final replacement = List<LiveRoom>.from(rooms);
    return mutateRoomsDurably((_) => replacement);
  }

  Future<bool> mutateRoomsDurably(List<LiveRoom> Function(List<LiveRoom> current) update) {
    return _favoriteMutationLock.synchronized(() async {
      final before = List<LiveRoom>.from(favoriteRooms.v);
      final updated = <LiveRoom>[];
      final identities = <String>{};
      for (final room in update(List<LiveRoom>.from(before))) {
        final normalized = room.normalizedIdentityCopy();
        if (_isValidFavoriteRoom(normalized) && identities.add(normalized.identityKey)) {
          updated.add(normalized);
        }
      }
      if (_encodeFavoriteRooms(before) == _encodeFavoriteRooms(updated)) return false;
      favoriteRooms.v = updated;
      await _persistRoomsOrRollback(before);
      return true;
    });
  }

  bool addArea(LiveArea area) {
    if (area.identityKey == null || isFavoriteArea(area)) return false;
    // Enforced here rather than only in the UI: this is the single write path,
    // so every caller inherits the budget without repeating the check.
    if (!canAddAreaOnPlatform(area.platform ?? '')) return false;

    final updated = List<LiveArea>.from(favoriteAreas.v);
    updated.add(area);
    favoriteAreas.v = updated;

    return true;
  }

  Future<bool> addAreaDurably(LiveArea area) {
    return _favoriteMutationLock.synchronized(() async {
      final before = List<LiveArea>.from(favoriteAreas.v);
      if (!addArea(area)) return false;
      await _persistAreasOrRollback(before);
      return true;
    });
  }

  /// Applies [update] to the favourite-area list and persists the result.
  ///
  /// Duplicate identities and entries without a stable [LiveArea.identityKey]
  /// are dropped, mirroring [mutateRoomsDurably]. Returns false when the
  /// payload is unchanged, so a drag that lands on the original position does
  /// not write the store.
  Future<bool> mutateAreasDurably(List<LiveArea> Function(List<LiveArea> current) update) {
    return _favoriteMutationLock.synchronized(() async {
      final before = List<LiveArea>.from(favoriteAreas.v);
      final updated = <LiveArea>[];
      final identities = <String>{};
      for (final area in update(List<LiveArea>.from(before))) {
        final key = area.identityKey;
        if (key != null && identities.add(key)) {
          updated.add(area);
        }
      }
      if (_encodeFavoriteAreas(before) == _encodeFavoriteAreas(updated)) {
        return false;
      }
      favoriteAreas.v = updated;
      await _persistAreasOrRollback(before);
      return true;
    });
  }

  /// Commits a new display order for one platform's favourite areas.
  ///
  /// The favourites page renders a single platform per tab, yet the stored list
  /// interleaves every platform. [orderedSlice] carries only the platform being
  /// reordered, so this rewrites just the slots that platform already occupies
  /// and leaves the interleaving with other platforms untouched.
  Future<bool> reorderAreasDurably(List<LiveArea> orderedSlice) {
    if (orderedSlice.isEmpty) return Future<bool>.value(false);
    return mutateAreasDurably((current) => applyAreaReorder(current, orderedSlice));
  }

  /// Whether one more area may be favourited on [platform].
  bool canAddAreaOnPlatform(String platform) {
    final used = areaCountForPlatform(favoriteAreas.v, platform);
    return used < maxFavoriteAreasPerPlatform;
  }

  bool removeArea(LiveArea area) {
    final updated = List<LiveArea>.from(favoriteAreas.v);
    updated.removeWhere((candidate) => candidate.hasSameIdentity(area));

    if (updated.length == favoriteAreas.v.length) return false;

    favoriteAreas.v = updated;

    return true;
  }

  Future<bool> removeAreaDurably(LiveArea area) {
    return _favoriteMutationLock.synchronized(() async {
      final before = List<LiveArea>.from(favoriteAreas.v);
      if (!removeArea(area)) return false;
      await _persistAreasOrRollback(before);
      return true;
    });
  }

  Future<void> _persistRoomsOrRollback(List<LiveRoom> before) async {
    try {
      await _writeFavoriteRooms(favoriteRooms.v);
    } catch (error, stackTrace) {
      favoriteRooms.v = List<LiveRoom>.from(before);
      try {
        await _writeFavoriteRooms(before);
      } catch (_) {}
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<void> _persistAreasOrRollback(List<LiveArea> before) async {
    try {
      await _writeFavoriteAreas(favoriteAreas.v);
    } catch (error, stackTrace) {
      favoriteAreas.v = List<LiveArea>.from(before);
      try {
        await _writeFavoriteAreas(before);
      } catch (_) {}
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<void> _writeFavoriteRooms(List<LiveRoom> rooms) async {
    await HivePrefUtil.setString(_favoriteRoomsStorageKey, _encodeFavoriteRooms(rooms));
    await HivePrefUtil.flush();
  }

  Future<void> _writeFavoriteAreas(List<LiveArea> areas) async {
    await HivePrefUtil.setString(_favoriteAreasStorageKey, _encodeFavoriteAreas(areas));
    await HivePrefUtil.flush();
  }

  String _encodeFavoriteRooms(Iterable<LiveRoom> rooms) {
    return jsonEncode({'list': rooms.map((room) => room.toJson()).toList(growable: false)});
  }

  String _encodeFavoriteAreas(Iterable<LiveArea> areas) {
    return jsonEncode({'list': areas.map((area) => area.toJson()).toList(growable: false)});
  }

  bool addShieldList(String value) {
    final text = value.trim();

    if (text.isEmpty || shieldList.any((item) => item.trim().toLowerCase() == text.toLowerCase())) return false;

    final updated = List<String>.from(shieldList);
    updated.add(text);
    shieldList.assignAll(updated);
    return true;
  }

  void removeShieldList(int index) {
    if (index < 0 || index >= shieldList.length) return;

    final updated = List<String>.from(shieldList);
    updated.removeAt(index);
    shieldList.assignAll(updated);
  }

  bool addBlockedDanmakuUser(String value) {
    final user = value.trim();

    if (user.isEmpty || blockedDanmakuUsers.any((item) => item.trim().toLowerCase() == user.toLowerCase())) {
      return false;
    }

    final updated = List<String>.from(blockedDanmakuUsers);
    updated.add(user);
    blockedDanmakuUsers.assignAll(updated);
    return true;
  }

  void removeBlockedDanmakuUser(int index) {
    if (index < 0 || index >= blockedDanmakuUsers.length) {
      return;
    }

    final updated = List<String>.from(blockedDanmakuUsers);
    updated.removeAt(index);
    blockedDanmakuUsers.assignAll(updated);
  }

  LiveRoom? getRoomById(LiveRoom liveroom) {
    final roomId = liveroom.roomId ?? '';
    final platform = liveroom.platform ?? '';
    final identity = '${platform.trim().toLowerCase()}:${roomId.trim()}';

    for (final room in favoriteRooms.v) {
      if (room.identityKey == identity) {
        return room;
      }
    }

    return null;
  }

  void changePreferPlatform(String name) {
    final normalized = name.trim().toLowerCase();

    if (visibleHotAreasList.contains(normalized)) {
      preferPlatform.v = normalized;
    }
  }

  Map<String, dynamic> toJson() {
    return {
      'shieldList': List<String>.from(shieldList),
      'blockedDanmakuUsers': List<String>.from(blockedDanmakuUsers),
      'hotAreasList': List<String>.from(hotAreasList),
      'hiddenPlatformIds': List<String>.from(hiddenPlatformIds),
      'preferPlatform': preferPlatform.v,
      'favoriteRooms': favoriteRooms.v.map((e) => e.toJson()).toList(),
      'favoriteAreas': favoriteAreas.v.map((e) => e.toJson()).toList(),
    };
  }

  static Map<String, dynamic> parseConfig(Map<String, dynamic> json) {
    return {
      'shieldList': _normalizeDanmakuBlockValues(List<String>.from(json['shieldList'] ?? const <String>[])),
      'blockedDanmakuUsers': _normalizeDanmakuBlockValues(
        List<String>.from(json['blockedDanmakuUsers'] ?? const <String>[]),
      ),
      'hotAreasList': List<String>.from(json['hotAreasList'] ?? Sites.supportSites.map((e) => e.id).toList()),
      'hiddenPlatformIds': List<String>.from(json['hiddenPlatformIds'] ?? const <String>[]),
      'preferPlatform': json['preferPlatform']?.toString().trim().toLowerCase() ?? Sites.bilibiliSite,
      'favoriteRooms': BackupMigrationUtil.parseObjectList(json['favoriteRooms'], LiveRoom.fromJson, strict: true),
      'favoriteAreas': BackupMigrationUtil.parseObjectList(json['favoriteAreas'], LiveArea.fromJson, strict: true),
    };
  }

  /// 只用备份里的「平台显示与授权」字段覆盖平台显示相关状态，不动关注列表。
  void restorePlatformDisplay({
    required List<String> hotAreasList,
    required List<String> hiddenPlatformIds,
    required String preferPlatform,
  }) {
    this.hotAreasList.assignAll(
      hotAreasList.map((String id) => id.trim().toLowerCase()).where((String id) => id.isNotEmpty),
    );
    this.hiddenPlatformIds.assignAll(
      hiddenPlatformIds.map((String id) => id.trim().toLowerCase()).where((String id) => id.isNotEmpty),
    );
    this.preferPlatform.v = preferPlatform.trim().toLowerCase();
    _normalizeSiteCatalogIds();
    _normalizePreferredPlatform();
    runtimeSitesRevision.value++;
  }

  static Map<String, dynamic> parseFavoriteLists(Map<String, dynamic> json) {
    if (!json.containsKey('favoriteRooms') && !json.containsKey('favoriteAreas')) {
      throw const FormatException('No favorite lists in backup');
    }
    final parsed = <String, dynamic>{};
    if (json.containsKey('favoriteRooms')) {
      parsed['favoriteRooms'] = BackupMigrationUtil.parseObjectList(
        json['favoriteRooms'],
        LiveRoom.fromJson,
        strict: true,
      );
    }
    if (json.containsKey('favoriteAreas')) {
      parsed['favoriteAreas'] = BackupMigrationUtil.parseObjectList(
        json['favoriteAreas'],
        LiveArea.fromJson,
        strict: true,
      );
    }
    return parsed;
  }

  void restoreFavoriteLists(Map<String, dynamic> json) {
    final parsed = parseFavoriteLists(json);
    if (parsed.containsKey('favoriteRooms')) {
      favoriteRooms.v = parsed['favoriteRooms'];
      _normalizeFavoriteRoomIdentities();
    }
    if (parsed.containsKey('favoriteAreas')) {
      favoriteAreas.v = parsed['favoriteAreas'];
    }
  }

  void fromJson(Map<String, dynamic> json) {
    final parsed = parseConfig(json);
    shieldList.assignAll(parsed['shieldList']);
    blockedDanmakuUsers.assignAll(parsed['blockedDanmakuUsers']);
    hotAreasList.assignAll(parsed['hotAreasList']);
    hiddenPlatformIds.assignAll(parsed['hiddenPlatformIds']);
    preferPlatform.v = parsed['preferPlatform'];
    favoriteRooms.v = parsed['favoriteRooms'];
    favoriteAreas.v = parsed['favoriteAreas'];
    _normalizeSiteCatalogIds();
    _normalizePreferredPlatform();
    // 备份里可能是旧格式的小心心房间号，导入时一并收敛。
    _migrateXiaoxinxinRoomIdentities();
    _normalizeFavoriteRoomIdentities();
  }

  static Map<String, dynamic> extractConfig(Map<String, dynamic>? rootConfig) {
    final favorite = rootConfig?['favorite'] as Map<String, dynamic>? ?? {};

    return {
      'shieldList': _normalizeDanmakuBlockValues(List<String>.from(favorite['shieldList'] ?? const <String>[])),
      'blockedDanmakuUsers': _normalizeDanmakuBlockValues(
        List<String>.from(favorite['blockedDanmakuUsers'] ?? const <String>[]),
      ),
      'hotAreasList': List<String>.from(favorite['hotAreasList'] ?? Sites.supportSites.map((e) => e.id).toList()),
      'hiddenPlatformIds': List<String>.from(favorite['hiddenPlatformIds'] ?? const <String>[]),
      'preferPlatform': favorite['preferPlatform'] ?? Sites.bilibiliSite,
      'favoriteRooms': BackupMigrationUtil.parseObjectList(
        favorite['favoriteRooms'],
        LiveRoom.fromJson,
      ).where(_isValidFavoriteRoomStatic).map((e) => e.toJson()).toList(),
      'favoriteAreas': BackupMigrationUtil.parseObjectList(
        favorite['favoriteAreas'],
        LiveArea.fromJson,
      ).map((e) => e.toJson()).toList(),
    };
  }

  static bool _isValidFavoriteRoomStatic(LiveRoom liveroom) {
    final platform = liveroom.normalizedPlatformId.trim();

    final roomId = liveroom.normalizedRoomId.trim().toLowerCase();

    if (platform.isEmpty || roomId.isEmpty) {
      return false;
    }

    switch (roomId) {
      case '0':
      case 'null':
      case 'undefined':
      case 'nan':
      case 'none':
        return false;
    }

    return true;
  }

  void _normalizeDanmakuBlocks() {
    final keywords = _normalizeDanmakuBlockValues(shieldList);
    if (!_sameStrings(shieldList, keywords)) shieldList.assignAll(keywords);
    final users = _normalizeDanmakuBlockValues(blockedDanmakuUsers);
    if (!_sameStrings(blockedDanmakuUsers, users)) blockedDanmakuUsers.assignAll(users);
  }

  static List<String> _normalizeDanmakuBlockValues(Iterable<String> values) {
    final seen = <String>{};
    final normalized = <String>[];
    for (final rawValue in values) {
      final value = rawValue.trim();
      if (value.isNotEmpty && seen.add(value.toLowerCase())) normalized.add(value);
    }
    return normalized;
  }

  static Map<String, dynamic> mergeConfig(Map<String, dynamic> rootConfig, Map<String, dynamic> updateFields) {
    final favorite = Map<String, dynamic>.from(rootConfig['favorite'] ?? {});

    updateFields.forEach((key, value) {
      favorite[key] = value;
    });

    rootConfig['favorite'] = favorite;

    return rootConfig;
  }
}
