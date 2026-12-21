import 'package:livepool/get/get.dart';
import 'package:livepool/domains/iptv/data/local/database.dart' as database;

class DbService extends GetxService {
  late final database.AppDatabase db;

  Future<DbService> init() async {
    db = database.AppDatabase();
    return this;
  }
}
