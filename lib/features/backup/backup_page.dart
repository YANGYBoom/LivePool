import 'dart:async';
import 'dart:io';

import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/external_url.dart';
import 'package:livepool/core/logging/app_log.dart';
import 'package:livepool/core/platform/file_utils.dart';
import 'package:livepool/features/backup/scan_page.dart';
import 'package:livepool/features/backup/backup_recovery_service.dart';
import 'package:livepool/core/config/log_controller.dart';
import 'package:livepool/features/backup/backup_controller.dart';

class BackupPage extends StatefulWidget {
  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

enum _BackupAction { create, restore, directory }

class _BackupPageState extends State<BackupPage> {
  final LogController logController = LogController.to;
  String get backupDirectory => BackupController.to.backupDirectory.v;

  String get _backupDirectoryLabel {
    final raw = backupDirectory;
    if (raw.startsWith('file://')) {
      try {
        final segments = Uri.parse(raw).pathSegments.where((s) => s.isNotEmpty).toList();
        if (segments.isNotEmpty) return segments.last;
      } catch (_) {}
    }
    return raw;
  }
  _BackupAction? _backupAction;

  Future<void> _runBackupAction(
    _BackupAction action,
    String failureMessageKey,
    Future<void> Function() operation,
  ) async {
    if (_backupAction != null) return;
    setState(() => _backupAction = action);
    try {
      await operation();
    } catch (error, stackTrace) {
      debugPrint('Backup action $action failed: $error\n$stackTrace');
      if (mounted) ToastUtil.show(i18n(failureMessageKey));
    } finally {
      if (mounted) setState(() => _backupAction = null);
    }
  }

  Widget? _backupActionIndicator(_BackupAction action) {
    if (_backupAction != action) return null;
    return SizedBox.square(
      dimension: 20,
      child: CircularProgressIndicator(strokeWidth: 2, semanticsLabel: i18n('refresh_loading')),
    );
  }

  Future<void> _openLogDirectory() async {
    try {
      final logDir = await LogFileWriter.resolveLogDirectory();
      if (!await logDir.exists()) {
        ToastUtil.show(i18n('log_dir_not_exist'));
        return;
      }
      if (!await FileUtils.openFileOrUrl(logDir.path)) {
        ToastUtil.show(i18n('open_log_dir_failed'));
      }
    } catch (_) {
      ToastUtil.show(i18n('open_log_dir_failed'));
    }
  }

