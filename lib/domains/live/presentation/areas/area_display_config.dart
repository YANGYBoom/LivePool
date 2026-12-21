import 'dart:convert';

import 'package:livepool/core/models/live_area.dart';
import 'package:livepool/core/models/live_category.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';

/// Per-site display configuration for the areas directory.
///
/// `LiveSite.getCategores` always answers with a two-level structure: top-level
/// categories that each carry their children. The areas page draws a second tab
/// bar for those top-level categories, which is right for a platform with a
/// couple of entries each - the extra tab layer fragments a list that could be
/// read in one screen.
///
/// Sites in [flatAreaSites] render flat; unlisted sites keep the two-level tabs.
const Set<String> flatAreaSites = <String>{
  Sites.douyinSite,
  Sites.yySite,
  Sites.acfunSite,
  Sites.kilakilaSite,
  Sites.weiboSite,
  Sites.jdLiveSite,
  Sites.soopSite,
  Sites.picartoSite,
  Sites.twitcastingSite,
  Sites.inkeSite,
  Sites.chzzkSite,
  Sites.bigoSite,
  Sites.pandaLiveSite,
  Sites.fc2LiveSite,
  Sites.steamBroadcastSite,
  Sites.kugouLiveSite,
  Sites.baiduLiveSite,
  Sites.sixRoomSite,
  Sites.lookLiveSite,
};

/// Whether [siteId] opted into the flat directory rendering.
bool isFlatAreaSite(String siteId) => flatAreaSites.contains(siteId.trim().toLowerCase());

/// Whether the areas directory of one site should render flat.
///
/// Two cases:
/// * the site answered with at most one top-level category - flattening just
///   spreads its children, and a single-tab layer carries no information, so
///   this applies automatically;
/// * the site is listed in [flatAreaSites] - several groups but few entries
///   overall, where showing everything at once beats switching tabs.
bool shouldFlattenCategories(String siteId, List<LiveCategory> categories) =>
    categories.length <= 1 || isFlatAreaSite(siteId);

/// Drops top-level categories that have no areas left.
///
/// A category can end up empty either because the server returned it without
/// children or because every area under it was hidden in the visibility
/// settings. Either way the tab carries no information, so it should not be
/// rendered at all.
List<T> dropEmptyCategories<T extends LiveCategory>(List<T> categories) {
  return categories.where((category) => category.children.isNotEmpty).toList();
}

/// Whether one area is hidden by the platform's visibility settings.
///
/// An area without an identity key cannot be matched against the stored
/// hidden keys, so it stays visible: hiding it would require a guess.
bool isAreaHidden(LiveArea area, Set<String> hiddenKeys) {
  if (hiddenKeys.isEmpty) return false;
  final String? key = area.identityKey;
  if (key == null) return false;
  return hiddenKeys.contains(key);
}

/// Removes the areas hidden in the platform's visibility settings.
///
/// The function is pure so the areas page can re-project its cached
/// catalogue locally whenever the settings change, without waiting for a
/// network round-trip. Categories that end up empty are dropped as well, so
/// the tab layer never carries a dead entry.
///
/// The result never shares a child list with the input: the areas page
/// rewrites the published child list in place while paging, and the raw
/// catalogue it projects from must stay complete.
List<T> filterHiddenAreas<T extends LiveCategory>(List<T> categories, Set<String> hiddenKeys) {
  if (hiddenKeys.isEmpty) return categories;
  final List<T> result = <T>[];
  for (final T category in categories) {
    final List<LiveArea> visible = category.children
        .where((LiveArea area) => !isAreaHidden(area, hiddenKeys))
        .toList(growable: false);
    if (visible.isEmpty) continue;
    result.add(_rebuildCategory(category, visible));
  }
  return result;
}

/// Rebuilds a category with a new child list.
///
/// [LiveCategory.children] is a plain final list, so a filtered copy has to
/// be wrapped in a category of the same runtime type. Unknown subtypes fall
/// back to a plain [LiveCategory].
T _rebuildCategory<T extends LiveCategory>(T category, List<LiveArea> children) {
  if (category is AppLiveCategory) {
    return AppLiveCategory(id: category.id, name: category.name, children: children) as T;
  }
  return LiveCategory(id: category.id, name: category.name, children: children) as T;
}

/// A directory category that owns a mutable copy of its areas.
///
/// UI pagination mutates the child list, so the adapter's own catalogue must
/// never be aliased: a shared, fixed-size list would throw on the first
/// write.
class AppLiveCategory extends LiveCategory {
  AppLiveCategory({required super.id, required super.name, required List<LiveArea> children})
    : super(children: List<LiveArea>.of(children));

  factory AppLiveCategory.fromLiveCategory(LiveCategory item) {
    return AppLiveCategory(children: item.children, id: item.id, name: item.name);
  }

  Map<String, dynamic> toJson() {
    Map<String, dynamic> json = {};
    json['id'] = id;
    json['name'] = name;
    json['children'] = children.map((LiveArea e) => jsonEncode(e.toJson())).toList();
    return json;
  }
}

/// Flattens the two-level category directory into one list.
///
/// Every entry keeps the name of its top-level group ([LiveArea.typeName] is
/// filled by the site layer); flattening only expands, it never reorders.
List<LiveArea> flattenCategories(List<LiveCategory> categories) {
  return <LiveArea>[for (final category in categories) ...category.children];
}
