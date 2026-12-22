import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/get/get.dart';
import 'package:livepool/plugins/angel/model/loaded_plugin.dart';
import 'package:livepool/plugins/angel/model/plugin_manifest.dart';
import 'package:livepool/plugins/angel/site/plugin_site_catalog.dart';

AngelPluginSiteHandle _xiaoxinxinHandle() {
  final LoadedPlugin plugin = LoadedPlugin(
    manifest: AngelPluginManifest(
      pluginId: 'xiaoxinxin',
      version: '1.0.0',
      apiVersion: 1,
      liveTypes: const <String>['1'],
      entry: 'index.js',
      displayName: '小心心直播',
    ),
    root: Directory.systemTemp,
  );
  return AngelPluginSiteHandle(plugin: plugin, invoker: (String function, Map<String, Object?> payload) async => '{}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Box<dynamic> box;

  setUp(() async {
    Get.testMode = true;
    box = await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
    AngelPluginCatalog.instance.replaceAll(<AngelPluginSiteHandle>[_xiaoxinxinHandle()]);
  });

  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    AngelPluginCatalog.instance.clear();
    Get.reset();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await box.clear();
    await box.close();
  });

  test('Angel 插件入口默认隐藏，解锁后才进入可选平台、首选平台与关注可见集合', () async {
    await HivePrefUtil.setStringList('hotAreasList', <String>['angel_xiaoxinxin', 'bilibili', 'huya']);
    await HivePrefUtil.setString('preferPlatform', 'angel_xiaoxinxin');
    await HivePrefUtil.setInt('siteCatalogMigration', 38);

    final AppSettingsController app = AppSettingsController();
    Get.put<AppSettingsController>(app, permanent: true);
    expect(app.angelPluginOptionVisible.value, isFalse);

    final FavoriteRoomController favorites = FavoriteRoomController();
    Get.put<FavoriteRoomController>(favorites);

    expect(favorites.hotAreasList, <String>['angel_xiaoxinxin', 'bilibili', 'huya']);
    expect(favorites.visibleHotAreasList, <String>['bilibili', 'huya']);
    expect(favorites.preferPlatform.value, 'bilibili', reason: '未解锁时已保存的 Angel 首选平台要回退到可见平台');

    expect(Sites.supportSites.any((Site site) => site.id == 'angel_xiaoxinxin'), isFalse);
    expect(Sites().availableSites().map((Site site) => site.id), <String>[
      'bilibili',
      'huya',
    ], reason: '平台显示与首页平台列表都要过滤未解锁的 Angel 平台');

    favorites.changePreferPlatform('angel_xiaoxinxin');
    expect(favorites.preferPlatform.value, isNot('angel_xiaoxinxin'), reason: '未解锁时不能选择 Angel 平台作为首选');

    app.revealAngelPluginOption();
    await Future<void>.delayed(Duration.zero);

    expect(Sites.supportSites.any((Site site) => site.id == 'angel_xiaoxinxin'), isTrue);
    expect(Sites().availableSites().map((Site site) => site.id), <String>['angel_xiaoxinxin', 'bilibili', 'huya']);
    expect(favorites.visibleHotAreasList, <String>['angel_xiaoxinxin', 'bilibili', 'huya']);

    favorites.changePreferPlatform('angel_xiaoxinxin');
    expect(favorites.preferPlatform.value, 'angel_xiaoxinxin');
  });
}
