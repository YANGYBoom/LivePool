import 'dart:async';

import 'package:flutter/services.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/features/browser/browser_credential_controller.dart';
import 'package:livepool/features/browser/browser_import_sheet.dart';

/// 已导入的浏览器账密：查看、复制、删除和清空。
class BrowserPasswordPage extends StatefulWidget {
  const BrowserPasswordPage({super.key, required this.controller, this.autoImport = false});

  final BrowserCredentialController controller;
  final bool autoImport;

  @override
  State<BrowserPasswordPage> createState() => _BrowserPasswordPageState();
}

class _BrowserPasswordPageState extends State<BrowserPasswordPage> {
  @override
  void initState() {
    super.initState();
    if (widget.autoImport) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_importPasswords());
      });
    }
  }

  Future<void> _importPasswords() async {
    final count = await showBrowserImportSheet(
      context: context,
      title: i18n('browser_import_passwords'),
      hint: i18n('browser_import_passwords_hint'),
      confirmLabel: i18n('import_action'),
      emptyMessage: i18n('browser_import_passwords_empty'),
      extensions: const ['csv', 'txt'],
      warning: i18n('browser_import_warning_passwords'),
      onImport: widget.controller.importText,
    );
    if (count != null && count > 0 && mounted) {
      ToastUtil.show(i18n('browser_import_passwords_done', args: {'count': '$count'}));
    }
  }

  Future<void> _copy(String text, String toastKey) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) ToastUtil.show(i18n(toastKey));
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
                        child: Text(
                          i18n('browser_passwords_clear'),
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
                    child: Text(i18n('browser_passwords_clear_confirm')),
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
    ToastUtil.show(i18n('browser_passwords_cleared'));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: LivePoolAppBar(
        title: Text(i18n('browser_passwords')),
        actions: [
          IconButton(
            tooltip: i18n('browser_import_passwords'),
            onPressed: () => unawaited(_importPasswords()),
            icon: const Icon(Icons.file_download_outlined),
          ),
          AnimatedBuilder(
            animation: widget.controller.credentials,
            builder: (context, _) => IconButton(
              tooltip: i18n('browser_passwords_clear'),
              onPressed: widget.controller.credentials.v.isEmpty ? null : () => unawaited(_confirmClear()),
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: widget.controller.credentials,
        builder: (context, _) {
          final items = widget.controller.credentials.v;
          if (items.isEmpty) {
            return Center(
              child: Text(
                i18n('browser_passwords_empty'),
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            );
          }
          return Column(
            children: [
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  i18n('browser_import_warning_passwords'),
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onErrorContainer),
                ),
              ),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const Divider(height: 1, indent: 72),
                  itemBuilder: (context, index) {
                    final item = items[index];
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                      leading: CircleAvatar(
                        backgroundColor: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
                        child: Icon(Icons.key_rounded, size: 20, color: theme.colorScheme.primary),
                      ),
                      title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        item.username.isEmpty ? item.host : '${item.username} · ${item.host}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                      trailing: PopupMenuButton<String>(
                        tooltip: i18n('browser_more'),
                        constraints: anchoredMenuConstraints(context),
                        onSelected: (value) {
                          switch (value) {
                            case 'username':
                              unawaited(_copy(item.username, 'browser_password_username_copied'));
                            case 'password':
                              unawaited(_copy(item.password, 'browser_password_password_copied'));
                            case 'delete':
                              widget.controller.remove(item);
                          }
                        },
                        itemBuilder: (context) => [
                          PopupMenuItem(value: 'username', child: Text(i18n('browser_password_copy_username'))),
                          PopupMenuItem(value: 'password', child: Text(i18n('browser_password_copy_password'))),
                          PopupMenuItem(value: 'delete', child: Text(i18n('delete'))),
                        ],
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
}
