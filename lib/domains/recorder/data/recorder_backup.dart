import 'dart:async';
import 'dart:convert';

import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/recorder/data/consts/recorder_config.dart';
import 'package:livepool/domains/recorder/data/consts/recorder_keys.dart';
import 'package:livepool/domains/recorder/data/record_settings_controller.dart';
import 'package:livepool/get/get.dart';

/// 录制设置、录制任务列表与录制历史的备份。
///
/// 录制文件本体属于媒体文件，不进入设置备份；这里只保存偏好、任务队列和
/// 历史记录中的元数据。
abstract final class RecorderBackup {
  static const Set<String> sectionKeys = <String>{
    'segmentTime',
    'maxTaskCount',
    'recordSavePath',
    'defaultQuality',
    'maxCacheMB',
    'enableCacheLimit',
    'autoReconnect',
    'maxRetryCount',
    'retryDelay',
    'enablePolling',
    'liveCheckInterval',
    'enableBackoff',
    'maxCheckInterval',
    'autoStartOnBoot',
    'usePinyinForFolder',
    'recordDanmaku',
    'preferBestStream',
    'rwTimeout',
    'threadQueueSize',
    'tasks',
    'recordHistory',
  };

  static Map<String, dynamic> exportState() {
    return <String, dynamic>{
      'segmentTime': RecorderConfig.segmentTime,
      'maxTaskCount': RecorderConfig.maxTaskCount,
      'recordSavePath': RecorderConfig.recordSavePath,
      'defaultQuality': RecorderConfig.defaultQuality,
      'maxCacheMB': RecorderConfig.maxCacheMB,
      'enableCacheLimit': RecorderConfig.enableCacheLimit,
      'autoReconnect': RecorderConfig.autoReconnect,
      'maxRetryCount': RecorderConfig.maxRetryCount,
      'retryDelay': RecorderConfig.retryDelay,
      'enablePolling': RecorderConfig.enablePolling,
      'liveCheckInterval': RecorderConfig.liveCheckInterval,
      'enableBackoff': RecorderConfig.enableBackoff,
      'maxCheckInterval': RecorderConfig.maxCheckInterval,
      'autoStartOnBoot': RecorderConfig.autoStartOnBoot,
      'usePinyinForFolder': RecorderConfig.usePinyinForFolder,
      'recordDanmaku': HivePrefUtil.getBool(RecorderKeys.recordDanmaku) ?? RecorderConfig.defaultRecordDanmaku,
      'preferBestStream': RecorderConfig.preferBestStream,
      'rwTimeout': RecorderConfig.rwTimeout,
      'threadQueueSize': RecorderConfig.threadQueueSize,
      'tasks': _exportTasks(),
      'recordHistory': _exportRecordHistory(),
    };
  }

