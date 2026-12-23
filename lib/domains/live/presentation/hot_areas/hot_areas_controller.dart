import 'dart:async';

import 'package:livepool/core/index.dart';
import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';

class HotAreasController extends GetxController {
  final sites = <Site>[].obs;

  /// 「平台显示」/「已隐藏的平台」分区的展开状态；默认展开，落盘保存，
  /// 下次进入 App 时恢复上次的展示状态。
  final visibleSectionExpanded = true.obs;
  final hiddenSectionExpanded = true.obs;
  static const String visibleSectionExpandedKey = 'platformVisibleSectionExpanded';
  static const String hiddenSectionExpandedKey = 'platformHiddenSectionExpanded';
  Worker? _angelOptionWorker;
  Worker? _runtimeSitesWorker;

  @override
  void onInit() {
    visibleSectionExpanded.value = HivePrefUtil.getBool(visibleSectionExpandedKey) ?? true;
    hiddenSectionExpanded.value = HivePrefUtil.getBool(hiddenSectionExpandedKey) ?? true;
    _loadSites();
    _runtimeSitesWorker = ever(FavoriteRoomController.to.runtimeSitesRevision, (_) => _loadSites());
    if (Get.isRegistered<AppSettingsController>()) {
      // 解锁/隐藏 Angel 插件入口后，平台显示页要立刻出现或收起插件平台。
      _angelOptionWorker = ever(Get.find<AppSettingsController>().angelPluginOptionVisible, (_) => _loadSites());
    }
    super.onInit();
  }

  void toggleVisibleSectionExpanded() {
    visibleSectionExpanded.toggle();
    unawaited(HivePrefUtil.setBool(visibleSectionExpandedKey, visibleSectionExpanded.value));
  }

  void toggleHiddenSectionExpanded() {
    hiddenSectionExpanded.toggle();
    unawaited(HivePrefUtil.setBool(hiddenSectionExpandedKey, hiddenSectionExpanded.value));
  }

  void _loadSites() {
    final savedIds = FavoriteRoomController.to.hotAreasList.v;
    final supported = Sites.supportSites;
    final supportedById = <String, Site>{for (final Site site in supported) site.id: site};
    final List<String> orderIds = <String>[...savedIds, ...supportedById.keys];
    final Set<String> seen = <String>{};
    final List<Site> loaded = <Site>[];
    for (var rawId in orderIds) {
      final id = rawId.trim().toLowerCase();
      if (!seen.add(id)) continue;
      final siteElement = supportedById[id];
      if (siteElement != null) loaded.add(siteElement);
    }
    if (sites.isEmpty) {
      sites.addAll(loaded);
    } else {
      sites.assignAll(loaded);
    }
  }

  @override
  void onClose() {
    _angelOptionWorker?.dispose();
    _angelOptionWorker = null;
    _runtimeSitesWorker?.dispose();
    _runtimeSitesWorker = null;
    super.onClose();
  }

  Color get themeColor => SettingsService.to.theme.themeColor;

  bool isSiteVisible(String id) {
    return FavoriteRoomController.to.visibleHotAreasList.contains(id);
  }

  /// 平台开关状态只有一个来源：[FavoriteRoomController.visibleHotAreasList]。
  ///
  /// 开关为关平台（不管是用户手动关掉，还是从未打开过、不在 hotAreasList
  /// 里）都必须归入「已隐藏的平台」，否则页面会出现“开关是关的却留在
  /// 平台显示列表里”的冲突状态。hiddenPlatformIds 仍保留用于阻止插件平台
  /// 被自动补装时重新打开，但不再用来决定条目归属哪个分区。
  bool isPlatformHidden(String id) => !isSiteVisible(id);

  /// 已打开的平台，按首页标签顺序/可见列表顺序排。
  List<Site> get visibleSites => sites.where((Site site) => isSiteVisible(site.id)).toList(growable: false);

  /// 所有开关为关的平台（含从未启用过的平台），统一放在页面下方，
  /// 打开开关后回到上面的平台显示列表。
  List<Site> get hiddenSites => sites.where((Site site) => !isSiteVisible(site.id)).toList(growable: false);

