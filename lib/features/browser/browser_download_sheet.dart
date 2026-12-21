import 'package:livepool/core/index.dart';
import 'package:livepool/features/browser/browser_download_controller.dart';
import 'package:share_plus/share_plus.dart';

/// 下载任务面板：查看进度、取消、重试、分享或删除文件。
Future<void> showBrowserDownloadSheet(BuildContext context, BrowserDownloadController controller) {
  final theme = Theme.of(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: theme.colorScheme.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
    builder: (sheetContext) => SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.72),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      i18n('browser_downloads'),
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  IconButton.filledTonal(
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Flexible(
                child: Obx(() {
                  final items = List<BrowserDownloadTask>.of(controller.tasks);
                  if (items.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 40),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.download_done_rounded, size: 40, color: theme.colorScheme.onSurfaceVariant),
                          const SizedBox(height: 12),
                          Text(
                            i18n('browser_download_empty'),
                            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    );
                  }
                  return ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 8),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) => _DownloadTile(controller: controller, task: items[index]),
                  );
                }),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _DownloadTile extends StatelessWidget {
  const _DownloadTile({required this.controller, required this.task});

  final BrowserDownloadController controller;
  final BrowserDownloadTask task;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(_statusIcon, size: 20, color: _statusColor(theme)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  task.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              ..._buildActions(context),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _statusText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          if (task.isRunning || task.isPaused) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(value: task.progress, minHeight: 3, borderRadius: BorderRadius.circular(2)),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildActions(BuildContext context) {
    final actions = <Widget>[];
    if (task.isRunning) {
      actions.add(
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: i18n('browser_download_pause'),
          onPressed: () => controller.pause(task),
          icon: const Icon(Icons.pause_circle_outline_rounded, size: 20),
        ),
      );
    } else if (task.isPaused) {
      actions.add(
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: i18n('browser_download_resume'),
          onPressed: () => controller.resume(task),
          icon: const Icon(Icons.play_circle_outline_rounded, size: 20),
        ),
      );
    } else if (task.status == BrowserDownloadStatus.failed || task.status == BrowserDownloadStatus.canceled) {
      actions.add(
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: i18n('browser_download_retry'),
          onPressed: () => controller.retry(task),
          icon: const Icon(Icons.refresh_rounded, size: 20),
        ),
      );
    } else if (task.canOpenFile) {
      actions.add(
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: i18n('browser_download_share'),
          onPressed: () => _share(context),
          icon: const Icon(Icons.ios_share_rounded, size: 20),
        ),
      );
    }
    if (!task.isRunning) {
      actions.add(
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: i18n('browser_download_delete'),
          onPressed: () => _delete(context),
          icon: const Icon(Icons.delete_outline_rounded, size: 20),
        ),
      );
    }
    return actions;
  }

  Future<void> _share(BuildContext context) async {
    try {
      await SharePlus.instance.share(ShareParams(files: [XFile(task.filePath)], text: task.fileName));
    } catch (_) {
      ToastUtil.show(i18n('browser_download_share_failed'));
    }
  }

  Future<void> _delete(BuildContext context) async {
    await controller.deleteTask(task);
    ToastUtil.show(i18n('browser_download_deleted'));
  }

  IconData get _statusIcon => switch (task.status) {
    BrowserDownloadStatus.running => Icons.downloading_rounded,
    BrowserDownloadStatus.paused => Icons.pause_circle_outline_rounded,
    BrowserDownloadStatus.completed => Icons.check_circle_outline_rounded,
    BrowserDownloadStatus.failed => Icons.error_outline_rounded,
    BrowserDownloadStatus.canceled => Icons.cancel_outlined,
  };

  Color _statusColor(ThemeData theme) => switch (task.status) {
    BrowserDownloadStatus.running => theme.colorScheme.primary,
    BrowserDownloadStatus.paused => theme.colorScheme.onSurfaceVariant,
    BrowserDownloadStatus.completed => theme.colorScheme.primary,
    BrowserDownloadStatus.failed => theme.colorScheme.error,
    BrowserDownloadStatus.canceled => theme.colorScheme.onSurfaceVariant,
  };

  String get _statusText {
    final received = BrowserDownloadController.formatBytes(task.received);
    switch (task.status) {
      case BrowserDownloadStatus.running:
        final total = BrowserDownloadController.formatBytes(task.total);
        return total.isEmpty ? received : '$received / $total';
      case BrowserDownloadStatus.paused:
        return received.isEmpty
            ? i18n('browser_download_paused')
            : '${i18n('browser_download_paused')} · $received';
      case BrowserDownloadStatus.completed:
        return received;
      case BrowserDownloadStatus.failed:
        return task.error?.isNotEmpty == true ? task.error! : i18n('browser_download_failed');
      case BrowserDownloadStatus.canceled:
        return i18n('browser_download_canceled');
    }
  }
}
