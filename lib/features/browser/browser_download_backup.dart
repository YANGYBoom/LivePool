import 'dart:async';
import 'dart:convert';

import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/features/browser/browser_download_controller.dart';
import 'package:livepool/get/get.dart';

/// 浏览器下载任务列表的备份。下载文件本体不随备份走，恢复后未完成任务会停在
/// 暂停态，需要目标设备上存在对应文件才能续传。
abstract final class BrowserDownloadBackup {
  static const String storageKey = 'browserDownloadsV1';
  static const Set<String> sectionKeys = <String>{'list'};

  static Map<String, dynamic> exportState() {
    final String? raw = HivePrefUtil.getString(storageKey);
    if (raw == null || raw.isEmpty) return <String, dynamic>{'list': <dynamic>[]};
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is Map && decoded['list'] is List) {
        final List<dynamic> list = (decoded['list'] as List)
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList();
        return <String, dynamic>{'list': list};
      }
    } catch (_) {}
    return <String, dynamic>{'list': <dynamic>[]};
  }

  static Map<String, dynamic> parseConfig(Map<String, dynamic> json) {
    final Object? raw = json['list'];
    if (raw == null) return <String, dynamic>{'list': <dynamic>[]};
    if (raw is! List || raw.any((item) => item is! Map)) {
      throw const FormatException('Invalid backup field: browserDownloads.list');
    }
    final List<Map<String, dynamic>> list = <Map<String, dynamic>>[];
    for (final Object? item in raw) {
      final Map<String, dynamic> map = Map<String, dynamic>.from(item as Map);
      final Object? url = map['url'];
      final Object? filePath = map['filePath'];
      if (url is! String || filePath is! String) {
        throw const FormatException('Invalid backup field: browserDownloads.list');
      }
      list.add(map);
    }
    return <String, dynamic>{'list': list};
  }

  static void importState(Object? raw) {
    if (raw is! Map || raw.keys.any((Object? key) => key is! String)) {
      throw const FormatException('Invalid backup section: browserDownloads');
    }
    final Map<String, dynamic> parsed = parseConfig(Map<String, dynamic>.from(raw));
    final List<Map<String, dynamic>> list = (parsed['list'] as List).cast<Map<String, dynamic>>();
    unawaited(HivePrefUtil.setString(storageKey, jsonEncode(<String, dynamic>{'list': list})));
    if (Get.isRegistered<BrowserDownloadController>()) {
      final BrowserDownloadController controller = Get.find<BrowserDownloadController>();
      controller.tasks.assignAll(
        list
            .map((item) => BrowserDownloadTask.fromJson(item))
            .where((task) => task.url.isNotEmpty && task.filePath.isNotEmpty),
      );
    }
  }
}
