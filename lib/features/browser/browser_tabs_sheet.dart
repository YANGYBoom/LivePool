import 'dart:async';

import 'package:livepool/core/index.dart';
import 'package:livepool/features/browser/browser_tabs_controller.dart';

Future<void> showBrowserTabsSheet(
  BuildContext context, {
  required BrowserTabsController controller,
  required Future<void> Function(BrowserTab tab) onCloseTab,
  required Future<void> Function() onNewTab,
  required Future<void> Function(BrowserTab tab) onActivate,
}) {
  final theme = Theme.of(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: theme.colorScheme.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
    builder: (sheetContext) =>
        BrowserTabsSheet(controller: controller, onCloseTab: onCloseTab, onNewTab: onNewTab, onActivate: onActivate),
  );
}

/// 所有标签页的标签管理面板：切换、关闭、新建。
class BrowserTabsSheet extends StatefulWidget {
  const BrowserTabsSheet({
    super.key,
    required this.controller,
    required this.onCloseTab,
    required this.onNewTab,
    required this.onActivate,
  });

  final BrowserTabsController controller;
  final Future<void> Function(BrowserTab tab) onCloseTab;
  final Future<void> Function() onNewTab;
  final Future<void> Function(BrowserTab tab) onActivate;

  @override
  State<BrowserTabsSheet> createState() => _BrowserTabsSheetState();
}

class _BrowserTabsSheetState extends State<BrowserTabsSheet> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tabs = widget.controller.tabs;
    final active = widget.controller.active;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      i18n('browser_tabs'),
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  Text(
                    '${tabs.length}',
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 8),
                  itemCount: tabs.length + 1,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, index) {
                    if (index == tabs.length) {
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        leading: Icon(Icons.add_rounded, color: theme.colorScheme.primary),
                        title: Text(i18n('browser_new_tab')),
                        onTap: () {
                          Navigator.of(context).pop();
                          unawaited(widget.onNewTab());
                        },
                      );
                    }
                    final tab = tabs[index];
                    final isActive = identical(tab, active);
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      tileColor: isActive
                          ? theme.colorScheme.primary.withValues(alpha: 0.10)
                          : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
                      title: Text(
                        widget.controller.labelOf(tab),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                      subtitle: Text(
                        tab.browser.address.isEmpty ? i18n('browser_start_page') : tab.browser.address,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                      trailing: IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: i18n('browser_close_tab'),
                        onPressed: () {
                          unawaited(widget.onCloseTab(tab));
                          setState(() {});
                        },
                        icon: const Icon(Icons.close_rounded, size: 18),
                      ),
                      onTap: () {
                        Navigator.of(context).pop();
                        unawaited(widget.onActivate(tab));
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
