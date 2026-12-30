import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/data/area_visibility_store.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_override_store.dart';
import 'package:livepool/features/backup/backup_controller.dart';
import 'package:livepool/plugins/angel/install/plugin_backup.dart';
import 'package:livepool/plugins/angel/install/plugin_credentials.dart';
import 'package:livepool/plugins/angel/install/plugin_sources.dart';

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

  group('直播平台分区管理备份', () {
    final AreaVisibilityStore store = AreaVisibilityStore.instance;

    test('导出后恢复隐藏列表、整体隐藏标记与白名单，并清掉旧平台记录', () async {
      await store.setHidden('douyu', 'douyu|a', hidden: true);
      await store.hideAll('huya', <String>['huya|b', 'huya|c']);
      await store.setHidden('huya', 'huya|c', hidden: false);

      final Map<String, dynamic> snapshot = store.exportState();
      expect((snapshot['hiddenAreas'] as Map)['douyu'], <String>['douyu|a']);
      expect((snapshot['hiddenAll'] as Map)['huya'], isTrue);
      expect((snapshot['allowedAreas'] as Map)['huya'], <String>['huya|c']);

      await store.showAllPlatforms(<String>['douyu', 'huya']);
      await store.setHidden('bilibili', 'bilibili|x', hidden: true);
      final int before = store.revision.value;

      store.importState(snapshot);

      expect(store.revision.value, before + 1);
      expect(store.hiddenFor('douyu'), <String>{'douyu|a'});
      expect(store.hasHideAllMarker('huya'), isTrue);
      expect(store.hiddenFor('huya'), <String>{'huya|b'});
      expect(store.hiddenFor('bilibili'), isEmpty);
      expect(store.exportState(), snapshot);
    });

    test('结构损坏时拒绝导入且不改动现有记录', () async {
      await store.setHidden('douyu', 'douyu|a', hidden: true);

      expect(() => store.importState('bad'), throwsFormatException);
      expect(
        () => store.importState(<String, dynamic>{
          'hiddenAreas': <String, dynamic>{'douyu': 'x'},
        }),
        throwsFormatException,
      );
      expect(
        () => store.importState(<String, dynamic>{
          'hiddenAreas': <String, dynamic>{
            'douyu': <dynamic>[1],
          },
        }),
        throwsFormatException,
      );
      expect(store.hiddenFor('douyu'), <String>{'douyu|a'});
    });
  });

  group('映射合集备份', () {
    final AreaCoverOverrideStore store = AreaCoverOverrideStore.instance;

    test('恢复已保存的平台替换偏好', () {
      store.importState(<String, dynamic>{
        'platforms': <String>['douyu'],
        'saved': true,
      });
      expect(store.prefersCurated('douyu'), isTrue);
      expect(store.prefersCurated('huya'), isFalse);

      final Map<String, dynamic> snapshot = store.exportState();
      expect(snapshot, <String, dynamic>{
        'platforms': <String>['douyu'],
        'saved': true,
      });

      store.importState(<String, dynamic>{
        'platforms': <String>['huya'],
        'saved': true,
      });
      expect(store.prefersCurated('huya'), isTrue);

      store.importState(snapshot);
      expect(store.prefersCurated('douyu'), isTrue);
      expect(store.prefersCurated('huya'), isFalse);
      expect(store.exportState(), snapshot);
    });

    test('「从未设置」恢复后仍走小心心默认平台', () {
      store.importState(<String, dynamic>{'platforms': <String>[], 'saved': false});
      expect(store.exportState()['saved'], isFalse);
      expect(store.prefersCurated('angel_xiaoxinxin_extra'), isTrue);
      expect(store.prefersCurated('douyu'), isFalse);

      final Map<String, dynamic> defaultSnapshot = store.exportState();
      store.importState(<String, dynamic>{
        'platforms': <String>['douyu'],
        'saved': true,
      });
      expect(store.prefersCurated('douyu'), isTrue);

      store.importState(defaultSnapshot);
      expect(store.exportState(), defaultSnapshot);
      expect(store.prefersCurated('angel_xiaoxinxin_extra'), isTrue);
      expect(store.prefersCurated('douyu'), isFalse);
    });

    test('结构损坏时抛出格式异常', () {
      expect(() => store.importState(<String, dynamic>{'platforms': 'douyu'}), throwsFormatException);
      expect(
        () => store.importState(<String, dynamic>{
          'platforms': <dynamic>[1],
        }),
        throwsFormatException,
      );
      expect(
        () => store.importState(<String, dynamic>{'platforms': <String>[], 'saved': 'yes'}),
        throwsFormatException,
      );
    });

    test('备份解析支持附带封面风格列表与清单缓存', () {
      final Map<String, dynamic> parsed = BackupController.parseAreaCoverMapping(<String, dynamic>{
        'platforms': <String>['douyu'],
        'saved': true,
        'coverPack': <String, dynamic>{'activeId': 'pack-a', 'manifest': '{"packs":[]}', 'updatedAt': 123},
      });
      expect(parsed['platforms'], <String>['douyu']);
      expect(parsed['saved'], isTrue);
      expect(parsed['coverPack'], <String, dynamic>{
        'activeId': 'pack-a',
        'manifest': '{"packs":[]}',
        'updatedAt': 123,
      });

      expect(
        () => BackupController.parseAreaCoverMapping(<String, dynamic>{
          'platforms': <String>[],
          'saved': true,
          'coverPack': <String, dynamic>{'activeId': 1},
        }),
        throwsFormatException,
      );
      expect(
        () => BackupController.parseAreaCoverMapping(<String, dynamic>{
          'platforms': <String>[],
          'saved': true,
          'coverPack': 'bad',
        }),
        throwsFormatException,
      );
    });
  });

  group('平台显示与授权备份', () {
    test('导出解析平台显示字段与 Angel 插件状态', () async {
      await AngelPluginSourceStore.add('https://a.example/source.json');
      await HivePrefUtil.setBool('angelPluginEnabled_foo', false);
      await HivePrefUtil.setString('angelPluginVersion_foo', '1.2.3');
      await AngelPluginCredentialStore.save('foo', 'a=1; b=2');

      final Map<String, dynamic> withSecrets = AngelPluginBackup.exportState(includeCredentials: true);
      expect(withSecrets['sources'], <String>['https://a.example/source.json']);
      expect(withSecrets['enabled'], <String, bool>{'foo': false});
      expect(withSecrets['pinnedVersions'], <String, String>{'foo': '1.2.3'});
      expect(withSecrets['credentials'], <String, String>{'foo': 'a=1; b=2'});

      final Map<String, dynamic> redacted = AngelPluginBackup.exportState(includeCredentials: false);
      expect(redacted.containsKey('credentials'), isFalse);

      final Map<String, dynamic> parsed = BackupController.parsePlatformSettings(<String, dynamic>{
        'hotAreasList': <String>['bilibili', 'douyu'],
        'hiddenPlatformIds': <String>['huya'],
        'preferPlatform': 'douyu',
        'angelPluginOptionVisible': true,
        'angelPlugins': withSecrets,
      });
      expect(parsed['hotAreasList'], <String>['bilibili', 'douyu']);
      expect(parsed['hiddenPlatformIds'], <String>['huya']);
      expect(parsed['preferPlatform'], 'douyu');
      expect(parsed['angelPluginOptionVisible'], isTrue);

      expect(
        () => BackupController.parsePlatformSettings(<String, dynamic>{
          'hotAreasList': 'douyu',
          'hiddenPlatformIds': <String>[],
          'preferPlatform': 'douyu',
        }),
        throwsFormatException,
      );
      expect(
        () => BackupController.parsePlatformSettings(<String, dynamic>{
          'hotAreasList': <String>[],
          'hiddenPlatformIds': <String>[],
          'preferPlatform': 'douyu',
          'angelPlugins': <String, dynamic>{'sources': 'bad'},
        }),
        throwsFormatException,
      );
    });

    test('Angel 插件设置恢复会覆盖开关、版本、来源，并保留未导出的登录态', () async {
      await AngelPluginSourceStore.add('https://old.example/source.json');
      await HivePrefUtil.setBool('angelPluginEnabled_foo', false);
      await HivePrefUtil.setString('angelPluginVersion_foo', '1.2.3');
      await AngelPluginCredentialStore.save('foo', 'a=1; b=2');
      final Map<String, dynamic> withSecrets = AngelPluginBackup.exportState(includeCredentials: true);
      final Map<String, dynamic> withoutSecrets = AngelPluginBackup.exportState(includeCredentials: false);

      await HivePrefUtil.setBool('angelPluginEnabled_foo', true);
      await HivePrefUtil.setBool('angelPluginEnabled_bar', false);
      await HivePrefUtil.setString('angelPluginVersion_foo', '9.9.9');
      await AngelPluginCredentialStore.save('foo', 'c=3');

      AngelPluginBackup.importState(withoutSecrets);
      expect(HivePrefUtil.getBool('angelPluginEnabled_foo'), isFalse);
      expect(HivePrefUtil.getBool('angelPluginEnabled_bar'), isTrue);
      expect(HivePrefUtil.getString('angelPluginVersion_foo'), '1.2.3');
      expect(AngelPluginSourceStore.list(), <String>['https://old.example/source.json']);
      expect(AngelPluginCredentialStore.cookieFor('foo'), 'c=3');

      AngelPluginBackup.importState(withSecrets);
      expect(AngelPluginCredentialStore.cookieFor('foo'), 'a=1; b=2');
    });

    test('脱敏会移除 Angel 插件登录 Cookie 但保留其他平台设置', () {
      final Map<String, dynamic> source = <String, dynamic>{
        'sensitiveDataIncluded': true,
        'webdav': <String, dynamic>{'webDavConfigs': <dynamic>[]},
        'cookie': <String, dynamic>{'bilibiliCookie': 'secret'},
        'platformSettings': <String, dynamic>{
          'hotAreasList': <String>['bilibili'],
          'hiddenPlatformIds': <String>[],
          'preferPlatform': 'bilibili',
          'angelPluginOptionVisible': false,
          'angelPlugins': <String, dynamic>{
            'sources': <String>[],
            'enabled': <String, bool>{},
            'pinnedVersions': <String, String>{},
            'credentials': <String, String>{'foo': 'a=1'},
          },
        },
      };

      final Map<String, dynamic> redacted = BackupController.redactSensitiveData(source);
      expect(redacted.containsKey('webdav'), isFalse);
      expect(redacted.containsKey('cookie'), isFalse);
      expect(redacted['sensitiveDataIncluded'], isFalse);
      final Map<String, dynamic> platformSettings = Map<String, dynamic>.from(redacted['platformSettings'] as Map);
      expect(platformSettings['hotAreasList'], <String>['bilibili']);
      expect((platformSettings['angelPlugins'] as Map).containsKey('credentials'), isFalse);
      expect((platformSettings['angelPlugins'] as Map)['enabled'], <String, bool>{});
    });

    test('FavoriteRoomController 只恢复平台显示字段', () {
      final FavoriteRoomController controller = FavoriteRoomController();
      Get.put<FavoriteRoomController>(controller);

      controller.restorePlatformDisplay(
        hotAreasList: <String>['douyu', 'bilibili'],
        hiddenPlatformIds: <String>['huya'],
        preferPlatform: 'douyu',
      );

      expect(controller.hotAreasList, <String>['douyu', 'bilibili']);
      expect(controller.hiddenPlatformIds, <String>['huya']);
      expect(controller.preferPlatform.v, 'douyu');
    });

    test('备份分区列表包含新增的三个模块', () {
      expect(
        BackupController.sectionNames,
        containsAll(<String>['platformSettings', 'areaVisibility', 'areaCoverMapping']),
      );
    });

    test('IPTV 隐藏时备份分区不再提供 IPTV 项', () {
      expect(BackupController.sectionNames, isNot(contains('iptv')));
      expect(BackupController.tvSectionNames, isNot(contains('iptv')));
      expect(
        BackupController.presentSections(<String, dynamic>{
          'iptv': <String, dynamic>{},
          'history': <String, dynamic>{},
        }),
        <String>['history'],
      );
    });
  });
}
