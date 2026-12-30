import 'dart:io';
import 'dart:convert';

import '../../core/platform/file_utils.dart';

import 'package:livepool/core/platform/platform_utils.dart';
import 'package:livepool/core/platform/import_file_picker.dart';

import 'package:livepool/core/index.dart';
import 'package:file_picker/file_picker.dart';
import 'package:date_format/date_format.dart' hide S;
import 'package:livepool/core/network/http_client.dart';
import 'package:livepool/features/backup/backup_controller.dart';
import 'package:livepool/features/backup/backup_section_picker.dart';

class BackupRecoveryService {
  Future<String?> createAppSettingsBackup(String backupDirectory) async {
    final backup = Get.find<BackupController>();
    final sections = await pickBackupSections(
      direction: BackupSectionDirection.export,
      available: BackupController.sectionNames,
    );
    if (sections == null) return null;

    final granted = await FileUtils.requestStoragePermission();
    if (!granted) {
      ToastUtil.show(i18n("grant_storage_permission_first"));
      return null;
    }

    String? selectedDirectory;
    if (PlatformUtils.isOhos) {
      selectedDirectory = backupDirectory.isNotEmpty
          ? backupDirectory
          : await FileUtils.pickDirectoryPath(initialDirectory: backupDirectory.isEmpty ? null : backupDirectory);
    } else {
      selectedDirectory = await FileUtils.pickDirectoryPath(
        initialDirectory: backupDirectory.isEmpty ? null : backupDirectory,
      );
    }
    if (selectedDirectory == null) return null;

    final dateStr = formatDate(DateTime.now(), [yyyy, '-', mm, '-', dd, 'T', HH, '_', nn, '_', ss]);
    final fileName = 'livepool_$dateStr.txt';
    final succeeded = PlatformUtils.isOhos
        ? await backup.backupToDirectory(selectedDirectory, fileName, sections: sections)
        : await backup.backup(File('$selectedDirectory/$fileName'), sections: sections);

    if (succeeded) {
      if (backup.backupDirectory.v.isEmpty) {
        try {
          await backup.setBackupDirectoryDurably(selectedDirectory);
        } catch (_) {
          ToastUtil.show(i18n('backup_directory_update_failed'));
        }
      }
      ToastUtil.show(i18n("create_backup_success"));
      return selectedDirectory;
    } else {
      ToastUtil.show(i18n("create_backup_failed"));
      return null;
    }
  }

  Future<void> recoverSettingsFromFile() async {
    final backup = Get.find<BackupController>();
    String? pickedPath;
    if (PlatformUtils.isOhos) {
      pickedPath = await ImportFilePicker.pickFilePath(extensions: const <String>['txt']);
    } else {
      final result = await FilePicker.pickFile(
        dialogTitle: i18n("select_recover_file"),
        type: FileType.custom,
        allowedExtensions: ['txt'],
      );
      pickedPath = result?.path;
    }

    if (pickedPath == null) return;

    final file = File(pickedPath);
    final available = await BackupController.readBackupSections(file);
    if (available == null) {
      ToastUtil.show(i18n("recover_backup_failed"));
      return;
    }

    List<String>? sections;
    if (available.isNotEmpty) {
      sections = await pickBackupSections(direction: BackupSectionDirection.import, available: available);
      if (sections == null) return;
    }

    if (await backup.recover(file, sections: sections)) {
      ToastUtil.show(
        i18n(backup.lastRestoreResetAttachments.v ? 'backup_restore_attachment_reset' : 'recover_backup_success'),
      );
    } else {
      ToastUtil.show(i18n("recover_backup_failed"));
    }
  }

  Future<String?> updateBackupDirectory() async {
    final backup = Get.find<BackupController>();
    String? selectedDirectory = await FileUtils.pickDirectoryPath();
    if (selectedDirectory == null) return null;

    await backup.setBackupDirectoryDurably(selectedDirectory);
    return selectedDirectory;
  }

  Future<bool> pushSettingsToRemoteServer(String httpAddress, {Iterable<String>? sections}) async {
    final backup = Get.find<BackupController>();
    try {
      final response = await HttpClient.instance.postJson(
        '$httpAddress/api/setSettings',
        queryParameters: {"settings": jsonEncode(backup.exportToTVSettings(sections: sections))},
      );
      return jsonDecode(response)['data'] ?? false;
    } catch (e) {
      return false;
    }
  }
}
