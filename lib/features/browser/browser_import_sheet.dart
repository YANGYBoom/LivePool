import 'package:flutter/services.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/import_file_picker.dart';

/// 通用导入面板：把从其他浏览器导出的内容粘贴进来，交给 [onImport] 解析。
/// 返回实际导入条数；取消或没有解析到内容时返回 null。
Future<int?> showBrowserImportSheet({
  required BuildContext context,
  required String title,
  required String hint,
  required String confirmLabel,
  required String emptyMessage,
  required List<String> extensions,
  String? warning,
  required int Function(String text) onImport,
}) {
  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
    builder: (_) => _BrowserImportSheet(
      title: title,
      hint: hint,
      confirmLabel: confirmLabel,
      emptyMessage: emptyMessage,
      extensions: extensions,
      warning: warning,
      onImport: onImport,
    ),
  );
}

class _BrowserImportSheet extends StatefulWidget {
  const _BrowserImportSheet({
    required this.title,
    required this.hint,
    required this.confirmLabel,
    required this.emptyMessage,
    required this.extensions,
    required this.onImport,
    this.warning,
  });

  final String title;
  final String hint;
  final String confirmLabel;
  final String emptyMessage;
  final List<String> extensions;
  final String? warning;
  final int Function(String text) onImport;

  @override
  State<_BrowserImportSheet> createState() => _BrowserImportSheetState();
}

class _BrowserImportSheetState extends State<_BrowserImportSheet> {
  final TextEditingController _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    final content = await ImportFilePicker.pickText(extensions: widget.extensions);
    if (content == null || !mounted) return;
    setState(() {
      _text.text = content;
    });
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final content = data?.text;
    if (content == null || content.isEmpty) {
      if (mounted) ToastUtil.show(i18n('clipboard_empty'));
      return;
    }
    setState(() {
      _text.text = content;
    });
  }

  void _submit() {
    final count = widget.onImport(_text.text);
    if (count <= 0) {
      ToastUtil.show(widget.emptyMessage);
      return;
    }
    Navigator.pop(context, count);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
                      widget.title,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  IconButton.filledTonal(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _text,
                minLines: 6,
                maxLines: 10,
                autocorrect: false,
                enableSuggestions: false,
                style: theme.textTheme.bodySmall,
                decoration: InputDecoration(
                  hintText: widget.hint,
                  filled: true,
                  fillColor: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                ),
              ),
              Row(
                children: [
                  TextButton.icon(
                    onPressed: _pickFile,
                    icon: const Icon(Icons.folder_open_outlined, size: 18),
                    label: Text(i18n('browser_import_pick_file')),
                  ),
                  const SizedBox(width: 8),
                  TextButton.icon(
                    onPressed: _pasteFromClipboard,
                    icon: const Icon(Icons.content_paste_rounded, size: 18),
                    label: Text(i18n('paste')),
                  ),
                ],
              ),
              if (widget.warning != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    widget.warning!,
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
                  ),
                ),
              FilledButton(
                onPressed: _submit,
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                child: Text(widget.confirmLabel),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
