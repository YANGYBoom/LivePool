import 'dart:async';
import 'dart:developer' as developer;

import 'package:livepool/core/index.dart';
import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:synchronized/synchronized.dart';
import 'package:livepool/core/utils/event_bus.dart';
import 'package:livepool/domains/live/presentation/tags/live_tag.dart';
import 'package:livepool/shared/platforms/live_site.dart';
import 'package:livepool/domains/live/presentation/tags/tag_management_controller.dart';
import 'package:livepool/domains/live/presentation/favorite/favorite_startup_policy.dart';
import 'package:livepool/domains/live/presentation/favorite/favorite_live_start_notifier.dart';
import 'package:livepool/core/config/refresh_config_controller.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/core/platform/platform_utils.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/domain/global_player_service.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';

/// 「平台显示」里当前打开的平台 id 集合（统一小写）。
Set<String> favoriteShownPlatformIds(Iterable<String> hotAreasList) {
  return hotAreasList.map((String id) => id.trim().toLowerCase()).where((String id) => id.isNotEmpty).toSet();
}

/// 关注列表里的直播间是否属于当前显示中的平台：平台在「平台显示」里被关掉后，
/// 它的直播间在关注列表里一并隐藏（关注数据本身仍保留，重新打开平台会再出现）。
bool isFavoriteRoomPlatformShown(LiveRoom room, Set<String> shownPlatformIds) {
  final String platformId = room.normalizedPlatformId;
  if (platformId.isEmpty) return true;
  return shownPlatformIds.contains(platformId);
}

/// 只保留「平台显示」中打开的平台房间。关注数据本身不动，只是不参与展示。
List<LiveRoom> roomsOnShownPlatforms(Iterable<LiveRoom> rooms, Iterable<String> shownPlatformIds) {
  final Set<String> shown = favoriteShownPlatformIds(shownPlatformIds);
  return rooms.where((LiveRoom room) => isFavoriteRoomPlatformShown(room, shown)).toList(growable: false);
}

/// 关注页本地搜索：只在给定（已关注）房间集合内按标题/主播/平台/分区过滤。
List<LiveRoom> filterFavoriteRoomsByKeyword(Iterable<LiveRoom> rooms, String keyword) {
  final String query = keyword.trim().toLowerCase();
  if (query.isEmpty) return rooms.toList(growable: false);
  return rooms
      .where((LiveRoom room) {
        final List<String> candidates = <String>[
          room.title ?? '',
          room.nick ?? '',
          room.platform ?? '',
          platformDisplayName(room.normalizedPlatformId),
          room.area ?? '',
        ];
        return candidates.any((String field) => field.toLowerCase().contains(query));
      })
      .toList(growable: false);
}

/// 首页「正在直播 → 全部」进入关注页时要定位的平台标签索引。
///
/// 首页当前平台在关注页平台栏中存在（该平台有显示中的已关注主播）时定位到
/// 对应标签；否则退回「全部」（平台栏首项，索引 0）。
int resolveFavoriteEntrySiteIndex({required List<String> siteIds, required String platformId}) {
  final String normalized = platformId.trim().toLowerCase();
  if (normalized.isEmpty || normalized == Sites.allSite) return 0;
  final int index = siteIds.indexWhere((String id) => id.trim().toLowerCase() == normalized);
  return index >= 0 ? index : 0;
}

/// 关注平台栏：已关显示的平台不占位；平台字段缺失的旧数据不误伤。
Set<String> favoriteSiteIdsForRooms(Iterable<LiveRoom> rooms, Iterable<String> shownPlatformIds) {
  final Set<String> shown = favoriteShownPlatformIds(shownPlatformIds);
  return rooms
      .map((LiveRoom room) => room.normalizedPlatformId)
      .where((String id) => id.isNotEmpty && shown.contains(id))
      .toSet();
}

/// 启动时只校验当前显示中的平台：关掉显示的平台不参与这一轮请求，
/// 用户重新打开后再按需补验。房间很多时这一轮也走已有的并发上限。
List<LiveRoom> favoriteStartupRefreshRooms(
  Iterable<LiveRoom> rooms,
  Iterable<String> shownPlatformIds, {
  String selectedPlatformId = '',
}) {
  final Set<String> shown = favoriteShownPlatformIds(shownPlatformIds);
  final String selected = selectedPlatformId.trim().toLowerCase();
  return rooms
      .where((LiveRoom room) {
        final String platform = room.normalizedPlatformId;
        if (!shown.contains(platform)) return false;
        return selected.isEmpty || selected == Sites.allSite || platform == selected;
      })
      .toList(growable: false);
}