  void onChanged(String id, bool value) {
    final FavoriteRoomController favorites = FavoriteRoomController.to;
    if (!value) {
      final List<String> visible = favorites.visibleHotAreasList;
      if (!visible.contains(id)) return;
      if (visible.length <= 1) {
        ToastUtil.show(i18n('at_least_one_platform_required'));
        return;
      }
    }
    // 同时记录显式隐藏：插件平台启动时会被扫描器重新补进 hotAreasList，
    // 没有这条记录，关掉的插件平台重启后又会出现。
    favorites.setPlatformShown(id, shown: value);
    final List<String> currentVisible = favorites.visibleHotAreasList;

    final currentPreference = favorites.preferPlatform.v;
    if (currentVisible.isNotEmpty && !currentVisible.contains(currentPreference)) {
      favorites.preferPlatform.v = currentVisible.first;
    }

    final Set<String> shownIds = favorites.hotAreasList.toSet();
    final List<Site> sortedSites = <Site>[
      ...sites.where((Site item) => shownIds.contains(item.id)),
      ...sites.where((Site item) => !shownIds.contains(item.id)),
    ];

    sites.assignAll(sortedSites);
  }

  /// 拖动排序。
  ///
  /// 下标来自页面渲染的那个列表，也就是 [visibleSites]，不是 [sites]。
  /// 两者长度不等（[sites] 里还夹着被隐藏的平台），拿 `sites[oldIndex]`
  /// 定位条目会在隐藏平台夹在中间时整错一格，拖动看起来「移错了人」。
  void onReorder(int oldIndex, int newIndex) {
    final List<Site> shown = visibleSites;
    if (oldIndex < 0 || oldIndex >= shown.length) return;
    if (newIndex < 0) return;
    final List<String> currentSavedIds = List<String>.from(FavoriteRoomController.to.hotAreasList.v);
    if (currentSavedIds.length <= 1 || !currentSavedIds.contains(shown[oldIndex].id)) return;
    if (newIndex > oldIndex) newIndex -= 1;

    final List<Site> reordered = List<Site>.from(shown);
    final Site item = reordered.removeAt(oldIndex);
    reordered.insert(newIndex.clamp(0, reordered.length), item);

    // 只把开关为开的那部分写回首页顺序；从没打开过的平台不在
    // hotAreasList 里，拖它们本来就被禁用了，这里顺带保证不会凭空塞进去。
    // 未解锁时被门控隐藏的 Angel 平台仍保留在 hotAreasList 中，按原位置写回，
    // 不能因为一次拖动就丢掉用户之前给它们排好的顺序。
    final Set<String> saved = currentSavedIds.toSet();
    final Set<String> visibleSavedIds = <String>{
      for (final Site site in shown)
        if (saved.contains(site.id)) site.id,
    };
    final List<String> reorderedSavedIds = <String>[
      for (final Site site in reordered)
        if (saved.contains(site.id)) site.id,
    ];
    int nextVisible = 0;
    final List<String> newOrder = <String>[
      for (final String id in currentSavedIds)
        if (visibleSavedIds.contains(id)) reorderedSavedIds[nextVisible++] else id,
    ];
    sites.assignAll(<Site>[...reordered, ...hiddenSites]);
    FavoriteRoomController.to.hotAreasList.v = newOrder;
  }

  /// 把某个已显示的平台直接挪到可见列表最前面（一键置顶）。
  void moveToTop(String id) {
    final currentSavedIds = List<String>.from(FavoriteRoomController.to.hotAreasList.v);
    if (FavoriteRoomController.to.visibleHotAreasList.length <= 1 ||
        !currentSavedIds.contains(id) ||
        currentSavedIds.first == id) {
      return;
    }
    final updated = movePlatformIdToTop(currentSavedIds, id);
    final Set<String> updatedSet = updated.toSet();
    final List<Site> shown = <Site>[];
    for (final String item in updated) {
      final Site? site = sites.firstWhereOrNull((Site element) => element.id == item);
      if (site != null) shown.add(site);
    }
    // 其余可见平台（含从没打开过的）保持原顺序跟在后面，避免它们从列表里消失。
    for (final Site site in visibleSites) {
      if (!updatedSet.contains(site.id)) shown.add(site);
    }
    sites.assignAll(<Site>[...shown, ...hiddenSites]);
    FavoriteRoomController.to.hotAreasList.v = updated;
  }
}

/// 把 [id] 移到可见平台顺序的最前面，其余平台保持原有相对顺序。
List<String> movePlatformIdToTop(List<String> visibleIds, String id) {
  if (!visibleIds.contains(id)) return List<String>.from(visibleIds);
  return <String>[id, ...visibleIds.where((String item) => item != id)];
}