  static List<dynamic> _exportTasks() {
    final String? raw = HivePrefUtil.getString(RecorderKeys.recorderTasks);
    if (raw == null || raw.trim().isEmpty) return <dynamic>[];
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is List) {
        final Object? cloned = _cloneJson(decoded);
        if (cloned is List) return cloned;
      }
    } catch (_) {}
    return <dynamic>[];
  }

  static List<dynamic> _exportRecordHistory() {
    final dynamic raw = HivePrefUtil.getAnyPref(RecorderKeys.recordHistory);
    if (raw is! List) return <dynamic>[];
    try {
      final Object? cloned = _cloneJson(raw);
      return cloned is List ? cloned : <dynamic>[];
    } catch (_) {
      return <dynamic>[];
    }
  }

  static Object? _cloneJson(Object? value) => jsonDecode(jsonEncode(value));

  /// 校验并规范化录制分区；结构损坏时抛出 [FormatException]。
  static Map<String, dynamic> parseConfig(Map<String, dynamic> json) {
    int readInt(String key, int fallback, int Function(int) normalize) {
      final Object? raw = json[key];
      if (raw == null) return normalize(fallback);
      if (raw is! num) throw FormatException('Invalid backup field: recorder.$key');
      return normalize(raw.round());
    }

    bool readBool(String key, bool fallback) {
      final Object? raw = json[key];
      if (raw == null) return fallback;
      if (raw is! bool) throw FormatException('Invalid backup field: recorder.$key');
      return raw;
    }

    String readString(String key, String fallback) {
      final Object? raw = json[key];
      if (raw == null) return fallback;
      if (raw is! String) throw FormatException('Invalid backup field: recorder.$key');
      return raw;
    }

    final Object? tasksRaw = json['tasks'];
    if (tasksRaw != null && (tasksRaw is! List || tasksRaw.any((item) => item is! Map))) {
      throw const FormatException('Invalid backup field: recorder.tasks');
    }
    final Object? historyRaw = json['recordHistory'];
    if (historyRaw != null && (historyRaw is! List || historyRaw.any((item) => item is! Map))) {
      throw const FormatException('Invalid backup field: recorder.recordHistory');
    }

    final String rawQuality = readString('defaultQuality', RecorderConfig.defaultQuality);

    return <String, dynamic>{
      'segmentTime': readInt('segmentTime', RecorderConfig.defaultSegmentTime, RecorderConfig.normalizeSegmentTime),
      'maxTaskCount': readInt('maxTaskCount', RecorderConfig.defaultMaxTaskCount, RecorderConfig.normalizeMaxTaskCount),
      'recordSavePath': readString('recordSavePath', ''),
      'defaultQuality': RecorderConfig.normalizeDefaultQuality(rawQuality),
      'maxCacheMB': readInt('maxCacheMB', RecorderConfig.defaultMaxCacheMB, RecorderConfig.normalizeMaxCacheMB),
      'enableCacheLimit': readBool('enableCacheLimit', RecorderConfig.defaultEnableCacheLimit),
      'autoReconnect': readBool('autoReconnect', RecorderConfig.defaultAutoReconnect),
      'maxRetryCount': readInt(
        'maxRetryCount',
        RecorderConfig.defaultMaxRetryCount,
        RecorderConfig.normalizeMaxRetryCount,
      ),
      'retryDelay': readInt('retryDelay', RecorderConfig.defaultRetryDelay, RecorderConfig.normalizeRetryDelay),
      'enablePolling': readBool('enablePolling', RecorderConfig.defaultEnablePolling),
      'liveCheckInterval': readInt(
        'liveCheckInterval',
        RecorderConfig.defaultLiveCheckInterval,
        RecorderConfig.normalizeLiveCheckInterval,
      ),
      'enableBackoff': readBool('enableBackoff', RecorderConfig.defaultEnableBackoff),
      'maxCheckInterval': readInt(
        'maxCheckInterval',
        RecorderConfig.defaultMaxCheckInterval,
        RecorderConfig.normalizeMaxCheckInterval,
      ),
      'autoStartOnBoot': readBool('autoStartOnBoot', RecorderConfig.defaultAutoStartOnBoot),
      'usePinyinForFolder': readBool('usePinyinForFolder', RecorderConfig.defaultUsePinyinForFolder),
      'recordDanmaku': readBool('recordDanmaku', RecorderConfig.defaultRecordDanmaku),
      'preferBestStream': readBool('preferBestStream', RecorderConfig.defaultPreferBestStream),
      'rwTimeout': readInt('rwTimeout', RecorderConfig.defaultRwTimeout, RecorderConfig.normalizeRwTimeout),
      'threadQueueSize': readInt(
        'threadQueueSize',
        RecorderConfig.defaultThreadQueueSize,
        RecorderConfig.normalizeThreadQueueSize,
      ),
      'tasks': tasksRaw == null ? <dynamic>[] : _cloneJson(tasksRaw),
      'recordHistory': historyRaw == null ? <dynamic>[] : _cloneJson(historyRaw),
    };
  }

  static void importState(Object? raw) {
    if (raw is! Map) throw const FormatException('Invalid backup section: recorder');
    if (raw.keys.any((Object? key) => key is! String)) {
      throw const FormatException('Invalid backup section: recorder');
    }
    final Map<String, dynamic> parsed = parseConfig(Map<String, dynamic>.from(raw));
    final Map<String, dynamic> updates = <String, dynamic>{
      RecorderKeys.segmentTime: parsed['segmentTime'],
      RecorderKeys.maxTaskCount: parsed['maxTaskCount'],
      RecorderKeys.recordSavePath: parsed['recordSavePath'],
      RecorderKeys.defaultQuality: parsed['defaultQuality'],
      RecorderKeys.maxCacheMB: parsed['maxCacheMB'],
      RecorderKeys.enableCacheLimit: parsed['enableCacheLimit'],
      RecorderKeys.autoReconnect: parsed['autoReconnect'],
      RecorderKeys.maxRetryCount: parsed['maxRetryCount'],
      RecorderKeys.retryDelay: parsed['retryDelay'],
      RecorderKeys.enablePolling: parsed['enablePolling'],
      RecorderKeys.liveCheckInterval: parsed['liveCheckInterval'],
      RecorderKeys.enableBackoff: parsed['enableBackoff'],
      RecorderKeys.maxCheckInterval: parsed['maxCheckInterval'],
      RecorderKeys.autoStartOnBoot: parsed['autoStartOnBoot'],
      RecorderKeys.folderNamingStrategy: parsed['usePinyinForFolder'],
      RecorderKeys.recordDanmaku: parsed['recordDanmaku'],
      RecorderKeys.preferBestStream: parsed['preferBestStream'],
      RecorderKeys.rwTimeout: parsed['rwTimeout'],
      RecorderKeys.threadQueueSize: parsed['threadQueueSize'],
      RecorderKeys.recorderTasks: jsonEncode(parsed['tasks']),
      RecorderKeys.recordHistory: parsed['recordHistory'],
    };
    unawaited(HivePrefUtil.setPrefs(updates));
    if (Get.isRegistered<RecordSettingsController>()) {
      Get.find<RecordSettingsController>().reloadFromConfig();
    }
  }
}
