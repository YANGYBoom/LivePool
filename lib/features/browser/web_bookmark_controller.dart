import 'package:livepool/core/index.dart';
import 'package:livepool/features/browser/web_bookmark.dart';
import 'package:livepool/features/browser/web_bookmark_import.dart';

class WebBookmarkController extends GetxController {
  final Rx<List<WebBookmark>> bookmarks = hiveObject(
    'webBookmarks',
    <WebBookmark>[],
    fromJson: (json) => (json['list'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => WebBookmark.fromJson(Map<String, dynamic>.from(item)))
        .where((item) => item.url.isNotEmpty)
        .toList(),
    toJson: (items) => {'list': items.map((item) => item.toJson()).toList()},
  );

  /// 文件夹的显示顺序（用户拖动后保存），以及被置顶的文件夹。
  final Rx<List<String>> folderOrder = hiveObject(
    'webBookmarkFolderOrder',
    <String>[],
    fromJson: (json) => (json['list'] as List? ?? const []).whereType<String>().toList(),
    toJson: (items) => {'list': items},
  );

  final Rx<List<String>> pinnedFolders = hiveObject(
    'webBookmarkPinnedFolders',
    <String>[],
    fromJson: (json) => (json['list'] as List? ?? const []).whereType<String>().toList(),
    toJson: (items) => {'list': items},
  );

  bool isFolderPinned(String path) => pinnedFolders.v.contains(path);

  /// 文件夹置顶 / 取消置顶：置顶时同时排到最前。
  void pinFolder(String path, bool pinned) {
    final paths = List<String>.from(pinnedFolders.v);
    if (pinned) {
      if (!paths.contains(path)) paths.add(path);
      pinnedFolders.v = paths;
      reorderFolders([path, ...folderOrder.v.where((item) => item != path)]);
    } else {
      paths.remove(path);
      pinnedFolders.v = paths;
    }
  }

  void reorderFolders(List<String> order) => folderOrder.v = order;

  /// 书签置顶：移到所属文件夹的第一位，并打上置顶标记。
  void pinBookmark(WebBookmark bookmark, bool pinned) {
    final items = List<WebBookmark>.from(bookmarks.v);
    final index = items.indexWhere((item) => item.id == bookmark.id);
    if (index < 0) return;
    final target = items.removeAt(index).copyWith(pinned: pinned);
    if (!pinned) {
      items.insert(index, target);
      bookmarks.v = items;
      return;
    }
    final firstOfGroup = items.indexWhere((item) => item.group == target.group);
    items.insert(firstOfGroup < 0 ? items.length : firstOfGroup, target);
    bookmarks.v = items;
  }

  /// 拖拽排序后的整份顺序（跨文件夹拖动会同时改分组）。
  void applyOrder(List<WebBookmark> next) => bookmarks.v = next;

  bool isBookmarked(String url) {
    final key = normalizeBookmarkUrl(url);
    return bookmarks.v.any((item) => normalizeBookmarkUrl(item.url) == key);
  }

  void toggle({required String title, required String url, String? favicon}) {
    final key = normalizeBookmarkUrl(url);
    final items = List<WebBookmark>.from(bookmarks.v);
    final index = items.indexWhere((item) => normalizeBookmarkUrl(item.url) == key);
    if (index >= 0) {
      items.removeAt(index);
    } else {
      items.insert(
        0,
        WebBookmark(
          id: key,
          title: title.trim().isEmpty ? url : title.trim(),
          url: key,
          favicon: favicon,
          createdAt: DateTime.now(),
        ),
      );
    }
    bookmarks.v = items;
  }

  void updateBookmark(WebBookmark bookmark) {
    final items = List<WebBookmark>.from(bookmarks.v);
    final index = items.indexWhere((item) => item.id == bookmark.id);
    if (index < 0) return;
    items[index] = bookmark.copyWith(url: normalizeBookmarkUrl(bookmark.url));
    bookmarks.v = items;
  }

  /// 从粘贴的书签内容导入，返回实际新增数量。
  int importText(String raw, {DateTime? now}) {
    final parsed = parseBookmarkImport(raw, now: now);
    if (parsed.entries.isEmpty) return 0;
    final before = bookmarks.v.length;
    bookmarks.v = mergeImportedBookmarks(bookmarks.v, parsed.entries);
    return bookmarks.v.length - before;
  }

  /// 重命名文件夹，同时更新其下所有子文件夹里的收藏。
  void renameGroup(String oldPath, String newPath) {
    final from = _normalizeGroupPath(oldPath);
    final to = _normalizeGroupPath(newPath);
    if (from.isEmpty || from == to) return;
    bookmarks.v = bookmarks.v.map((item) {
      if (item.group == from) return item.copyWith(group: to);
      if (item.group.startsWith('$from/')) {
        return item.copyWith(group: '$to${item.group.substring(from.length)}');
      }
      return item;
    }).toList();
  }

  /// 删除文件夹及其子文件夹里的所有收藏。
  void removeGroup(String path) {
    final target = _normalizeGroupPath(path);
    if (target.isEmpty) return;
    bookmarks.v = bookmarks.v.where((item) => item.group != target && !item.group.startsWith('$target/')).toList();
  }

  /// 起始页网页标签长按拖动后的新顺序。
  void reorder(List<WebBookmark> next) => bookmarks.v = next;

  void remove(WebBookmark bookmark) {
    bookmarks.v = bookmarks.v.where((item) => item.id != bookmark.id).toList();
  }

  List<WebBookmark> filter({String query = '', String? group}) {
    final term = query.trim().toLowerCase();
    return bookmarks.v.where((item) {
      final matchesGroup = group == null || item.group == group;
      final matchesTerm =
          term.isEmpty || item.title.toLowerCase().contains(term) || item.url.toLowerCase().contains(term);
      return matchesGroup && matchesTerm;
    }).toList();
  }

  List<String> get groups {
    final existing = bookmarks.v.map((item) => item.group).where((group) => group.isNotEmpty).toSet();
    final ordered = <String>[];
    for (final path in folderOrder.v) {
      if (existing.remove(path)) ordered.add(path);
    }
    final rest = existing.toList()..sort();
    return [...ordered, ...rest];
  }

  static String _normalizeGroupPath(String path) =>
      path.split('/').map((part) => part.trim()).where((part) => part.isNotEmpty).join('/');

  /// 备份用：导出的字段名。
  static Map<String, dynamic> extractConfig(Map<String, dynamic>? data) => const {'list': <dynamic>[]};

  Map<String, dynamic> toJson() => {
    'list': bookmarks.v.map((item) => item.toJson()).toList(),
    'folderOrder': folderOrder.v,
    'pinnedFolders': pinnedFolders.v,
  };

  void fromJson(Map<String, dynamic> json) {
    bookmarks.v = (json['list'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => WebBookmark.fromJson(Map<String, dynamic>.from(item)))
        .where((item) => item.url.isNotEmpty)
        .toList();
    folderOrder.v = (json['folderOrder'] as List? ?? const []).whereType<String>().toList();
    pinnedFolders.v = (json['pinnedFolders'] as List? ?? const []).whereType<String>().toList();
  }
}
