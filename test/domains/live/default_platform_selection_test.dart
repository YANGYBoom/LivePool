import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Box<dynamic> box;

  setUp(() async {
    Get.testMode = true;
    box = await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
  });

  tearDown(() async {
    Get.reset();
    await box.clear();
    await box.close();
  });

  test('首次安装只启用热门平台并完成目录迁移', () {
    final FavoriteRoomController controller = FavoriteRoomController();
    Get.put<FavoriteRoomController>(controller);
    controller.onInit();

    expect(controller.hotAreasList, Sites.defaultEnabledSiteIds);
    expect(controller.hotAreasList.length, lessThan(Sites.supportSites.length));
    expect(controller.hotAreasList, containsAll(<String>['bilibili', 'huya', 'douyu', 'douyin', 'kuaishou']));
    expect(controller.hotAreasList, isNot(contains('cc')));
    expect(controller.hotAreasList, isNot(contains('twitch')));
    expect(controller.siteCatalogMigration.v, FavoriteRoomController.currentSiteCatalogMigration);
  });

  test('老用户已保存的平台列表与顺序不被默认精简覆盖', () async {
    await HivePrefUtil.setStringList('hotAreasList', <String>['douyu', 'bilibili', 'huya']);
    await HivePrefUtil.setInt('siteCatalogMigration', FavoriteRoomController.currentSiteCatalogMigration);

    final FavoriteRoomController controller = FavoriteRoomController();
    Get.put<FavoriteRoomController>(controller);
    controller.onInit();

    expect(controller.hotAreasList, <String>['douyu', 'bilibili', 'huya']);
  });

  test('更早版本的老用户只补新平台，不清空已有自定义顺序', () async {
    await HivePrefUtil.setStringList('hotAreasList', <String>['douyu', 'bilibili']);
    await HivePrefUtil.setInt('siteCatalogMigration', 0);

    final FavoriteRoomController controller = FavoriteRoomController();
    Get.put<FavoriteRoomController>(controller);
    controller.onInit();

    expect(controller.hotAreasList.take(2), <String>['douyu', 'bilibili']);
    expect(controller.hotAreasList, contains('twitch'));
    expect(controller.hotAreasList, isNot(contains('xiaohongshu')));
    expect(controller.siteCatalogMigration.v, FavoriteRoomController.currentSiteCatalogMigration);
  });
}
