import 'dart:async';

import 'package:livepool/core/index.dart';
import 'package:livepool/features/browser/icon_library_controller.dart';

/// 图标库：浏览、搜索并管理可选的站点图标。
///
/// [selecting] 为 true 时作为图标选择器打开，点选图标后把地址回传给站点编辑弹窗。
class IconLibraryPage extends StatefulWidget {
  const IconLibraryPage({super.key, this.selecting = false});

  final bool selecting;

  @override
  State<IconLibraryPage> createState() => _IconLibraryPageState();
}

class _IconLibraryPageState extends State<IconLibraryPage> {
  late final IconLibraryController _controller;
  final TextEditingController _search = TextEditingController();
  String? _selected;

  @override
  void initState() {
    super.initState();
    _controller = Get.isRegistered<IconLibraryController>()
        ? Get.find<IconLibraryController>()
        : Get.put(IconLibraryController());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: LivePoolAppBar(
        title: Text(i18n(widget.selecting ? 'browser_select_icon' : 'browser_icon_library')),
        actions: [
          IconButton(
            key: const ValueKey('icon-library-add'),
            tooltip: i18n('browser_add_icon_library'),
            onPressed: () => unawaited(_showLibrarySheet()),
            icon: const Icon(Icons.add_rounded),
          ),
          IconButton(
            key: const ValueKey('icon-library-manage'),
            tooltip: i18n('browser_manage_icon_libraries'),
            onPressed: _showManageSheet,
            icon: const Icon(Icons.dashboard_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 0), child: _buildSearchField(theme)),
            const SizedBox(height: 12),
            _buildCategoryChips(theme),
            const SizedBox(height: 8),
            Expanded(child: _buildContent(theme)),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchField(ThemeData theme) {
    final filled = _search.text.isNotEmpty;
    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        children: [
          const SizedBox(width: 14),
          Icon(Icons.search_rounded, size: 20, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _search,
              maxLines: 1,
              style: theme.textTheme.bodyMedium,
              decoration: InputDecoration(
                hintText: i18n('browser_icon_library_search'),
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          if (filled)
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: i18n('cancel'),
              onPressed: () {
                _search.clear();
                setState(() {});
              },
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }

  Widget _buildCategoryChips(ThemeData theme) {
    return Obx(() {
      final libraries = _controller.libraries.v;
      if (libraries.isEmpty) return const SizedBox(height: 40);
      final selected = _selected;
      return SizedBox(
        height: 40,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          children: [
            _chip(theme, i18n('browser_all_icons'), selected == null, () => setState(() => _selected = null)),
            for (final library in libraries) ...[
              const SizedBox(width: 8),
              _chip(
                theme,
                library.name.isEmpty ? library.url : library.name,
                selected == library.url,
                () => setState(() => _selected = library.url),
              ),
            ],
          ],
        ),
      );
    });
  }

  Widget _chip(ThemeData theme, String label, bool selected, VoidCallback onTap) {
    return ChoiceChip(
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      selected: selected,
      showCheckmark: false,
      labelStyle: theme.textTheme.labelLarge?.copyWith(
        color: selected ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant,
      ),
      backgroundColor: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
      selectedColor: theme.colorScheme.primary.withValues(alpha: 0.12),
      side: BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      onSelected: (_) => onTap(),
    );
  }

  Widget _buildContent(ThemeData theme) {
    return Obx(() {
      final libraries = _controller.libraries.v;
      if (libraries.isEmpty) return _buildEmptyState(theme);

      final selected = _selected == null ? null : libraries.where((library) => library.url == _selected).firstOrNull;
      if (selected != null && selected.loading && selected.icons.isEmpty) {
        return const Center(child: CircularProgressIndicator());
      }
      if (selected != null && selected.error.isNotEmpty && selected.icons.isEmpty) {
        return _buildErrorState(theme, selected);
      }

      final query = _search.text.trim().toLowerCase();
      final icons = <IconLibraryIcon>[
        for (final library in selected == null ? libraries : [selected])
          for (final icon in library.icons)
            if (query.isEmpty || icon.name.toLowerCase().contains(query)) icon,
      ];

      if (icons.isEmpty) {
        final loading = (selected == null ? libraries : [selected]).any((library) => library.loading);
        if (loading) return const Center(child: CircularProgressIndicator());
        return Center(
          child: Text(
            i18n('browser_icon_library_no_icons'),
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        );
      }

      return GridView.builder(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 5,
          mainAxisExtent: 88,
          crossAxisSpacing: 6,
          mainAxisSpacing: 8,
        ),
        itemCount: icons.length,
        itemBuilder: (context, index) => _buildIconCell(theme, icons[index]),
      );
    });
  }

  Widget _buildIconCell(ThemeData theme, IconLibraryIcon icon) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: widget.selecting ? () => Navigator.pop(context, icon.url) : null,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 54,
            height: 54,
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Image.network(
              icon.url,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) =>
                  Icon(Icons.broken_image_outlined, size: 20, color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            icon.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: theme.textTheme.labelSmall,
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(ThemeData theme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.grid_view_rounded, size: 44, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(i18n('browser_icon_library_empty'), style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            Text(
              i18n('browser_icon_library_empty_hint'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => unawaited(_showLibrarySheet()),
              icon: const Icon(Icons.add_rounded),
              label: Text(i18n('browser_add_icon_library')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorState(ThemeData theme, IconLibrary library) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_rounded, size: 40, color: theme.colorScheme.error),
            const SizedBox(height: 12),
            Text(i18n(library.error), textAlign: TextAlign.center),
            if (library.detail.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                library.detail,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => unawaited(_controller.refreshLibrary(library)),
              icon: const Icon(Icons.refresh_rounded),
              label: Text(i18n('refresh')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showManageSheet() async {
    final theme = Theme.of(context);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
      clipBehavior: Clip.antiAlias,
      builder: (context) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.78),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      i18n('browser_manage_icon_libraries'),
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  IconButton.filledTonal(
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
            ),
            Flexible(
              child: Obx(() {
                final libraries = _controller.libraries.v;
                if (libraries.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                    child: Text(
                      i18n('browser_icon_library_empty'),
                      style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.only(top: 4, bottom: 16),
                  shrinkWrap: true,
                  itemCount: libraries.length,
                  itemBuilder: (context, index) => _buildLibraryCard(theme, libraries[index]),
                );
              }),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLibraryCard(ThemeData theme, IconLibrary library) {
    final subtitle = library.error.isNotEmpty
        ? [i18n(library.error), if (library.detail.isNotEmpty) library.detail].join(' · ')
        : '${i18n('browser_icon_library_count', args: {'count': '${library.icons.length}'})} · ${library.url}';
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      padding: const EdgeInsets.fromLTRB(16, 12, 6, 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  library.name.isEmpty ? library.url : library.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (library.loading)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: i18n('refresh'),
              onPressed: () => unawaited(_controller.refreshLibrary(library)),
              icon: const Icon(Icons.refresh_rounded),
            ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: i18n('edit'),
            onPressed: () => unawaited(_showLibrarySheet(existing: library)),
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: i18n('delete'),
            color: theme.colorScheme.error,
            onPressed: () {
              _controller.remove(library);
              if (_selected == library.url) setState(() => _selected = null);
            },
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
    );
  }

  Future<void> _showLibrarySheet({IconLibrary? existing}) async {
    final draft = await showModalBottomSheet<_LibraryDraft>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
      clipBehavior: Clip.antiAlias,
      builder: (_) => _IconLibrarySheet(existing: existing),
    );
    if (draft == null) return;
    final error = existing == null
        ? await _controller.addLibrary(name: draft.name, url: draft.url)
        : await _controller.updateLibrary(oldUrl: existing.url, name: draft.name, url: draft.url);
    if (error != null && mounted) _toast(error);
  }

  void _toast(String key) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(i18n(key))));
  }
}

class _LibraryDraft {
  const _LibraryDraft({required this.name, required this.url});

  final String name;
  final String url;
}

class _IconLibrarySheet extends StatefulWidget {
  const _IconLibrarySheet({this.existing});

  final IconLibrary? existing;

  @override
  State<_IconLibrarySheet> createState() => _IconLibrarySheetState();
}

class _IconLibrarySheetState extends State<_IconLibrarySheet> {
  late final TextEditingController _name = TextEditingController(text: widget.existing?.name ?? '');
  late final TextEditingController _url = TextEditingController(text: widget.existing?.url ?? '');
  String _error = '';

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    super.dispose();
  }

  void _submit() {
    final url = IconLibraryController.normalizeUrl(_url.text);
    if (url == null) {
      setState(() => _error = 'browser_icon_library_invalid_url');
      return;
    }
    Navigator.pop(context, _LibraryDraft(name: _name.text.trim(), url: url));
  }

  Widget _field(TextEditingController controller, String hint, {TextInputType? keyboardType}) {
    final theme = Theme.of(context);
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      autocorrect: false,
      enableSuggestions: false,
      style: theme.textTheme.bodyMedium,
      decoration: InputDecoration(
        hintText: hint,
        filled: true,
        fillColor: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        isDense: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      i18n(widget.existing == null ? 'browser_add_icon_library' : 'browser_edit_icon_library'),
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  IconButton.filledTonal(
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _field(_name, i18n('browser_icon_library_name_hint')),
              const SizedBox(height: 10),
              _field(_url, i18n('browser_icon_library_url_hint'), keyboardType: TextInputType.url),
              if (_error.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8, left: 4),
                  child: Text(i18n(_error), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
                ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _submit,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                ),
                child: Text(i18n('save')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
