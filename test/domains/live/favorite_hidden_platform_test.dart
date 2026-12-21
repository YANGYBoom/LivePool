import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Box<dynamic> box;

  setUp(() async {
    Get.testMode = true;
    box = await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    HivePrefUtil.init();
  });

  tearDown(() async {
    Get.reset();
    await box.clear();
    await box.close();
  });

  test('平台显示里关掉的插件平台，启动扫描不会再把它补回来', () async {
    final FavoriteRoomController controller = FavoriteRoomController();
    Get.put<FavoriteRoomController>(controller);

    controller.hotAreasList.assignAll(<String>['bilibili', 'angel_xiaoxinxin']);
    controller.setPlatformShown('angel_xiaoxinxin', shown: false);
    expect(controller.hotAreasList, <String>['bilibili']);
    expect(controller.hiddenPlatformIds, contains('angel_xiaoxinxin'));

    // 模拟重启后插件扫描器重新发现这个插件。
    controller.addRuntimeSites(<String>['angel_xiaoxinxin']);
    expect(controller.hotAreasList, <String>['bilibili']);

    // 用户重新打开平台后才恢复。
    controller.setPlatformShown('angel_xiaoxinxin', shown: true);
    expect(controller.hiddenPlatformIds, isNot(contains('angel_xiaoxinxin')));
    controller.addRuntimeSites(<String>['angel_xiaoxinxin']);
    expect(controller.hotAreasList, contains('angel_xiaoxinxin'));
  });
}