class FavoriteController extends LocalReactivePageController<LiveRoom>
    with GetTickerProviderStateMixin, WidgetsBindingObserver {
  final TagManagementController tagController = Get.find<TagManagementController>();
  final RefreshConfigController refreshConfigController = Get.find<RefreshConfigController>();

  late TabController tabController;

  final tabBottomIndex = 0.obs;
  final tabSiteIndex = 0.obs;
  final tabOnlineIndex = 0.obs;
  String selectedPlatformId = Sites.allSite;
  StreamSubscription<dynamic>? subscription;
  StreamSubscription<dynamic>? roomChangedSubscription;
  StreamSubscription<dynamic>? _runtimeSitesSubscription;
  StreamSubscription<dynamic>? _runtimeSitesRemovedSubscription;

  StreamSubscription<dynamic>? _configSubscription;
  Timer? _autoRefreshTimer;
  Timer? _debounceTimer;
  Timer? _resumeRefreshTimer;
  Timer? _favoriteSnapshotTimer;
  final List<Worker> _workers = [];
  bool _selectionTransaction = false;
  int? _lastSyncedFavoriteSnapshot;
  int _refreshEpoch = 0;
  final Lock _refreshLock = Lock();
  DateTime? _lastFullRefreshAt;
  final isVerifyingFavorites = false.obs;
  /// 首页「正在直播」横排的刷新版本号：每收到一间房的校验结果就递增，
  /// 让横排不用等整批（最慢 10s 超时）结束才重建。
  final favoriteRefreshRevision = 0.obs;
  Future<void>? _startupRefresh;
  Future<void>? _activeRoomRefresh;
  bool _pageVisibleRefreshInFlight = false;
  FavoriteVerificationPreview? _verificationPreview;
  final Set<String> _verifiedRoomKeys = <String>{};
  final Map<String, DateTime> _refreshFailureCooldown = {};
  static const Duration _refreshFailureRetryAfter = Duration(minutes: 5);
  // Treat returning to the app as a fresh launch after a short debounce.  A
  // two-minute window left just-ended rooms visibly "live" when users reopened
  // the app from Recents; 15 seconds still suppresses duplicate lifecycle
  // events from rotation/PiP while keeping room state current.
  static const Duration _resumeRefreshStaleAfter = Duration(seconds: 15);
  static const Duration _roomRefreshTimeout = Duration(seconds: 10);
  final onlineRooms = <LiveRoom>[].obs;
  final offlineRooms = <LiveRoom>[].obs;
  final replayRooms = <LiveRoom>[].obs;
  final selectedTagId = TagManagementController.allTagKey.obs;
  final visibleTags = <LiveTag>[].obs;

  /// 关注页已开播 / 暂未开播分组的展开状态；默认展开，落盘保存，下次进入 App 恢复。
  final liveSectionExpanded = true.obs;
  final offlineSectionExpanded = true.obs;
  static const String _liveSectionExpandedKey = 'favoriteLiveSectionExpanded';
  static const String _offlineSectionExpandedKey = 'favoriteOfflineSectionExpanded';

  void toggleLiveSectionExpanded() {
    liveSectionExpanded.toggle();
    unawaited(HivePrefUtil.setBool(_liveSectionExpandedKey, liveSectionExpanded.value));
  }

  void toggleOfflineSectionExpanded() {
    offlineSectionExpanded.toggle();
    unawaited(HivePrefUtil.setBool(_offlineSectionExpandedKey, offlineSectionExpanded.value));
  }

  /// 关注页本地搜索关键词：只在已关注直播间内过滤，不发起全平台搜索。
  final searchKeyword = ''.obs;
  final DateTime Function() _now;

  FavoriteController({DateTime Function()? now}) : _now = now ?? DateTime.now, super();

  /// Resolves the adapter once per platform in each refresh pass. Keep adapter
  /// construction separate from snapshot ownership and persistence.
  LiveSite createRoomRefreshSite(String platform) => Sites.of(platform).liveSite;

  /// Keeps the favourites platform rail focused on platforms that actually
  /// have saved rooms. The aggregate tab remains available for an empty list
  /// and for cross-platform browsing.
  List<Site> get availableFavoriteSites => favoriteSitesForRooms(FavoriteRoomController.to.favoriteRooms.v);

  /// 首页「正在直播」横排的数据源。
  ///
  /// 启动校验期间用预览快照（全部 unknown 的底子）叠加已返回房间的进度，
  /// 普通刷新时把进度叠在当前关注列表上；横排只收 isLiveNow，因此已确认
  /// 开播的房间会立刻出现，慢房间（最长 10s 超时）不再拖住整个横排。
  List<LiveRoom> get favoriteRoomsForHomeRail {
    favoriteRefreshRevision.value;
    final List<LiveRoom> base =
        _verificationPreview?.rooms ?? FavoriteRoomController.to.favoriteRooms.v;
    if (_progressPreviewUpdates.isEmpty) {
      return base;
    }
    return applyFavoriteRefreshProgress(base, _progressPreviewUpdates);
  }

  List<Site> favoriteSitesForRooms(Iterable<LiveRoom> rooms) {
    // 运行期安装/启用插件后也要重算平台栏；读一次版本号让外层 Obx 订阅它。
    FavoriteRoomController.to.runtimeSitesRevision.value;
    final available = Sites().availableSites(containsAll: true);
    // 这里必须读 hotAreasList：关注页的 Obx 依赖它，关掉平台后平台栏要立刻少一项。
    final List<String> shownPlatformIds = FavoriteRoomController.to.visibleHotAreasList;
    final Set<String> favoriteSiteIds = favoriteSiteIdsForRooms(rooms, shownPlatformIds);
    return available
        .where((site) => site.id == Sites.allSite || favoriteSiteIds.contains(site.id.trim().toLowerCase()))
        .toList(growable: false);
  }

  @override
  Future<void>? get activePageOperation => _startupRefresh ?? _activeRoomRefresh ?? super.activePageOperation;

  @override
  void onInit() {
    super.onInit();
    liveSectionExpanded.value = HivePrefUtil.getBool(_liveSectionExpandedKey) ?? true;
    offlineSectionExpanded.value = HivePrefUtil.getBool(_offlineSectionExpandedKey) ?? true;

    tabController = TabController(length: 3, vsync: this, animationDuration: livePoolTabTransitionDuration);
    WidgetsBinding.instance.addObserver(this);
    tagController.migrateLegacyRoomTagKeys(FavoriteRoomController.to.favoriteRooms.v);

    _workers.add(
      ever(FavoriteRoomController.to.favoriteRooms, (_) {
        if (isClosed) return;
        _favoriteSnapshotTimer?.cancel();
        // Own the delayed action as well as its subscription: disposing a
        // debounce Worker alone leaves its existing Timer alive.
        _favoriteSnapshotTimer = Timer(const Duration(milliseconds: 1000), () {
          if (isClosed || isVerifyingFavorites.value) return;
          if (!_isCurrentFavoriteSnapshotSynced()) applyLocalFilter();
        });
      }),
    );

    _workers.add(
      ever(selectedTagId, (_) {
        if (!_selectionTransaction) applyLocalFilter();
      }),
    );
    // 搜索关键词只触发本地过滤，不刷新网络、不改动关注数据。
    _workers.add(
      debounce(searchKeyword, (_) {
        if (!isClosed) applyLocalFilter(resyncSource: false);
      }, time: const Duration(milliseconds: 120)),
    );
    _workers.add(
      ever(tabSiteIndex, (_) {
        if (!_selectionTransaction) applyLocalFilter(resyncSource: false);
      }),
    );
    _workers.add(
      ever(tabOnlineIndex, (_) {
        if (!_selectionTransaction) applyLocalFilter(resyncSource: false);
      }),
    );
    _workers.add(ever(tagController.tags, _handleTagsChanged));
    _workers.add(ever(tagController.roomTagsMap, (_) => applyLocalFilter()));
    _workers.add(ever(SettingsService.to.app.preferRealOnlineCounts, (_) => applyLocalFilter()));
    _workers.add(ever(SettingsService.to.app.realOnlinePlatforms, (_) => applyLocalFilter()));
    _workers.add(
      ever(FavoriteRoomController.to.hotAreasList, (_) {
        if (isClosed) return;
        _handleShownPlatformsChanged();
      }),
    );
    if (Get.isRegistered<AppSettingsController>()) {
      _workers.add(
        ever(Get.find<AppSettingsController>().angelPluginOptionVisible, (_) {
          if (isClosed) return;
          _handleShownPlatformsChanged();
        }),
      );
    }

    // Begin verification during controller startup instead of waiting for the
    // first rendered frame. Persisted metadata remains useful, but its old
    // live/offline bit is invalidated synchronously so an ended stream is not
    // painted as live while requests are still in flight (or if one fails).
    unawaited(refreshPersistedRoomsOnStartup());

    tabController.addListener(_handleStatusTabChange);

    _setupRefreshStrategy();
    _configSubscription = refreshConfigController.configChanges.listen((config) {
      if (!config.refreshFavoriteOnResume) _cancelPendingResumeRefresh();
      _setupRefreshStrategy();
    });

    listenFavorite();
    listenRoomChanged();
    listenRuntimeSites();
  }

  void _handleTagsChanged(List<LiveTag> tags) {
    if (isClosed) return;
    final selected = selectedTagId.value;
    if (selected != TagManagementController.allTagKey && !tags.any((tag) => tag.id == selected)) {
      _selectionTransaction = true;
      selectedTagId.value = TagManagementController.allTagKey;
      _selectionTransaction = false;
      currentPage = 1;
    }
    applyLocalFilter();
  }

  void _handleStatusTabChange() {
    if (isClosed) return;
    if (tabController.indexIsChanging) return;
    final animationValue = tabController.animation?.value ?? tabController.index.toDouble();
    if ((animationValue - tabController.index).abs() > 0.001) return;
    selectStatusIndex(tabController.index);
  }

  void _setupRefreshStrategy() {
    if (isClosed) return;
    _autoRefreshTimer?.cancel();
    final bool isEnabled = refreshConfigController.autoRefreshFavorite.value;
    final int interval = refreshConfigController.autoRefreshInterval.value;
    if (isEnabled && interval > 0) {
      _autoRefreshTimer = Timer.periodic(
        Duration(minutes: interval),
        (_) => unawaited(_fullRefreshRooms(showLoading: false)),
      );
    }
  }

  void debounceRefresh() {
    if (isClosed) return;
    // A local favourite change already schedules a complete refresh sooner
    // than the delayed resume pass. Keep only the user-owned trigger so one
    // change cannot publish two consecutive network snapshots.
    _cancelPendingResumeRefresh();
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 300), () {
      unawaited(_fullRefreshRooms(showLoading: false));
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (isClosed) return;
    if (state != AppLifecycleState.resumed) {
      // The desktop picture-in-picture window steals the main window's focus
      // when it is opened or clicked; the paused/hidden that follows is a
      // focus change, not "left the app", and must not arm the resume
      // refresh.
      if (Get.isRegistered<GlobalPlayerService>() && GlobalPlayerService.instance.player.isInPip.value) {
        return;
      }
      _cancelPendingResumeRefresh();
      return;
    }
    if (!refreshConfigController.refreshFavoriteOnResume.value) {
      _cancelPendingResumeRefresh();
      return;
    }
    final last = _lastFullRefreshAt;
    if (last == null || _now().difference(last) >= _resumeRefreshStaleAfter) {
      // Paint the retained snapshot first. JSON parsing and image URL updates
      // then land as one transaction instead of competing with the foreground
      // transition and producing several visibly different grids.
      _cancelPendingResumeRefresh();
      _resumeRefreshTimer = Timer(const Duration(milliseconds: 450), () {
        _resumeRefreshTimer = null;
        // 回到前台是后台刷新：沿用当前列表，不显示顶部刷新进度条；
        // 只有用户主动下拉刷新才展示进度条。
        unawaited(_fullRefreshRooms(showLoading: false, emitFinish: false, bypassFailureCooldown: true));
      });
    } else {
      // A full refresh may have completed after an earlier resumed event but
      // before its debounce expired. Do not let the older timer run anyway.
      _cancelPendingResumeRefresh();
    }
  }

  void _cancelPendingResumeRefresh() {
    _resumeRefreshTimer?.cancel();
    _resumeRefreshTimer = null;
  }

  @override
  void onClose() {
    _refreshEpoch++;
    WidgetsBinding.instance.removeObserver(this);
    tabController.removeListener(_handleStatusTabChange);
    tabController.dispose();
    subscription?.cancel();
    roomChangedSubscription?.cancel();
    _runtimeSitesSubscription?.cancel();
    _runtimeSitesRemovedSubscription?.cancel();
    _configSubscription?.cancel();
    _autoRefreshTimer?.cancel();
    _debounceTimer?.cancel();
    _cancelPendingResumeRefresh();
    _favoriteSnapshotTimer?.cancel();
    _progressPublishTimer?.cancel();
    for (final worker in _workers) {
      worker.dispose();
    }
    super.onClose();
  }

  void listenFavorite() {
    if (isClosed) return;
    subscription = EventBus.instance.listen('refresh_favorite_rooms', (data) {
      debounceRefresh();
    });
  }

  void listenRoomChanged() {
    if (isClosed) return;
    roomChangedSubscription = EventBus.instance.listen('refresh_room_changed', (data) {
      applyLocalFilter();
    });
  }

  void listenRuntimeSites() {
    if (isClosed) return;
    _runtimeSitesSubscription = EventBus.instance.listen('angel_runtime_sites_registered', (data) {
      final List<String> ids = <String>[
        if (data is Iterable)
          for (final Object? item in data) '$item'
        else if (data != null)
          '$data',
      ];
      onRuntimeSitesRegistered(ids);
    });
    _runtimeSitesRemovedSubscription = EventBus.instance.listen('angel_runtime_sites_removed', (data) {
      final List<String> ids = <String>[
        if (data is Iterable)
          for (final Object? item in data) '$item'
        else if (data != null)
          '$data',
      ];
      onRuntimeSitesRemoved(ids);
    });
  }

  /// 插件卸载后，选中平台或关注列表仍可能引用已移除的 `angel_*` 平台；
  /// 立即校正平台标签并重算列表，返回首页/关注页时就是最新信息。
  void onRuntimeSitesRemoved(Iterable<String> platformIds) {
    if (isClosed) return;
    final Set<String> ids = platformIds
        .map((String id) => id.trim().toLowerCase())
        .where((String id) => id.isNotEmpty)
        .toSet();
    if (ids.isEmpty) return;
    _verifiedRoomKeys.removeWhere((String key) {
      return ids.any((String id) => key.startsWith('$id|') || key.contains('|$id|') || key.endsWith('|$id'));
    });
    _handleShownPlatformsChanged();
  }

  /// 插件平台在运行期安装/升级/重新启用后，把这些平台下存量的关注房间
  /// 从「本会话已校验」里放出来重刷一次，避免它们停在启动时因平台未注册
  /// 而拿不到封面、主播名和标题的占位状态。
  void onRuntimeSitesRegistered(Iterable<String> platformIds) {
    if (isClosed) return;
    final Set<String> ids = platformIds
        .map((String id) => id.trim().toLowerCase())
        .where((String id) => id.isNotEmpty && Sites.isSupported(id))
        .toSet();
    if (ids.isEmpty) return;
    final List<LiveRoom> rooms = FavoriteRoomController.to.favoriteRooms.v
        .where((LiveRoom room) => ids.contains(room.normalizedPlatformId))
        .toList(growable: false);
    if (rooms.isEmpty) return;
    for (final LiveRoom room in rooms) {
      final String key = favoriteRoomIdentity(room);
      _verifiedRoomKeys.remove(key);
      _refreshFailureCooldown.remove(key);
    }
    void verifyAll() {
      if (isClosed) return;
      for (final String id in ids) {
        _verifyPlatformIfNeeded(id, ignoreStartup: true);
      }
    }

    final Future<void>? startup = _startupRefresh;
    if (startup != null) {
      unawaited(startup.whenComplete(verifyAll));
      return;
    }
    verifyAll();
  }

  /// Commits a settled platform page as one local filter transaction.
  ///
  /// The previous listener reset the tag and then changed the site in two Rx
  /// writes. Each write rebuilt and sorted the full favourites snapshot, so a
  /// single horizontal swipe could publish two different grids.
  void selectSiteIndex(int index) {
    if (isClosed) return;
    final availableSites = availableFavoriteSites;
    if (index < 0 || index >= availableSites.length) return;
    final nextPlatformId = availableSites[index].id;
    final resetTag = selectedTagId.value != TagManagementController.allTagKey;
    if (tabSiteIndex.value == index && selectedPlatformId == nextPlatformId && !resetTag) return;

    _selectionTransaction = true;
    tabSiteIndex.value = index;
    selectedPlatformId = nextPlatformId;
    if (resetTag) selectedTagId.value = TagManagementController.allTagKey;
    _selectionTransaction = false;
    currentPage = 1;
    applyLocalFilter(resyncSource: false);
    _verifyPlatformIfNeeded(nextPlatformId);
  }

  /// 从首页某个平台的「正在直播 → 全部」进入关注页时定位到该平台标签。
  void openFavoriteSiteForPlatform(String platformId) {
    if (isClosed) return;
    final List<String> siteIds = availableFavoriteSites.map((Site site) => site.id).toList(growable: false);
    selectSiteIndex(resolveFavoriteEntrySiteIndex(siteIds: siteIds, platformId: platformId));
  }

  void selectStatusIndex(int index) {
    if (isClosed) return;
    if (index < 0 || index >= tabController.length) return;
    final resetTag = selectedTagId.value != TagManagementController.allTagKey;
    if (tabOnlineIndex.value == index && !resetTag) return;

    _selectionTransaction = true;
    tabOnlineIndex.value = index;
    if (resetTag) selectedTagId.value = TagManagementController.allTagKey;
    _selectionTransaction = false;
    currentPage = 1;
    applyLocalFilter(resyncSource: false);
  }

  void animateToStatusIndex(int index) {
    if (isClosed) return;
    if (index < 0 || index >= tabController.length) return;
    if (tabController.index == index) {
      selectStatusIndex(index);
      return;
    }
    tabController.animateTo(index, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
  }

  void changeSelectedTag(String tagId) {
    if (isClosed) return;
    if (selectedTagId.value == tagId) return;
    currentPage = 1;
    selectedTagId.value = tagId;
  }

  /// 切到某个平台（或重新打开平台显示）时补验本会话还没校验过的房间。
  /// 启动时只跑可见平台，其余保持 unknown，不再让昨天的开播状态冒充现状。
  void _verifyPlatformIfNeeded(String platformId, {bool ignoreStartup = false}) {
    if (isClosed || platformId.isEmpty || platformId == Sites.allSite) return;
    if (!ignoreStartup && _startupRefresh != null) return;
    final List<LiveRoom> pending = FavoriteRoomController.to.favoriteRooms.v
        .where(
          (LiveRoom room) =>
              room.normalizedPlatformId == platformId && !_verifiedRoomKeys.contains(favoriteRoomIdentity(room)),
        )
        .toList(growable: false);
    if (pending.isEmpty) return;
    _verifiedRoomKeys.addAll(pending.map(favoriteRoomIdentity));
    unawaited(_runRoomRefresh(pending, showLoading: false, emitFinish: false, invalidateUnverified: true));
  }

  /// 「平台显示」开关变化后：选中的平台可能已被关掉，先校正标签索引再重算列表。
  void _handleShownPlatformsChanged() {
    final List<Site> sites = availableFavoriteSites;
    final int index = sites.indexWhere((Site site) => site.id == selectedPlatformId);
    _selectionTransaction = true;
    try {
      if (index >= 0) {
        if (tabSiteIndex.value != index) tabSiteIndex.value = index;
      } else if (sites.isNotEmpty) {
        tabSiteIndex.value = 0;
        selectedPlatformId = sites.first.id;
      }
    } finally {
      _selectionTransaction = false;
    }
    applyLocalFilter();
    // 平台重新打开后，之前跳过的房间要补验，不能一直是 unknown。
    for (final Site site in sites) {
      _verifyPlatformIfNeeded(site.id);
    }
  }

  List<LiveRoom> getAllRooms() {
    return List<LiveRoom>.from(FavoriteRoomController.to.favoriteRooms.v);
  }

  List<LiveRoom> getFilteredRoomsIgnoringLiveStatus() {
    final List<LiveRoom> source = roomsOnShownPlatforms(
      FavoriteRoomController.to.favoriteRooms.v,
      FavoriteRoomController.to.visibleHotAreasList,
    );

    final currentAvailableSites = availableFavoriteSites;
    if (tabSiteIndex.value < 0 || tabSiteIndex.value >= currentAvailableSites.length) {
      return [];
    }

    final activeSite = currentAvailableSites[tabSiteIndex.value];
    List<LiveRoom> siteFiltered = source;

    if (activeSite.id != Sites.allSite) {
      final siteId = activeSite.id.trim().toLowerCase();
      siteFiltered = source.where((room) {
        return room.normalizedPlatformId == siteId;
      }).toList();
    }

    if (selectedTagId.value == TagManagementController.allTagKey) {
      return siteFiltered;
    }

    return siteFiltered.where((room) {
      final List<String> ids = tagController.getTagsForRoom(room);
      return ids.contains(selectedTagId.value);
    }).toList();
  }

  List<LiveRoom> getFilteredRooms({Iterable<LiveRoom>? roomSnapshot, bool resyncSource = true}) {
    if (resyncSource) syncRooms(roomSnapshot: roomSnapshot);

    return _filterSyncedRooms();
  }

  List<LiveRoom> _filterSyncedRooms() {
    final currentAvailableSites = availableFavoriteSites;
    if (tabSiteIndex.value < 0 || tabSiteIndex.value >= currentAvailableSites.length) {
      return [];
    }
    return filteredSyncedRoomsForSite(currentAvailableSites[tabSiteIndex.value].id);
  }

  /// 关注页不再区分「已开播 / 录播 / 未开播」标签，统一按
  /// 已开播（含录播）在前、未开播在后的顺序拼成一份列表。
  List<LiveRoom> combinedRooms() {
    final seen = <String>{};
    final result = <LiveRoom>[];
    for (final source in [onlineRooms, replayRooms, offlineRooms]) {
      for (final room in source) {
        if (seen.add(room.identityKey)) result.add(room);
      }
    }
    return result;
  }

  List<LiveRoom> filteredSyncedRoomsForSite(String siteId) {
    // 「全部」页和相邻平台页都走这里；必须再按平台显示过滤一次，否则关掉
    // 显示的平台房间会从「全部」页或未刷新的相邻页里漏出来。
    List<LiveRoom> source = roomsOnShownPlatforms(combinedRooms(), FavoriteRoomController.to.visibleHotAreasList);

    if (siteId != Sites.allSite) {
      final normalizedSiteId = siteId.trim().toLowerCase();
      source = source.where((room) => room.normalizedPlatformId == normalizedSiteId).toList();
    }

    if (selectedTagId.value != TagManagementController.allTagKey) {
      source = source.where((room) {
        final List<String> ids = tagController.getTagsForRoom(room);
        return ids.contains(selectedTagId.value);
      }).toList();
    }

    return filterFavoriteRoomsByKeyword(source, searchKeyword.value);
  }

  int favoriteCountForSite(String siteId, {int? statusIndex}) {
    final Iterable<LiveRoom> source = statusIndex == null
        ? FavoriteRoomController.to.favoriteRooms.v
        : switch (statusIndex) {
            0 => onlineRooms,
            1 => replayRooms,
            2 => offlineRooms,
            _ => const <LiveRoom>[],
          };
    final Iterable<LiveRoom> visibleSource = roomsOnShownPlatforms(
      source,
      FavoriteRoomController.to.visibleHotAreasList,
    );
    if (siteId == Sites.allSite) return visibleSource.length;
    final normalizedSite = siteId.trim().toLowerCase();
    return visibleSource.where((room) => room.normalizedPlatformId == normalizedSite).length;
  }

  void syncRooms({Iterable<LiveRoom>? roomSnapshot}) {
    if (isClosed) return;
    final preview = roomSnapshot == null ? _verificationPreview : null;
    final List<LiveRoom> roomsBase = List<LiveRoom>.from(
      roomSnapshot ?? preview?.rooms ?? FavoriteRoomController.to.favoriteRooms.v,
    );
    _lastSyncedFavoriteSnapshot = _favoriteSnapshotSignature(roomsBase);
    // 被关掉显示的平台不参与关注列表展示（仍保留在关注数据里）。
    final List<String> shownPlatformIds = FavoriteRoomController.to.visibleHotAreasList;
    // 校验期间已确认开播的房间要覆盖预览里的 unknown 状态，否则首页横排
    // （只收 isLiveNow）必须等整批刷新结束才会有人。
    List<LiveRoom> mergeProgress(List<LiveRoom> rooms) =>
        preview == null ? rooms : applyFavoriteRefreshProgress(rooms, _progressPreviewUpdates);
    final List<LiveRoom> visibleBase = roomsOnShownPlatforms(roomsBase, shownPlatformIds);
    final List<LiveRoom> previewOnline = preview == null
        ? const <LiveRoom>[]
        : mergeProgress(roomsOnShownPlatforms(preview.onlineRooms, shownPlatformIds));
    final List<LiveRoom> previewOffline = preview == null
        ? const <LiveRoom>[]
        : mergeProgress(roomsOnShownPlatforms(preview.offlineRooms, shownPlatformIds));
    final List<LiveRoom> previewReplay = preview == null
        ? const <LiveRoom>[]
        : mergeProgress(roomsOnShownPlatforms(preview.replayRooms, shownPlatformIds));
    final nextOnline = preview != null
        ? previewOnline
        : visibleBase.where((r) => r.isLiveNow && r.isRecord == false).toList();
    final nextOffline = preview != null ? previewOffline : visibleBase.where((r) => !r.isPlayableNow).toList();
    final nextReplay = preview != null
        ? previewReplay
        : visibleBase.where((r) => r.effectiveLiveStatus == LiveStatus.replay).toList();

    final currentAvailableSites = favoriteSitesForRooms(roomsBase);
    var nextVisibleTags = <LiveTag>[];

    if (tabSiteIndex.value >= 0 && tabSiteIndex.value < currentAvailableSites.length) {
      final activeSite = currentAvailableSites[tabSiteIndex.value];
      // 关注页展示的是合并列表，标签栏也要覆盖已开播、录播与未开播的房间。
      final target = <LiveRoom>[...nextOnline, ...nextReplay, ...nextOffline];
      final Set<String> tagIds = {};
      final normalizedSiteId = activeSite.id.trim().toLowerCase();

      for (var room in target) {
        if (activeSite.id == Sites.allSite || room.normalizedPlatformId == normalizedSiteId) {
          final ids = tagController.getTagsForRoom(room);
          tagIds.addAll(ids);
        }
      }

      nextVisibleTags = tagController.tags.where((t) => tagIds.contains(t.id)).toList()
        ..sort((a, b) => a.order.compareTo(b.order));
    }

    nextOnline.sort((a, b) {
      if (selectedTagId.value == TagManagementController.allTagKey) {
        return _compareAudience(a, b);
      }
      int sa = _getRoomTagScore(a);
      int sb = _getRoomTagScore(b);
      if (sa != sb) return sb.compareTo(sa);
      return _compareAudience(a, b);
    });
    nextReplay.sort((a, b) {
      if (selectedTagId.value == TagManagementController.allTagKey) {
        return _compareAudience(a, b);
      }
      int sa = _getRoomTagScore(a);
      int sb = _getRoomTagScore(b);
      if (sa != sb) return sb.compareTo(sa);
      return _compareAudience(a, b);
    });

    // Build and sort plain lists first, then publish each result once. The old
    // clear/addAll/sort sequence notified every Obx grid several times for one
    // background refresh, causing visible hitches with many favourites.
    _assignIfSnapshotChanged(onlineRooms, nextOnline);
    _assignIfSnapshotChanged(offlineRooms, nextOffline);
    _assignIfSnapshotChanged(replayRooms, nextReplay);
    _assignIfSnapshotChanged(visibleTags, nextVisibleTags);
  }

  bool _isCurrentFavoriteSnapshotSynced() {
    return _lastSyncedFavoriteSnapshot == _favoriteSnapshotSignature(FavoriteRoomController.to.favoriteRooms.v);
  }

  int _favoriteSnapshotSignature(Iterable<LiveRoom> rooms) {
    return Object.hashAll(
      rooms.map(
        (room) => Object.hash(
          room.identityKey,
          room.effectiveLiveStatus,
          room.isRecord,
          room.title,
          room.nick,
          room.avatar,
          room.cover,
          room.area,
          room.watching,
          room.popularity,
          room.onlineViewers,
          room.totalViewers,
          room.followers,
          Object.hashAll(room.tagIds),
        ),
      ),
    );
  }

  void _refreshVisibleTagsFromSyncedRooms() {
    final sites = availableFavoriteSites;
    if (tabSiteIndex.value < 0 || tabSiteIndex.value >= sites.length) {
      _assignIfSnapshotChanged(visibleTags, const <LiveTag>[]);
      return;
    }
    final source = combinedRooms();
    final siteId = sites[tabSiteIndex.value].id;
    final tagIds = <String>{};
    for (final room in source) {
      if (siteId == Sites.allSite || room.normalizedPlatformId == siteId) {
        tagIds.addAll(tagController.getTagsForRoom(room));
      }
    }
    final next = tagController.tags.where((tag) => tagIds.contains(tag.id)).toList(growable: false)
      ..sort((left, right) => left.order.compareTo(right.order));
    _assignIfSnapshotChanged(visibleTags, next);
  }

  void _assignIfSnapshotChanged<T>(RxList<T> target, List<T> next) {
    if (target.length == next.length) {
      var identicalSnapshot = true;
      for (var index = 0; index < next.length; index++) {
        if (!identical(target[index], next[index])) {
          identicalSnapshot = false;
          break;
        }
      }
      if (identicalSnapshot) return;
    }
    target.assignAll(next);
  }

  int _compareAudience(LiveRoom left, LiveRoom right) {
    final app = SettingsService.to.app;
    return LiveRoom.compareAudienceRanking(
      left,
      right,
      preferRealOnline: app.preferRealOnlineCounts.v,
      platformEnabled: app.isRealOnlineEnabledFor,
    );
  }

  int _getRoomTagScore(LiveRoom liveroom) {
    final ids = tagController.getTagsForRoom(liveroom);
    if (ids.isEmpty) return 0;

    int highest = 0;
    const maxScore = 1000000;

    for (var id in ids) {
      final idx = tagController.tags.indexWhere((t) => id == t.id);
      if (idx != -1) {
        final tag = tagController.tags[idx];
        final score = maxScore - tag.order * 100;
        if (score > highest) highest = score;
      }
    }
    return highest;
  }

  void applyLocalFilter({bool resyncSource = true}) {
    if (isClosed) return;
    if (!resyncSource) _refreshVisibleTagsFromSyncedRooms();
    final filtered = getFilteredRooms(resyncSource: resyncSource);
    updateLocalReactivePool(filtered);
  }

  @override
  Future<void> refreshData() async {
    if (isClosed) return;
    // Pull-to-refresh is authoritative for this interaction. A resume event
    // queued just before the gesture must not follow it with another pass.
    _cancelPendingResumeRefresh();
    final startup = _startupRefresh;
    if (startup != null) {
      // BasePageView performs a one-time mobile/desktop layout notification.
      // Coalesce that request with the cold-start verification instead of
      // incrementing _refreshEpoch and cancelling the authoritative refresh.
      await startup;
      return;
    }
    currentPage = 1;
    // 只有用户主动刷新（下拉刷新等显式动作）才显示刷新进度条。
    await _fullRefreshFilterRooms(showLoading: true, bypassFailureCooldown: true);
  }

  /// 进入关注页（切换底栏、从其他入口打开）时在当前已展示信息上后台刷新。
  ///
  /// 保留当前快照，不清空、不显示刷新进度条；结果回来后整批替换。启动校验
  /// 或上一轮页面刷新还在进行时复用已有任务，避免快速切页叠加重复请求。
  Future<void> refreshOnPageVisible() async {
    if (isClosed) return;
    _cancelPendingResumeRefresh();
    final startup = _startupRefresh;
    if (startup != null) {
      // 启动刷新已经在拉取全部已显示平台的关注房间，无需再排一轮。
      await startup;
      return;
    }
    if (_pageVisibleRefreshInFlight || _activeRoomRefresh != null) return;
    _pageVisibleRefreshInFlight = true;
    try {
      await _fullRefreshRooms(showLoading: false);
    } finally {
      _pageVisibleRefreshInFlight = false;
    }
  }

  Future<void> _fullRefreshFilterRooms({required bool showLoading, bool bypassFailureCooldown = false}) async {
    if (isClosed) return;
    final roomsToRefresh = getFilteredRoomsIgnoringLiveStatus();
    await _runRoomRefresh(
      roomsToRefresh,
      showLoading: showLoading,
      invalidateUnverified: true,
      bypassFailureCooldown: bypassFailureCooldown,
    );
  }

  Future<void> _fullRefreshRooms({
    required bool showLoading,
    bool emitFinish = true,
    bool bypassFailureCooldown = false,
  }) async {
    if (isClosed) return;
    _cancelPendingResumeRefresh();
    final startup = _startupRefresh;
    if (startup != null) {
      // Cold-start verification already covers every favourite. Coalescing
      // lifecycle/timer events here prevents a second refresh from invalidating
      // the authoritative startup result halfway through its network pass.
      await startup;
      return;
    }
    final roomsToRefresh = getAllRooms();
    await _runRoomRefresh(
      roomsToRefresh,
      showLoading: showLoading,
      emitFinish: emitFinish,
      markFullRefresh: true,
      invalidateUnverified: true,
      bypassFailureCooldown: bypassFailureCooldown,
    );
  }

  Future<void> refreshPersistedRoomsOnStartup() {
    if (isClosed) return Future<void>.value();
    final current = _startupRefresh;
    if (current != null) return current;

    late final Future<void> operation;
    operation = _refreshPersistedRoomsOnStartupInternal().whenComplete(() {
      if (identical(_startupRefresh, operation)) _startupRefresh = null;
    });
    _startupRefresh = operation;
    return operation;
  }

  Future<void> _refreshPersistedRoomsOnStartupInternal() async {
    final persisted = List<LiveRoom>.from(FavoriteRoomController.to.favoriteRooms.v);
    // 关掉显示的平台不参与启动校验；legacy 数据也不会在这里被旧状态覆盖。
    final List<LiveRoom> toVerify = favoriteStartupRefreshRooms(
      persisted,
      FavoriteRoomController.to.visibleHotAreasList,
      selectedPlatformId: selectedPlatformId,
    );
    _verifiedRoomKeys
      ..clear()
      ..addAll(toVerify.map(favoriteRoomIdentity));
    _verificationPreview = buildFavoriteVerificationPreview(persisted);
    isVerifyingFavorites.value = true;
    if (persisted.isNotEmpty) {
      // Keep cached metadata and bucket positions, but publish every status as
      // unknown. This avoids both stale "live" claims and the clear/reorder/
      // reappear sequence that made launch feel visually unstable.
      applyLocalFilter();
      pageEmpty.value = false;
    } else {
      applyLocalFilter();
    }
    try {
      await _runRoomRefresh(
        toVerify,
        // 启动校验属于后台刷新：只更新卡片内容，不显示刷新进度条。
        showLoading: false,
        emitFinish: false,
        markFullRefresh: true,
        invalidateUnverified: true,
        bypassFailureCooldown: true,
      );
      // 本轮没校验的房间不能继续顶着上一次进程的「直播中」状态；等平台重新
      // 打开或用户切过去时再按需补验（见 _verifyPlatformIfNeeded）。
      if (!isClosed && toVerify.length != persisted.length) {
        final Set<String> verified = _verifiedRoomKeys;
        await FavoriteRoomController.to.mutateRoomsDurably((latest) {
          return latest
              .map(
                (room) => verified.contains(favoriteRoomIdentity(room))
                    ? room
                    : room.copyWith(status: false, liveStatus: LiveStatus.unknown),
              )
              .toList(growable: false);
        });
      }
    } finally {
      _verificationPreview = null;
      // 增量结果只对本次校验有效：下一轮刷新要重新开始攒，否则一次启动确认的
      // 状态会一直覆盖之后真实的下播/复播。取消待发布的节流回调在前、清空在后，
      // 否则回调会拿空表重算一次，把刚校验出的结果又擦掉一帧。
      _progressPublishTimer?.cancel();
      _progressPublishTimer = null;
      _progressPreviewUpdates.clear();
      // Also restores a useful offline/unknown view if a controller-level
      // exception interrupted a current refresh. The disposed view must not
      // be rebuilt, nor may it read settings already released during exit.
      if (!isClosed) {
        isVerifyingFavorites.value = false;
        favoriteRefreshRevision.value++;
        applyLocalFilter();
        for (final Site site in availableFavoriteSites) {
          _verifyPlatformIfNeeded(site.id, ignoreStartup: true);
        }
      }
    }
  }

  Future<void> _runRoomRefresh(
    List<LiveRoom> rooms, {
    required bool showLoading,
    bool emitFinish = true,
    bool markFullRefresh = false,
    bool invalidateUnverified = false,
    bool bypassFailureCooldown = false,
  }) {
    if (isClosed) return Future<void>.value();
    final completion = Completer<void>();
    final operation = completion.future;
    // The latest queued pass includes the lock wait as well as its own work.
    // An older completion must not clear ownership of a newer queued pass.
    _activeRoomRefresh = operation;
    // One refresh owns the snapshot transaction at a time. The former epoch
    // scheme cancelled whichever pass happened to finish second; a lifecycle
    // resume 450 ms after launch could therefore discard startup verification
    // and leave failed rooms with yesterday's live bit.
    final pending = _refreshLock.synchronized<void>(() async {
      if (isClosed) return;
      final refreshEpoch = _refreshEpoch;
      if (showLoading) loadding.value = true;
      try {
        final updates = await _refreshRoomDetails(
          rooms,
          refreshEpoch: refreshEpoch,
          bypassFailureCooldown: bypassFailureCooldown,
          // 每完成一个房间就合并进当前快照并发布一次。启动时要校验的所有房间
          // 一起回来才算完的话，首页「正在直播」横排得等最慢的那个请求（单房
          // 超时 10s），用户看到的就是「一直刷不出来」。增量发布把第一个返回
          // 的房间立刻交到界面上，后面的陆续补上。
          onProgress: (progress) => _publishRefreshProgress(progress),
        );
        if (refreshEpoch != _refreshEpoch || isClosed) return;

        final startedRooms = <LiveRoom>[];
        try {
          await FavoriteRoomController.to.mutateRoomsDurably((latest) {
            final previousByKey = <String, LiveRoom>{
              for (final room in latest) favoriteRoomIdentity(room): room,
            };
            for (final updated in updates.values) {
              if (isFavoriteLiveStartTransition(previousByKey[favoriteRoomIdentity(updated)], updated)) {
                startedRooms.add(updated);
              }
            }
            final merged = invalidateUnverified
                ? mergeAuthoritativeFavoriteRefresh(latest, rooms.map(favoriteRoomIdentity), updates)
                : mergeFavoriteRoomUpdates(latest, updates);
            return merged.rooms;
          });
        } catch (error, stackTrace) {
          developer.log(
            'Persist favorite room refresh failed',
            name: 'FavoriteController',
            error: error,
            stackTrace: stackTrace,
          );
        }
        if (markFullRefresh) {
          _lastFullRefreshAt = _now();
          // A resumed event can arrive while this pass is in flight. The
          // completed full snapshot is newer than that event, so its delayed
          // timer must not enqueue the same network work again.
          _cancelPendingResumeRefresh();
        }
        // 增量缓存只服务「预览快照还挂着」这段窗口：那时列表是 unknown 底子，
        // 靠增量把已确认的开播叠回来。启动校验的清理留给
        // _refreshPersistedRoomsOnStartupInternal 的 finally —— 那里预览先失效、
        // 增量再清空、最后才重算，横排不会经历「预览仍 unknown + 增量已空」的
        // 中间态。在这里清就会把刚落盘的确认结果从画面上抹掉一帧。
        //
        // 普通刷新没有预览快照，mergeProgress 本就不看增量表，直接丢掉不影响画面。
        if (_verificationPreview == null) {
          _progressPublishTimer?.cancel();
          _progressPublishTimer = null;
          _progressPreviewUpdates.clear();
          favoriteRefreshRevision.value++;
        }
        applyLocalFilter();
        unawaited(_notifyLiveStarts(startedRooms));
        if (emitFinish) EventBus.instance.emit('refresh_favorite_finish', true);
      } finally {
        if (showLoading && refreshEpoch == _refreshEpoch && !isClosed) {
          loadding.value = false;
        }
      }
    });
    unawaited(
      pending.then(
        (_) {
          if (identical(_activeRoomRefresh, operation)) _activeRoomRefresh = null;
          completion.complete();
        },
        onError: (Object error, StackTrace stack) {
          if (identical(_activeRoomRefresh, operation)) _activeRoomRefresh = null;
          completion.completeError(error, stack);
        },
      ),
    );
    return operation;
  }

  Future<void> _notifyLiveStarts(List<LiveRoom> rooms) async {
    if (rooms.isEmpty || isClosed) return;
    if (!PlatformUtils.isOhos) return;
    if (!SettingsService.to.app.enableLiveStartNotification.value) return;
    await notifyFavoriteLiveStarts(rooms);
  }

  Future<Map<String, LiveRoom>> _refreshRoomDetails(
    List<LiveRoom> rooms, {
    required int refreshEpoch,
    required bool bypassFailureCooldown,
    void Function(Map<String, LiveRoom> updates)? onProgress,
  }) async {
    final valid = rooms
        .where((r) => (r.platform?.isNotEmpty ?? false) && (r.roomId?.isNotEmpty ?? false))
        .toList(growable: false);
    if (valid.isEmpty) return const <String, LiveRoom>{};

    final concurrency = RefreshConfigController.normalizeMaxConcurrentRefresh(
      refreshConfigController.maxConcurrentRefresh.value,
    );
    // Reuse one adapter per platform inside a refresh pass. Besides reducing
    // allocation, this lets cookie/device/bootstrap requests use single-flight
    // state while the bounded I/O workers refresh several cards concurrently.
    final siteCache = <String, LiveSite>{};
    final pendingUpdates = <String, LiveRoom>{};
    // One entry per room that could not be refreshed. They are reported as a
    // single summary line below: a stack trace per room used to bury the log
    // whenever several rooms were offline, rate-limited or timing out at once.
    final failedRooms = <String>[];
    final results = await boundedAsyncMap<LiveRoom, ({String key, LiveRoom room})>(
      valid,
      maxConcurrent: concurrency,
      task: (room) async {
        final updated = await _refreshOneRoom(
          room,
          siteCache,
          bypassFailureCooldown: bypassFailureCooldown,
          failedRooms: failedRooms,
        );
        if (updated == null) return null;
        // Match by the requested favourite identity, not a canonical id that a
        // platform may return (Douyin room ids, for example, can change to the
        // stable web rid). Keep the stored identity stable for tags and keys.
        return (key: _roomKey(room), room: bindFavoriteRefreshResultToRequest(room, updated));
      },
      shouldCancel: () => refreshEpoch != _refreshEpoch || isClosed,
      onResult: (result) {
        // 单个房间返回就先发布一次。这样首页横排、关注页的状态标签不用等到
        // 整批结束，慢的房间不会拖住已经拿到的结果。
        if (result == null || refreshEpoch != _refreshEpoch) return;
        onProgress?.call(<String, LiveRoom>{result.key: result.room});
      },
    );
    if (refreshEpoch != _refreshEpoch || isClosed) return const <String, LiveRoom>{};
    if (failedRooms.isNotEmpty) {
      developer.log(
        'Favorite refresh failed for ${failedRooms.length} room(s): ${summarizeFavoriteRefreshFailures(failedRooms)}',
        name: 'FavoriteController',
      );
    }
    for (final update in results.whereType<({String key, LiveRoom room})>()) {
      pendingUpdates[update.key] = update.room;
    }
    return pendingUpdates;
  }

  /// 把单个房间的刷新结果立刻合进当前快照并发布一次。
  ///
  /// 只合并「这一次请求过的房间」，不碰其它平台 / 标签下没被刷新的房间；合并
  /// 规则与整批结束时完全一致（[mergeAuthoritativeFavoriteRefresh] 或
  /// [mergeFavoriteRoomUpdates]），所以增量发布不会和最终结果打架。
  ///
  /// 写盘仍然只在整批结束时做一次：每拿到一个房间都落盘，会让启动时几十个房间
  /// 变成几十次编码写入，得不偿失 —— 界面的即时性是目的，持久化不必跟着拆细。
  void _publishRefreshProgress(Map<String, LiveRoom> progress) {
    if (isClosed || progress.isEmpty) return;
    _verifiedRoomKeys.addAll(progress.keys);
    _progressPreviewUpdates.addAll(progress);
    // 校验期间的预览快照把所有房间标成 unknown，首页横排（只收 isLiveNow）
    // 因此在启动瞬间是空的。把已确认的结果写进预览，横排就能立刻出人。
    //
    // 并发 4 时常常几个房间几乎同时返回，逐个重算整张列表是白烧 CPU。合并到
    // 一帧里只重算一次；界面首次出人的延迟仍在那一帧之内（约 16ms）。
    _progressPublishTimer?.cancel();
    _progressPublishTimer = Timer(Duration.zero, () {
      _progressPublishTimer = null;
      if (isClosed) return;
      favoriteRefreshRevision.value++;
      applyLocalFilter(resyncSource: false);
    });
  }

  Timer? _progressPublishTimer;

  /// 本批已确认的结果，供 [getFilteredRooms] 在预览快照上叠加。
  final Map<String, LiveRoom> _progressPreviewUpdates = <String, LiveRoom>{};

  Future<LiveRoom?> _refreshOneRoom(
    LiveRoom liveroom,
    Map<String, LiveSite> siteCache, {
    required bool bypassFailureCooldown,
    required List<String> failedRooms,
  }) async {
    final key = _roomKey(liveroom);
    final failedAt = _refreshFailureCooldown[key];
    if (!bypassFailureCooldown && failedAt != null && _now().difference(failedAt) < _refreshFailureRetryAfter) {
      // Suppressed by the retry cooldown: the room already failed a moment ago,
      // so it is not reported again.
      return null;
    }

    try {
      final platform = liveroom.normalizedPlatformId;
      final liveSite = siteCache.putIfAbsent(platform, () => createRoomRefreshSite(platform));
      final operation = liveSite is LiveSiteRoomRefresher
          ? (liveSite as LiveSiteRoomRefresher).getRoomDetailForRefresh(liveroom.normalizedIdentityCopy())
          : liveSite.getRoomDetail(liveroom.normalizedIdentityCopy());
      final result = await operation.timeout(_roomRefreshTimeout);
      if (isClosed) return null;
      _refreshFailureCooldown.remove(key);
      return result;
    } catch (error, stackTrace) {
      if (isClosed) return null;
      _refreshFailureCooldown[key] = _now();

      final String reason = error is FormatException && error.message == 'Huya room metadata is unavailable'
          ? 'unavailable'
          : error.runtimeType.toString();
      if (error is! Exception) {
        // Not an Exception: a programming error. Keep the full report.
        developer.log(
          'Favorite room refresh error: ${_refreshFailureLabel(liveroom, reason)}',
          name: 'FavoriteController',
          error: error,
          stackTrace: stackTrace,
        );
      }
      // Routine failure (a room went offline, a platform rate-limited us, the
      // request timed out, the body could not be parsed): the summary line names
      // the room and the reason type is enough to tell them apart.
      failedRooms.add(_refreshFailureLabel(liveroom, reason));

      return null;
    }
  }

  String _refreshFailureLabel(LiveRoom liveroom, String reason) {
    final String platform = liveroom.normalizedPlatformId;
    final String roomId = liveroom.roomId?.trim() ?? '';
    final String nick = liveroom.nick?.trim() ?? '';
    final String title = liveroom.title?.trim() ?? '';
    final String name = nick.isNotEmpty ? nick : title;
    final String identity = roomId.isEmpty
        ? platform
        : platform.isEmpty
        ? roomId
        : '$platform/$roomId';
    final String detail = identity.isEmpty
        ? reason
        : reason.isEmpty
        ? identity
        : '$identity，$reason';
    return name.isEmpty ? detail : '$name（$detail）';
  }

  String _roomKey(LiveRoom liveroom) => favoriteRoomIdentity(liveroom);
}

/// One line naming the rooms a refresh pass could not update.
///
/// The list is capped: a pass over a large favourites list with no network used
/// to emit a stack trace per room, which hid everything else in the log.
String summarizeFavoriteRefreshFailures(List<String> failures, {int max = 6}) {
  if (failures.isEmpty) return '';
  final String head = failures.take(max).join(' · ');
  final int hidden = failures.length - max;
  return hidden <= 0 ? head : '$head · …(+$hidden)';
}
