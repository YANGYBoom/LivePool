import 'dart:io';
import 'dart:typed_data';

import 'package:livepool/core/platform/app_path_manager.dart';
import 'package:livepool/domains/iptv/data/local/database.dart' as database;
import 'package:livepool/get/get.dart';
import 'package:path/path.dart' as p;

class DbService extends GetxService {
  late database.AppDatabase db;

  Future<DbService> init() async {
    db = database.AppDatabase();
    return this;
  }

  Future<File> databaseFile() async {
    final Directory dir = await AppPathManager().getDir(AppPathManager.dirIptvCache);
    return File(p.join(dir.path, AppPathManager.iptvTable, '${AppPathManager.iptvTable}.db'));
  }

  /// 用备份里的数据库字节替换本机数据库。先关闭旧连接，再写盘并重新打开。
  Future<void> replaceDatabaseBytes(Uint8List bytes) async {
    try {
      await db.close();
    } catch (_) {}
    final File file = await databaseFile();
    if (!await file.parent.exists()) await file.parent.create(recursive: true);
    for (final String suffix in const <String>['-wal', '-shm', '-journal']) {
      final File sidecar = File('${file.path}$suffix');
      if (await sidecar.exists()) {
        try {
          await sidecar.delete();
        } catch (_) {}
      }
    }
    await file.writeAsBytes(bytes, flush: true);
    db = database.AppDatabase();
  }
}
