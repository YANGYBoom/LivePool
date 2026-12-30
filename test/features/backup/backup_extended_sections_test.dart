import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/config/player_settings_controller.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/iptv/data/iptv_database_backup.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/local_interaction/local_interaction_backup.dart';
import 'package:livepool/domains/recorder/data/consts/recorder_keys.dart';
import 'package:livepool/domains/recorder/data/recorder_backup.dart';
import 'package:livepool/features/backup/backup_controller.dart';
import 'package:livepool/features/browser/browser_download_backup.dart';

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

  group('播放器备份补充字段', () {
    test('超分模式、横屏弹幕高度与鸿蒙退后台小窗导出并解析规范化', () {
      final Map<String, dynamic> parsed = PlayerSettingsController.parseConfig(<String, dynamic>{
        'superResolutionMode': 'quality',
        'landscapeDanmakuHeight': 999.0,
        'ohosPipOnBackground': false,
      });
      expect(parsed['superResolutionMode'], 'quality');
      expect(parsed['landscapeDanmakuHeight'], 480.0);
      expect(parsed['ohosPipOnBackground'], isFalse);

      final Map<String, dynamic> extracted = PlayerSettingsController.extractConfig(<String, dynamic>{
        'player': <String, dynamic>{
          'superResolutionMode': 'efficiency',
          'landscapeDanmakuHeight': 60,
          'ohosPipOnBackground': false,
        },
      });
      expect(extracted['superResolutionMode'], 'efficiency');
      expect(extracted['landscapeDanmakuHeight'], 120.0);
      expect(extracted['ohosPipOnBackground'], isFalse);

      final Map<String, dynamic> defaults = PlayerSettingsController.parseConfig(<String, dynamic>{});
      expect(defaults['superResolutionMode'], 'off');
      expect(defaults['landscapeDanmakuHeight'], 220.0);
      expect(defaults['ohosPipOnBackground'], isTrue);
    });
  });

  group('录制备份', () {
    test('偏好、任务列表与录制历史可导出、校验并恢复', () async {
      await HivePrefUtil.setPrefs(<String, dynamic>{
        RecorderKeys.segmentTime: 900,
        RecorderKeys.maxTaskCount: 5,
        RecorderKeys.recordSavePath: '/downloads',
        RecorderKeys.defaultQuality: '原画',
        RecorderKeys.enableCacheLimit: false,
        RecorderKeys.autoReconnect: true,
        RecorderKeys.recorderTasks: jsonEncode(<Map<String, dynamic>>[
          <String, dynamic>{'id': 't1', 'url': 'https://example/live'},
        ]),
        RecorderKeys.recordHistory: <Map<String, dynamic>>[
          <String, dynamic>{'id': 'h1', 'path': '/downloads/a.mp4'},
        ],
      });

      final Map<String, dynamic> exported = RecorderBackup.exportState();
      expect(RecorderBackup.sectionKeys, containsAll(exported.keys));
      expect(exported['segmentTime'], 900);
      expect(exported['recordSavePath'], '/downloads');
      expect((exported['tasks'] as List).single['id'], 't1');
      expect((exported['recordHistory'] as List).single['path'], '/downloads/a.mp4');

      await HivePrefUtil.setPrefs(<String, dynamic>{
        RecorderKeys.segmentTime: 180,
        RecorderKeys.recordSavePath: '',
        RecorderKeys.recorderTasks: '[]',
        RecorderKeys.recordHistory: <dynamic>[],
      });

      RecorderBackup.importState(exported);

      expect(HivePrefUtil.getInt(RecorderKeys.segmentTime), 900);
      expect(HivePrefUtil.getString(RecorderKeys.defaultQuality), '原画');
      expect(HivePrefUtil.getString(RecorderKeys.recordSavePath), '/downloads');
      expect(HivePrefUtil.getBool(RecorderKeys.enableCacheLimit), isFalse);
      expect((HivePrefUtil.getAnyPref(RecorderKeys.recordHistory) as List).single['id'], 'h1');
      expect(RecorderBackup.exportState()['tasks'], exported['tasks']);
    });

    test('结构损坏拒绝导入', () {
      expect(() => RecorderBackup.parseConfig(<String, dynamic>{'segmentTime': 'bad'}), throwsFormatException);
      expect(() => RecorderBackup.parseConfig(<String, dynamic>{'tasks': 'bad'}), throwsFormatException);
      expect(() => RecorderBackup.importState('bad'), throwsFormatException);
    });
  });

  group('本地互动备份', () {
    test('偏好字段可导出并恢复', () async {
      final Map<String, dynamic> state = <String, dynamic>{
        'enabled': false,
        'userName': '阿爽',
        'selectedTitle': 'host',
        'showAsDanmaku': false,
        'showPlatformBadge': false,
        'showLevelBadge': true,
        'enableGiftEffects': false,
        'previewPlatform': 'douyu',
        'coins': 88,
        'experience': 12,
        'history': <String>['a', 'b'],
        'danmakuPreset': 'custom',
        'danmakuColor': 0xFFFF0000,
        'danmakuFontSize': 24.0,
        'danmakuSpeed': 200.0,
        'danmakuFontWeight': 700,
        'danmakuShowStroke': false,
        'danmakuStrokeWidth': 2.0,
        'danmakuPlacement': 'top',
        'danmakuFontFamily': 'serif',
        'danmakuItalic': true,
        'danmakuOpacity': 0.5,
        'danmakuLetterSpacing': 1.5,
        'danmakuStrokeColor': 0xFF00FF00,
        'danmakuShowShadow': true,
        'danmakuShadowColor': 0xFF0000FF,
        'danmakuShadowBlur': 3.0,
        'danmakuShadowOffset': 2.0,
        'danmakuFixedDurationMs': 3500,
      };
      expect(LocalInteractionBackup.sectionKeys, state.keys.toSet());

      LocalInteractionBackup.importState(state);
      final Map<String, dynamic> exported = LocalInteractionBackup.exportState();
      expect(exported['userName'], '阿爽');
      expect(exported['previewPlatform'], 'douyu');
      expect(exported['history'], <String>['a', 'b']);
      expect(exported['danmakuColor'], 0xFFFF0000);
      expect(exported['danmakuFontSize'], 24.0);
    });

    test('非法类型拒绝导入', () {
      expect(() => LocalInteractionBackup.parseConfig(<String, dynamic>{'enabled': 'yes'}), throwsFormatException);
      expect(
        () => LocalInteractionBackup.parseConfig(<String, dynamic>{
          'history': <dynamic>[1],
        }),
        throwsFormatException,
      );
    });
  });

  group('浏览器下载备份', () {
    test('任务列表可导出并恢复', () async {
      await HivePrefUtil.setString(
        BrowserDownloadBackup.storageKey,
        jsonEncode(<String, dynamic>{
          'list': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'd1',
              'url': 'https://example.com/a.pdf',
              'fileName': 'a.pdf',
              'filePath': '/downloads/a.pdf',
              'receivedBytes': 10,
              'totalBytes': 100,
              'status': 0,
            },
          ],
        }),
      );

      final Map<String, dynamic> exported = BrowserDownloadBackup.exportState();
      expect((exported['list'] as List).single['url'], 'https://example.com/a.pdf');

      await HivePrefUtil.setString(BrowserDownloadBackup.storageKey, '{"list":[]}');
      BrowserDownloadBackup.importState(exported);
      expect(BrowserDownloadBackup.exportState(), exported);
    });

    test('非法结构拒绝导入', () {
      expect(
        () => BrowserDownloadBackup.parseConfig(<String, dynamic>{
          'list': <dynamic>[
            <String, dynamic>{'url': 'https://example.com'},
          ],
        }),
        throwsFormatException,
      );
    });
  });

  group('IPTV 数据库备份', () {
    test('SQLite 数据可校验并可导出字段完整', () {
      final Uint8List header = Uint8List.fromList(<int>[
        ...'SQLite format 3'.codeUnits,
        0,
        ...List<int>.filled(100, 0),
      ]);
      final String data = base64Encode(gzip.encode(header));
      final Map<String, dynamic> parsed = IptvDatabaseBackup.parseConfig(<String, dynamic>{
        'file': IptvDatabaseBackup.fileName,
        'encoding': IptvDatabaseBackup.encoding,
        'data': data,
      });
      expect(parsed['data'], data);
      expect(IptvDatabaseBackup.sectionKeys, <String>{'file', 'encoding', 'data'});
      expect(IptvDatabaseBackup.exportState().keys.toSet(), IptvDatabaseBackup.sectionKeys);
    });

    test('非 SQLite 或损坏数据拒绝导入', () {
      final String notSqlite = base64Encode(gzip.encode(List<int>.filled(64, 1)));
      expect(() => IptvDatabaseBackup.parseConfig(<String, dynamic>{'data': notSqlite}), throwsFormatException);
      expect(() => IptvDatabaseBackup.parseConfig(<String, dynamic>{'data': 'not-base64'}), throwsFormatException);
      expect(() => IptvDatabaseBackup.parseConfig(<String, dynamic>{'file': 'other.db'}), throwsFormatException);
    });
  });

  group('隐藏分区与敏感边界', () {
    test('分区列表新增可见模块且不暴露隐藏分区', () {
      expect(BackupController.backupVersion, 4);
      expect(BackupController.sectionNames, containsAll(<String>['recorder', 'localInteraction', 'browserDownloads']));
      expect(BackupController.sectionNames, isNot(contains(BackupController.hiddenAngelSection)));
      expect(
        BackupController.presentSections(<String, dynamic>{
          BackupController.hiddenAngelSection: <String, dynamic>{'optionVisible': true},
          'recorder': <String, dynamic>{'segmentTime': 600},
        }),
        <String>['recorder'],
      );
    });

    test('按模块导出时隐藏分区始终保留', () {
      final Map<String, dynamic> source = <String, dynamic>{
        'backupVersion': 4,
        'app': <String, dynamic>{'enableBackgroundPlay': true},
        BackupController.hiddenAngelSection: <String, dynamic>{'optionVisible': true},
        'recorder': <String, dynamic>{'segmentTime': 600},
      };
      final Map<String, dynamic> filtered = BackupController.filterBackupSections(source, <String>['app']);
      expect(filtered.keys, containsAll(<String>['app', BackupController.hiddenAngelSection]));
      expect(filtered.containsKey('recorder'), isFalse);
    });

    test('脱敏移除隐藏插件凭据与代理密码但保留其余配置', () {
      final Map<String, dynamic> source = <String, dynamic>{
        'sensitiveDataIncluded': true,
        BackupController.hiddenAngelSection: <String, dynamic>{
          'optionVisible': true,
          'plugins': <String, dynamic>{
            'sources': <String>['https://example/source.json'],
            'enabled': <String, bool>{'foo': true},
            'pinnedVersions': <String, String>{'foo': '1.0.0'},
            'credentials': <String, String>{'foo': 'secret'},
          },
          'installedVersions': <String, List<String>>{
            'foo': <String>['1.0.0'],
          },
          'bundledMarkers': <String>[],
        },
        'proxy': <String, dynamic>{
          'proxyProfiles': <dynamic>[
            <String, dynamic>{'id': 'p1', 'host': '127.0.0.1', 'password': 'pwd'},
          ],
          'proxyPassword': 'legacy',
          'appProxyPassword': '',
        },
      };

      final Map<String, dynamic> redacted = BackupController.redactSensitiveData(source);
      expect(redacted['sensitiveDataIncluded'], isFalse);
      final Map<String, dynamic> hidden = Map<String, dynamic>.from(
        redacted[BackupController.hiddenAngelSection] as Map,
      );
      final Map<String, dynamic> plugins = Map<String, dynamic>.from(hidden['plugins'] as Map);
      expect(plugins.containsKey('credentials'), isFalse);
      expect(plugins['enabled'], <String, bool>{'foo': true});
      expect(hidden['installedVersions'], isA<Map>());
      final Map<String, dynamic> proxy = Map<String, dynamic>.from(redacted['proxy'] as Map);
      expect(proxy['proxyPassword'], '');
      expect((proxy['proxyProfiles'] as List).single['password'], '');
      expect((proxy['proxyProfiles'] as List).single['host'], '127.0.0.1');
    });

    test('隐藏分区解析校验结构并保留旧 platformSettings 兼容', () {
      final Map<String, dynamic> parsed = BackupController.parseHiddenAngelState(<String, dynamic>{
        'optionVisible': true,
        'plugins': <String, dynamic>{
          'sources': <String>['https://example/source.json'],
          'enabled': <String, bool>{'foo': false},
          'pinnedVersions': <String, String>{'foo': '1.2.3'},
          'credentials': <String, String>{'foo': 'c=1'},
        },
        'installedVersions': <String, dynamic>{
          'foo': <dynamic>['1.2.3'],
        },
        'bundledMarkers': <dynamic>['angelBundled_foo_1.2.3'],
      });
      expect(parsed['optionVisible'], isTrue);
      expect((parsed['plugins'] as Map)['credentials'], <String, String>{'foo': 'c=1'});
      expect((parsed['installedVersions'] as Map)['foo'], <String>['1.2.3']);
      expect(parsed['bundledMarkers'], <String>['angelBundled_foo_1.2.3']);
      expect(() => BackupController.parseHiddenAngelState('bad'), throwsFormatException);
      expect(
        () => BackupController.parseHiddenAngelState(<String, dynamic>{'optionVisible': 'yes'}),
        throwsFormatException,
      );

      final Map<String, dynamic> legacy = BackupController.parsePlatformSettings(<String, dynamic>{
        'hotAreasList': <String>['bilibili'],
        'hiddenPlatformIds': <String>[],
        'preferPlatform': 'bilibili',
        'angelPluginOptionVisible': true,
        'angelPlugins': <String, dynamic>{
          'sources': <String>[],
          'enabled': <String, bool>{},
          'pinnedVersions': <String, String>{},
        },
      });
      expect(legacy['angelPluginOptionVisible'], isTrue);
      expect(legacy.containsKey('angelPlugins'), isTrue);
    });
  });
}