  Future<void> _openLogBrowser(Uri uri) async {
    final opened = await ExternalUrl.open(uri.toString());
    if (!opened && mounted) ToastUtil.show(i18n('open_log_browser_failed'));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(i18n("backup_recover"))),
      body: ListView(
        physics: const LivePoolScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          context.buildGroupTitle(i18n("cloud_backup")),
          context.buildModernCard([

              context.buildTile(
                icon: Remix.cloud_line,
                title: i18n("webdav"),
                subtitle: i18n("backup_to_webdav"),
                isLong: true,
                onTap: () => Get.toNamed(RoutePath.kWebDavPage),
              ),
              context.buildTile(
                icon: Remix.qr_scan_2_line,
                title: i18n('remote_sync'),
                subtitle: i18n('remote_sync_subtitle'),
                onTap: () => Get.toNamed(RoutePath.kRemoteSync),
              ),
              if (Platform.isAndroid || Platform.isIOS)
                context.buildTile(
                  icon: Remix.qr_code_line,
                  title: i18n("sync_tv_data"),
                  subtitle: i18n("sync_tv_data_subtitle"),
                  isLong: true,
                  onTap: () => Get.to(() => const ScanCodePage()),
                ),
          ]),
          const SizedBox(height: 20),
          context.buildGroupTitle(i18n("local_backup")),
          context.buildModernCard([
            context.buildTile(
              icon: Remix.file_download_line,
                title: i18n("create_backup"),
                subtitle: i18n("create_backup_subtitle"),
                isLong: true,
                trailing: _backupActionIndicator(_BackupAction.create),
                onTap: _backupAction == null
                    ? () => unawaited(
                        _runBackupAction(_BackupAction.create, 'create_backup_failed', () async {
                          // The export flow chooses a directory and remembers the first
                          // successful choice; no separate first-run settings step.
                          await BackupRecoveryService().createAppSettingsBackup(backupDirectory);
                        }),
                      )
                    : null,
              ),
              context.buildTile(
                icon: Remix.file_upload_line,
                title: i18n("recover_backup"),
                subtitle: i18n("recover_backup_subtitle"),
                isLong: true,
                trailing: _backupActionIndicator(_BackupAction.restore),
                onTap: _backupAction == null
                    ? () => unawaited(
                        _runBackupAction(
                          _BackupAction.restore,
                          'recover_backup_failed',
                          BackupRecoveryService().recoverSettingsFromFile,
                        ),
                      )
                    : null,
              ),
            ]),
            const SizedBox(height: 20),
            context.buildGroupTitle(i18n("backup_settings")),
            context.buildModernCard([
              context.buildTile(
                icon: Remix.folder_open_line,
                title: i18n("backup_directory"),
                subtitle: backupDirectory.isEmpty ? i18n('please_set_backup_directory') : _backupDirectoryLabel,
                isLong: true,
                trailing: _backupActionIndicator(_BackupAction.directory),
                onTap: _backupAction == null
                    ? () => unawaited(
                        _runBackupAction(_BackupAction.directory, 'backup_directory_update_failed', () async {
                          await BackupRecoveryService().updateBackupDirectory();
                        }),
                      )
                    : null,
              ),
            ]),
            const SizedBox(height: 20),
            context.buildGroupTitle(i18n("log_manage")),
            context.buildModernCard([
              Obx(() {
                final applying = logController.isApplyingLogStatus.v;
                final statusKey = logController.logStatusKey.v;
                final subtitleKey = applying
                    ? 'local_log_applying'
                    : statusKey.isNotEmpty
                    ? statusKey
                    : 'enable_local_log_desc';
                return context.buildTile(
                  icon: Remix.file_text_line,
                  title: i18n("enable_local_log"),
                  subtitle: i18n(subtitleKey),
                  subtitleColor: statusKey.isNotEmpty && !applying ? Theme.of(context).colorScheme.error : null,
                  isLong: true,
                  stackTrailingOnNarrow: true,
                  showNavigationChevronWhenStacked: false,
                  trailing: Switch(
                    key: const ValueKey('local-log-switch'),
                    value: logController.storedEnableLog.v,
                    onChanged: applying ? null : (value) => unawaited(logController.setLoggingEnabled(value)),
                  ),
                  onTap: applying
                      ? null
                      : () => unawaited(logController.setLoggingEnabled(!logController.storedEnableLog.v)),
                );
              }),
              Obx(() {
                if (!logController.enableLog ||
                    logController.isApplyingLogStatus.v ||
                    logController.serverPort.value == 0) {
                  return const SizedBox.shrink();
                }
                final uri = Uri(
                  scheme: 'http',
                  host: logController.serverAddress.value,
                  port: logController.serverPort.value,
                );
                return context.buildTile(
                  icon: Remix.global_line,
                  title: i18n("view_logs_in_browser"),
                  subtitle: uri.toString(),
                  isLong: true,
                  trailing: const Icon(Remix.arrow_right_s_line),
                  onTap: () => _openLogBrowser(uri),
                );
              }),

              context.buildTile(
                icon: Remix.folder_open_line,
                title: i18n("open_log_dir"),
                subtitle: i18n("open_log_dir_desc"),
                isLong: true,
                onTap: _openLogDirectory,
              ),
            ]),
            const SizedBox(height: 32),
          ],
        ),
    );
  }
}
