import 'package:livepool/core/index.dart';
import 'package:livepool/features/browser/browser_download_controller.dart';

/// 下载前确认面板：展示文件名和服务端给出的大小。
Future<bool> showBrowserDownloadConfirmSheet(
  BuildContext context, {
  required String fileName,
  required int contentLength,
}) async {
  final size = BrowserDownloadController.formatBytes(contentLength);
  return await showModalBottomSheet<bool>(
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
                        i18n('browser_download_confirm_title'),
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
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(fileName, maxLines: 2, overflow: TextOverflow.ellipsis),
                      if (size.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          i18n('browser_download_size', args: {'size': size}),
                          style: Theme.of(sheetContext).textTheme.bodySmall
                              ?.copyWith(color: Theme.of(sheetContext).colorScheme.onSurfaceVariant),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Text(i18n('browser_download_confirm')),
                    ],
                  ),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(sheetContext, true),
                  child: Text(i18n('browser_downloads')),
                ),
              ],
            ),
          ),
        ),
      ) ??
      false;
}
