import 'dart:async';

import 'package:livepool/core/index.dart';
import 'package:livepool/features/browser/browser_import_sheet.dart';
import 'package:livepool/features/browser/browser_site_controller.dart';
import 'package:livepool/features/browser/web_bookmark.dart';
import 'package:livepool/features/browser/web_bookmark_controller.dart';

class BookmarksPage extends StatefulWidget {
  const BookmarksPage({super.key, required this.controller, this.autoImport = false});
  final WebBookmarkController controller;
  final bool autoImport;

  @override
  State<BookmarksPage> createState() => _BookmarksPageState();
}

class _BookmarksPageState extends State<BookmarksPage> {
  final _search = TextEditingController();
  String? _group;

  /// 展开的文件夹路径；默认全部收起，只列文件夹和数量。
  final Set<String> _expandedGroups = {};

  @override
  void initState() {
    super.initState();
    if (widget.autoImport) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_importBookmarks());
      });
    }
  }

  Future<void> _importBookmarks() async {
    final count = await showBrowserImportSheet(
      context: context,
      title: i18n('browser_import_bookmarks'),
      hint: i18n('browser_import_bookmarks_hint'),
      confirmLabel: i18n('import_action'),
      emptyMessage: i18n('browser_import_bookmarks_empty'),
      extensions: const ['html', 'htm', 'json', 'txt'],
      onImport: widget.controller.importText,
    );
    if (count != null && count > 0 && mounted) {
      ToastUtil.show(i18n('browser_import_bookmarks_done', args: {'count': '$count'}));
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: LivePoolAppBar(
      title: Text(i18n('browser_bookmarks')),
      actions: [
        IconButton(
          tooltip: i18n('browser_import_bookmarks'),
          onPressed: () => unawaited(_importBookmarks()),
          icon: const Icon(Icons.file_download_outlined),
        ),
      ],
    ),
    body: AnimatedBuilder(
      // 文件夹顺序与置顶状态也参与布局，三者任一变化都要重绘。
      animation: Listenable.merge([
        widget.controller.bookmarks,
        widget.controller.folderOrder,
        widget.controller.pinnedFolders,
      ]),
      builder: (context, _) {
        final groups = widget.controller.groups;
        // 文件夹被重命名或删除后，当前筛选自动回到「全部」。
        final activeGroup = _group != null && groups.contains(_group) ? _group : null;
        final searching = _search.text.trim().isNotEmpty;
        final items = widget.controller.filter(query: _search.text, group: activeGroup);
        final grouped = activeGroup == null && !searching;
        final rows = _buildRows(items, grouped: grouped);
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: TextField(
                controller: _search,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: i18n('search'),
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            if (groups.isNotEmpty)
              SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: ChoiceChip(
                        label: Text(i18n('all')),
                        selected: activeGroup == null,
                        onSelected: (_) => setState(() => _group = null),
                      ),
                    ),
                    for (final group in groups)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: ChoiceChip(
                          label: Text(group, maxLines: 1, overflow: TextOverflow.ellipsis),
                          selected: activeGroup == group,
                          onSelected: (_) => setState(() => _group = group),
                        ),
                      ),
                  ],
                ),
              ),
            Expanded(
              child: rows.isEmpty
                  ? Center(
                      child: Text(
                        i18n('browser_bookmarks_empty'),
                        style: Theme.of(context).textTheme.bodyMedium
                            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
                    )
                  : grouped
                  ? ReorderableListView.builder(
                      // 内容不足一屏时也保持回弹反馈，避免出现无边界下拉的手感。
                      physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                      padding: const EdgeInsets.only(bottom: 24),
                      // 拖动把手由行内提供：文件夹用显式把手，书签长按整行拖动。
                      buildDefaultDragHandles: false,
                      itemCount: rows.length,
                      onReorderItem: (oldIndex, newIndex) => _reorder(rows, oldIndex, newIndex),
                      itemBuilder: (context, index) {
                        final row = rows[index];
                        return switch (row) {
                          _FolderRow folder => _folderHeader(context, folder, index),
                          _BookmarkRow bookmark => ReorderableDelayedDragStartListener(
                            key: ValueKey('bookmark-drag-${bookmark.item.id}-${bookmark.item.group}'),
                            index: index,
                            child: _bookmarkTile(context, bookmark.item, grouped: grouped),
                          ),
                        };
                      },
                    )
                  : ListView.builder(
                      // 内容不足一屏时也保持回弹反馈，避免出现无边界下拉的手感。
                      physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                      padding: const EdgeInsets.only(bottom: 24),
                      itemCount: rows.length,
                      itemBuilder: (context, index) {
                        final row = rows[index];
                        return switch (row) {
                          _FolderRow folder => _folderHeader(context, folder, index),
                          _BookmarkRow bookmark => _bookmarkTile(context, bookmark.item, grouped: grouped),
                        };
                      },
                    ),
            ),
          ],
        );
      },
    ),
  );

  List<_Row> _buildRows(List<WebBookmark> items, {required bool grouped}) {
    if (!grouped) return items.map(_BookmarkRow.new).toList();
    final buckets = <String, List<WebBookmark>>{};
    for (final item in items) {
      buckets.putIfAbsent(item.group, () => []).add(item);
    }
    // 文件夹顺序跟随用户拖动/置顶后的顺序，「未分组」始终排最后。
    final paths = [
      ...widget.controller.groups.where(buckets.containsKey),
      if (buckets.containsKey('')) '',
    ];
    return [
      for (final path in paths) ...[
        _FolderRow(path: path, count: buckets[path]!.length),
        if (_expandedGroups.contains(path))
          for (final item in buckets[path]!) _BookmarkRow(item),
      ],
    ];
  }

  /// 拖拽排序：文件夹只调整顺序；书签可跨文件夹拖动，顺带改分组。
  /// [newIndex] 已由 onReorderItem 按移除后的位置修正。
  void _reorder(List<_Row> rows, int oldIndex, int newIndex) {
    final list = List<_Row>.from(rows);
    final moved = list.removeAt(oldIndex);
    final target = newIndex;
    list.insert(target, moved);

    if (moved is _FolderRow) {
      final paths = <String>[];
      for (final row in list) {
        if (row is _FolderRow && !paths.contains(row.path)) paths.add(row.path);
      }
      widget.controller.reorderFolders(paths.where((path) => path.isNotEmpty).toList());
      return;
    }

    // 书签：向上找最近的文件夹标题，决定落在哪个分组。
    var group = (moved as _BookmarkRow).item.group;
    for (var i = target; i >= 0; i--) {
      final row = list[i];
      if (row is _FolderRow) {
        group = row.path;
        break;
      }
    }
    final buckets = <String, List<WebBookmark>>{};
    final visible = <String>{};
    for (final row in list) {
      if (row is! _BookmarkRow) continue;
      visible.add(row.item.id);
      final isMoved = identical(row, moved);
      final path = isMoved ? group : row.item.group;
      final item = isMoved && group != row.item.group ? row.item.copyWith(group: group) : row.item;
      buckets.putIfAbsent(path, () => []).add(item);
    }
    final paths = <String>[];
    for (final row in list) {
      if (row is _FolderRow && !paths.contains(row.path)) paths.add(row.path);
    }
    widget.controller.applyOrder([
      for (final path in paths) ...?buckets.remove(path),
      for (final rest in buckets.values) ...rest,
      // 收起文件夹里的书签不参与本次排序，原样保留在末尾（显示仍会归到各自文件夹）。
      ...widget.controller.bookmarks.v.where((item) => !visible.contains(item.id)),
    ]);
  }

  Widget _folderHeader(BuildContext context, _FolderRow row, int index) {
    final theme = Theme.of(context);
    final expanded = _expandedGroups.contains(row.path);
    final pinned = widget.controller.isFolderPinned(row.path);
    // 不用 InkWell：展开收起时不要留下按压高亮/水波纹背景。
    return GestureDetector(
      key: ValueKey('folder-${row.path}'),
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() {
        if (expanded) {
          _expandedGroups.remove(row.path);
        } else {
          _expandedGroups.add(row.path);
        }
      }),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        child: Row(
          children: [
            // 长按删除只作用在名称区域：右侧把手与菜单不吞掉长按拖动。
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onLongPress: row.path.isEmpty ? null : () => unawaited(_deleteFolder(row.path)),
                child: Row(
                  children: [
                    Icon(
                      expanded ? Icons.folder_open_rounded : Icons.folder_outlined,
                      size: 18,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        row.path.isEmpty ? i18n('browser_bookmarks_ungrouped') : row.path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (pinned) ...[
              Icon(Icons.push_pin_rounded, size: 14, color: theme.colorScheme.primary),
              const SizedBox(width: 4),
            ],
            Text('${row.count}', style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(width: 4),
            Icon(
              expanded ? Icons.keyboard_arrow_down_rounded : Icons.keyboard_arrow_right_rounded,
              size: 20,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            if (row.path.isEmpty)
              const SizedBox(width: 12)
            else ...[
              PopupMenuButton<String>(
                tooltip: i18n('browser_more'),
                icon: const Icon(Icons.more_vert_rounded, size: 20),
                constraints: anchoredMenuConstraints(context),
                onSelected: (value) {
                  if (value == 'rename') unawaited(_renameFolder(row.path));
                  if (value == 'pin') widget.controller.pinFolder(row.path, !pinned);
                  if (value == 'delete') unawaited(_deleteFolder(row.path));
                },
                itemBuilder: (context) => [
                  PopupMenuItem(value: 'rename', child: Text(i18n('browser_bookmark_folder_rename'))),
                  PopupMenuItem(
                    value: 'pin',
                    child: Text(pinned ? i18n('browser_unpin') : i18n('browser_pin_to_top')),
                  ),
                  PopupMenuItem(value: 'delete', child: Text(i18n('browser_bookmark_folder_delete'))),
                ],
              ),
              ReorderableDragStartListener(
                index: index,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Icon(Icons.drag_handle_rounded, size: 20, color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _bookmarkTile(BuildContext context, WebBookmark item, {required bool grouped}) {
    final theme = Theme.of(context);
    return Dismissible(
      key: ValueKey('bookmark-${item.id}-${item.group}'),
      direction: DismissDirection.endToStart,
      background: Container(
        color: theme.colorScheme.error,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        child: Icon(Icons.delete_outline, color: theme.colorScheme.onError),
      ),
      onDismissed: (_) => widget.controller.remove(item),
      child: ListTile(
        leading: Icon(Icons.language_rounded, color: theme.colorScheme.onSurfaceVariant),
        title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          grouped || item.group.isEmpty ? item.url : '${item.group} · ${item.url}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        onTap: () => Navigator.pop(context, item.url),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: item.pinned ? i18n('browser_unpin') : i18n('browser_pin_to_top'),
              visualDensity: VisualDensity.compact,
              onPressed: () => widget.controller.pinBookmark(item, !item.pinned),
              icon: Icon(
                item.pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                size: 20,
                color: item.pinned ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant,
              ),
            ),
            IconButton(
              icon: const Icon(Icons.edit_outlined),
              tooltip: i18n('edit'),
              onPressed: () => unawaited(_editBookmark(item)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editBookmark(WebBookmark item) async {
    final updated = await showModalBottomSheet<WebBookmark>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
      builder: (_) => _BookmarkEditDialog(bookmark: item),
    );
    if (updated != null) widget.controller.updateBookmark(updated);
  }

  Future<void> _renameFolder(String path) async {
    final next = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
      builder: (_) => _FolderRenameDialog(initial: path),
    );
    if (next == null) return;
    final normalized = _normalizeGroupPath(next);
    if (normalized.isEmpty || normalized == path) return;
    widget.controller.renameGroup(path, normalized);
  }

  Future<void> _deleteFolder(String path) async {
    final confirmed =
        await showModalBottomSheet<bool>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          backgroundColor: Theme.of(context).colorScheme.surface,
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
          builder: (sheetContext) => SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          i18n('browser_bookmark_folder_delete'),
                          style: Theme.of(sheetContext).textTheme.titleMedium,
                        ),
                      ),
                      IconButton.filledTonal(
                        onPressed: () => Navigator.pop(sheetContext, false),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(i18n('browser_bookmark_folder_delete_confirm')),
                  ),
                  FilledButton(onPressed: () => Navigator.pop(sheetContext, true), child: Text(i18n('confirm'))),
                ],
              ),
            ),
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return;
    widget.controller.removeGroup(path);
    ToastUtil.show(i18n('browser_bookmark_folder_deleted'));
  }

  String _normalizeGroupPath(String path) =>
      path.split('/').map((part) => part.trim()).where((part) => part.isNotEmpty).join('/');
}

sealed class _Row {
  const _Row();
}

class _FolderRow extends _Row {
  const _FolderRow({required this.path, required this.count});
  final String path;
  final int count;
}

class _BookmarkRow extends _Row {
  const _BookmarkRow(this.item);
  final WebBookmark item;
}

/// 编辑网页收藏：区分网页（名称、网址、所属文件夹）与文件夹（重命名/删除）。
class _BookmarkEditDialog extends StatefulWidget {
  const _BookmarkEditDialog({required this.bookmark});

  final WebBookmark bookmark;

  @override
  State<_BookmarkEditDialog> createState() => _BookmarkEditDialogState();
}

class _BookmarkEditDialogState extends State<_BookmarkEditDialog> {
  late final TextEditingController _title = TextEditingController(text: widget.bookmark.title);
  late final TextEditingController _url = TextEditingController(text: widget.bookmark.url);
  late final TextEditingController _group = TextEditingController(text: widget.bookmark.group);

  bool get _valid => _title.text.trim().isNotEmpty && BrowserControllerAddress.parse(_url.text) != null;

  @override
  void dispose() {
    _title.dispose();
    _url.dispose();
    _group.dispose();
    super.dispose();
  }

  void _submit() {
    final url = BrowserControllerAddress.parse(_url.text);
    if (url == null || _title.text.trim().isEmpty) return;
    final group = _group.text.split('/').map((part) => part.trim()).where((part) => part.isNotEmpty).join('/');
    Navigator.pop(context, widget.bookmark.copyWith(title: _title.text.trim(), url: url, group: group));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final border = OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none);
    InputDecoration decoration(String label, {String? hint}) => InputDecoration(
      labelText: label,
      hintText: hint,
      filled: true,
      fillColor: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(borderSide: BorderSide(color: theme.colorScheme.primary, width: 1.4)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      isDense: true,
    );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      i18n('browser_bookmark_edit'),
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  IconButton.filledTonal(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _title,
                autocorrect: false,
                enableSuggestions: false,
                decoration: decoration(i18n('browser_bookmark_name')),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _url,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.url,
                decoration: decoration(i18n('browser_url_label'), hint: 'https://'),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _group,
                autocorrect: false,
                enableSuggestions: false,
                decoration: decoration(i18n('browser_bookmark_folder'), hint: i18n('browser_bookmark_folder_hint')),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _valid ? _submit : null,
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                child: Text(i18n('save')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 文件夹重命名弹窗。
class _FolderRenameDialog extends StatefulWidget {
  const _FolderRenameDialog({required this.initial});

  final String initial;

  @override
  State<_FolderRenameDialog> createState() => _FolderRenameDialogState();
}

class _FolderRenameDialogState extends State<_FolderRenameDialog> {
  late final TextEditingController _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(i18n('browser_bookmark_folder_rename'), style: Theme.of(context).textTheme.titleMedium),
                ),
                IconButton.filledTonal(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
              ],
            ),
            TextField(
              controller: _text,
              decoration: InputDecoration(hintText: i18n('browser_bookmark_folder_rename_hint')),
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: () => Navigator.pop(context, _text.text.trim()), child: Text(i18n('save'))),
          ],
        ),
      ),
    ),
  );
}
