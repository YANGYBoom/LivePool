import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:livepool/core/platform/app_path_manager.dart';
import 'package:livepool/domains/iptv/data/local/db_service.dart';
import 'package:livepool/get/get.dart';
import 'package:path/path.dart' as p;

/// IPTV 本地数据库（订阅源、频道、收藏、EPG、回看与定时录制）的备份。
///
/// 数据以 gzip + base64 写进备份文件，避免纯文本备份里出现大段二进制。
abstract final class IptvDatabaseBackup {
  static const String fileName = '${AppPathManager.iptvTable}.db';
  static const String encoding = 'gzip+base64';
  static const Set<String> sectionKeys = <String>{'file', 'encoding', 'data'};

  static String _databasePath() =>
      p.join(AppPathManager().basePath, AppPathManager.dirIptvCache, AppPathManager.iptvTable, fileName);

  static Map<String, dynamic> exportState() {
    try {
      final File file = File(_databasePath());
      if (!file.existsSync() || file.lengthSync() == 0) {
        return <String, dynamic>{'file': fileName, 'encoding': encoding, 'data': ''};
      }
      final Uint8List bytes = file.readAsBytesSync();
      return <String, dynamic>{'file': fileName, 'encoding': encoding, 'data': base64Encode(gzip.encode(bytes))};
    } catch (_) {
      return <String, dynamic>{'file': fileName, 'encoding': encoding, 'data': ''};
    }
  }

  static Map<String, dynamic> parseConfig(Map<String, dynamic> json) {
    final Object? file = json['file'];
    if (file != null && file != fileName) {
      throw const FormatException('Invalid backup field: iptvDatabase.file');
    }
    final Object? enc = json['encoding'];
    if (enc != null && enc != encoding) {
      throw const FormatException('Invalid backup field: iptvDatabase.encoding');
    }
    final Object? data = json['data'];
    if (data == null) return <String, dynamic>{'file': fileName, 'encoding': encoding, 'data': ''};
    if (data is! String) throw const FormatException('Invalid backup field: iptvDatabase.data');
    if (data.isNotEmpty) {
      try {
        final Uint8List decoded = Uint8List.fromList(gzip.decode(base64Decode(data)));
        if (decoded.length < 16 || String.fromCharCodes(decoded.sublist(0, 15)) != 'SQLite format 3') {
          throw const FormatException('Invalid backup field: iptvDatabase.data');
        }
      } on FormatException {
        rethrow;
      } catch (_) {
        throw const FormatException('Invalid backup field: iptvDatabase.data');
      }
    }
    return <String, dynamic>{'file': fileName, 'encoding': encoding, 'data': data};
  }

  /// 把备份里的数据库写回本机并触发重新打开。空数据表示导出时没有可备份的数据库。
  static Future<void> restoreState(Object? raw) async {
    if (raw is! Map || raw.keys.any((Object? key) => key is! String)) {
      throw const FormatException('Invalid backup section: iptvDatabase');
    }
    final Map<String, dynamic> parsed = parseConfig(Map<String, dynamic>.from(raw));
    final String data = parsed['data'] as String;
    if (data.isEmpty) return;
    final Uint8List bytes = Uint8List.fromList(gzip.decode(base64Decode(data)));
    if (Get.isRegistered<DbService>()) {
      await Get.find<DbService>().replaceDatabaseBytes(bytes);
      return;
    }
    final File file = File(_databasePath());
    await file.parent.create(recursive: true);
    await _deleteSidecars(file);
    await file.writeAsBytes(bytes, flush: true);
  }

  static Future<void> _deleteSidecars(File file) async {
    for (final String suffix in const <String>['-wal', '-shm', '-journal']) {
      final File sidecar = File('${file.path}$suffix');
      if (await sidecar.exists()) {
        try {
          await sidecar.delete();
        } catch (_) {}
      }
    }
  }
}
