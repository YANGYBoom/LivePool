import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/data/area_visibility_store.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/presentation/areas/area_display_config.dart';
import 'package:livepool/domains/live/presentation/areas/area_liveness_controller.dart';

class FavoriteAreasController extends GetxController {
  final tabSiteIndex = 0.obs;

  /// The platform whose tab is showing.
  ///
  /// Observable because the edit affordance is only offered for a single
  /// platform, so the AppBar has to recompute when the tab changes.
  final selectedSiteId = Sites.allSite.obs;

  /// Bumped whenever the platform visibility settings change.
  ///
  /// The favourite list is read from persistent storage, so it does not
  /// change by itself when the settings do. The page observes this counter to
  /// re-project the list.
  final visibilityRevision = 0.obs;

  /// Whether the grid is in drag-to-reorder mode.
  ///
  /// Kept here rather than in the page so the AppBar action and the grid stay
  /// in agreement across rebuilds, and so a platform switch can drop the mode
  /// without leaving stale handles behind.
  final isEditing = false.obs;

  /// Mirrors the store's budget; the write path enforces it, this exposes it to
  /// the page for copy and affordance decisions.
  static const int maxAreasPerPlatform =
      FavoriteRoomController.maxFavoriteAreasPerPlatform;

  /// Remembers which areas currently have no rooms, for the degraded look.
  ///
  /// Owned by this controller rather than by the page because the verdicts have
  /// to survive a platform switch: coming back to a tab should not re-probe
  /// every card and flash it from degraded back to normal.
  late final AreaLivenessController liveness;

  @override
  void onInit() {
    super.onInit();
    liveness = Get.put(AreaLivenessController(), tag: 'favorite_areas');
    AreaVisibilityStore.instance.revision.addListener(_onVisibilityChanged);
  }

  @override
  void onClose() {
    AreaVisibilityStore.instance.revision.removeListener(_onVisibilityChanged);
    if (Get.isRegistered<AreaLivenessController>(tag: 'favorite_areas')) {
      Get.delete<AreaLivenessController>(tag: 'favorite_areas');
    }
    super.onClose();
  }

  void _onVisibilityChanged() {
    if (isClosed) return;
    visibilityRevision.value += 1;
  }

  /// Read the persisted observable inside the page's Obx instead of retaining
  /// the list object that happened to exist when this route was opened.
  List<LiveArea> get favoriteAreas => FavoriteRoomController.to.favoriteAreas.v;

  /// The favourite areas that are still visible in the platform's
  /// visibility settings.
  ///
  /// A hidden area stays saved - the user only hid it from the directory -
  /// but it must not be offered as an entry point anywhere else. Each area is
  /// checked against the hidden list of its own platform, so the "all
  /// platforms" tab filters every platform correctly.
  List<LiveArea> get visibleFavoriteAreas {
    final List<LiveArea> areas = favoriteAreas;
    if (areas.isEmpty) return areas;
    final Map<String, Set<String>> hiddenByPlatform = <String, Set<String>>{};
    return areas.where((LiveArea area) {
      final String platform = (area.platform ?? '').trim().toLowerCase();
      if (platform.isEmpty) return true;
      final Set<String> hidden = hiddenByPlatform.putIfAbsent(
        platform,
        () => AreaVisibilityStore.instance.hiddenFor(platform),
      );
      return !isAreaHidden(area, hidden);
    }).toList(growable: false);
  }

  /// The visible favourite areas belonging to [siteId], in persisted order.
  ///
  /// [Sites.allSite] means "every platform", which is only ever a reading
  /// surface; reordering always addresses one platform at a time.
  List<LiveArea> visibleAreasFor(String siteId) {
    final List<LiveArea> visible = visibleFavoriteAreas;
    if (siteId == Sites.allSite) return visible;
    return visible
        .where((area) => area.platform == siteId)
        .toList(growable: false);
  }

  /// How many more areas [siteId] may accept before hitting the cap.
  ///
  /// Counts every saved area of that platform, hidden ones included: hiding an
  /// entry does not free a slot, otherwise a user could hide and re-add to
  /// exceed the budget the store enforces.
  int remainingSlotsFor(String siteId) {
    if (siteId == Sites.allSite) return 0;
    final remaining =
        maxAreasPerPlatform - areaCountForPlatform(favoriteAreas, siteId);
    return remaining < 0 ? 0 : remaining;
  }

  bool canAddTo(String siteId) => remainingSlotsFor(siteId) > 0;

  /// Reordering is per platform: the aggregate tab has no cross-platform
  /// ordering to write, so it must not offer the mode at all.
  bool canReorder(String siteId) => siteId != Sites.allSite;

  void selectSite(int index, String siteId) {
    if (selectedSiteId.value != siteId && isEditing.value) {
      // Drag handles belong to the slice the gesture started on. Carrying the
      // mode into another platform would show handles nothing can reorder.
      isEditing.value = false;
    }
    selectedSiteId.value = siteId;
    tabSiteIndex.value = index;
  }

  void toggleEditing() => isEditing.value = !isEditing.value;

  /// Commits a reorder performed inside the [siteId] tab.
  ///
  /// Callers must check [canReorder] first.
  Future<bool> reorder(String siteId, List<LiveArea> orderedSlice) {
    if (!canReorder(siteId)) return Future<bool>.value(false);
    return FavoriteRoomController.to.reorderAreasDurably(orderedSlice);
  }

  Future<bool> remove(LiveArea area) {
    return FavoriteRoomController.to.removeAreaDurably(area);
  }
}