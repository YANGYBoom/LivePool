import 'package:livepool/core/index.dart';
import 'package:livepool/features/browser/browser_history.dart';
import 'package:livepool/features/browser/browser_history_controller.dart';

/// 浏览历史页：搜索、单条删除和清空，点击条目回到对应网页。
class BrowserHistoryPage extends StatefulWidget {
  const BrowserHistoryPage({super.key, required this.controller});

  final BrowserHistoryController controller;

  @override
  State<BrowserHistoryPage> createState() => _BrowserHistoryPageState();
}

class _BrowserHistoryPageState extends State<BrowserHistoryPage> {
  final TextEditingController _search = TextEditingController();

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
        title: Text(i18n('browser_history')),
        actions: [
          AnimatedBuilder(
            animation: widget.controller.entries,
            builder: (context, _) => IconButton(
              tooltip: i18n('browser_history_clear'),
              onPressed: widget.controller.entries.v.isEmpty ? null : _confirmClear,
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: widget.controller.entries,
        builder: (context, _) {
          final items = widget.controller.filter(_search.text);
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: TextField(
                  controller: _search,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded),
                    hintText: i18n('search'),
                    filled: true,
                    fillColor: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                    isDense: true,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              Expanded(
                child: items.isEmpty
                    ? Center(
                        child: Text(
                          i18n('browser_history_empty'),
                          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.only(bottom: 24),
                        itemCount: items.length,
                        separatorBuilder: (_, _) => const Divider(height: 1, indent: 72),
                        itemBuilder: (context, index) {
                          final entry = items[index];
                          return Dismissible(
                            key: ValueKey('history-${entry.url}'),
                            direction: DismissDirection.endToStart,
                            background: Container(
                              color: theme.colorScheme.error,
                              alignment: Alignment.centerRight,
                              padding: const EdgeInsets.only(right: 24),
                              child: Icon(Icons.delete_outline, color: theme.colorScheme.onError),
                            ),
                            onDismissed: (_) => widget.controller.remove(entry),
                            child: ListTile(
                              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                              leading: _favicon(entry.url),
                              title: Text(entry.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text(
                                entry.url,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                              ),
                              trailing: Text(
                                formatBrowserHistoryTime(entry.visitedAt),
                                style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                              ),
                              onTap: () => Navigator.pop(context, entry.url),
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _favicon(String url) {
    final theme = Theme.of(context);
    final fallback = Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(Icons.language_rounded, size: 22, color: theme.colorScheme.onSurfaceVariant),
    );
    final host = Uri.tryParse(url)?.host ?? '';
    if (host.isEmpty) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.network(
        'https://$host/favicon.ico',
        width: 40,
        height: 40,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }

  Future<void> _confirmClear() async {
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
                        child: Text(i18n('browser_history_clear'), style: Theme.of(sheetContext).textTheme.titleMedium),
                      ),
                      IconButton.filledTonal(
                        onPressed: () => Navigator.pop(sheetContext, false),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(i18n('browser_history_clear_confirm')),
                  ),
                  FilledButton(onPressed: () => Navigator.pop(sheetContext, true), child: Text(i18n('confirm'))),
                ],
              ),
            ),
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return;
    widget.controller.clear();
    ToastUtil.show(i18n('browser_history_cleared'));
  }
}
