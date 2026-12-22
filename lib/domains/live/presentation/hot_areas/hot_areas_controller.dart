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

  @override
  void onInit() {
    visibleSectionExpanded.value = HivePrefUtil.getBool(visibleSectionExpandedKey) ?? true;
    hiddenSectionExpanded.value = HivePrefUtil.getBool(hiddenSectionExpandedKey) ?? true;
    _loadSites();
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
    super.onClose();
  }

  Color get themeColor => SettingsService.to.theme.themeColor;

  bool isSiteVisible(String id) {
    return FavoriteRoomController.to.visibleHotAreasList.contains(id);
  }

  /// 用户显式关掉的平台 id（小写）。
  ///
  /// 判「已隐藏」不能拿 `hotAreasList` 反着推：`sites` 装的是全部 34 个平台，
  /// 而 `hotAreasList` 只是首页标签顺序，两者天然不等。曾经用
  /// `!isSiteVisible` 写这个判定，结果把「没进过首页标签栏的平台」全算成
  /// 已隐藏，页面顶部凭空多出一整屏关闭状态的条目。显式关闭记录
  /// [FavoriteRoomController.hiddenPlatformIds] 才是唯一可信来源。
  Set<String> get _hiddenPlatformIdSet =>
      FavoriteRoomController.to.hiddenPlatformIds.v.map((String id) => id.trim().toLowerCase()).toSet();

  bool isPlatformHidden(String id) => _hiddenPlatformIdSet.contains(id.trim().toLowerCase());

  /// 未显式隐藏的平台，按 [sites] 顺序；前段即首页标签顺序。
  ///
  /// 这里仍可能有开关为关闭的条目（从未进过 `hotAreasList` 的平台），
  /// 但它们是「没打开过」而不是「被关掉」，继续留在下面这块列表里，
  /// 用户可以就地打开。
  List<Site> get visibleSites => sites.where((Site site) => !isPlatformHidden(site.id)).toList(growable: false);

  /// 已隐藏的平台。
  ///
  /// 原来页面只渲染 [sites] 一个列表，关掉的平台被排到末尾 —— 34 个平台的
  /// 列表里它们要滚到底才看得见，用户关掉之后基本找不到「重新打开」的位置。
  /// 拆成两个分区后，可见平台在前、已隐藏的平台单独成块放在页面下方。
  List<Site> get hiddenSites => sites.where((Site site) => isPlatformHidden(site.id)).toList(growable: false);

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
