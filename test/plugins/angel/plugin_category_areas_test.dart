import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/models/live_area.dart';
import 'package:livepool/core/models/live_category.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/plugins/angel/site/plugin_live_site.dart';

AngelPluginLiveSite _siteWith(List<Map<String, Object?>> groups) {
  return AngelPluginLiveSite(
    siteId: 'liveall',
    displayName: '直播聚合',
    invoker: (String function, Map<String, Object?> payload) async => jsonEncode(groups),
  );
}

Future<List<String>> _areaNames(AngelPluginLiveSite site) async {
  final List<LiveCategory> categories = await site.getCategores(1, 100);
  return <String>[
    for (final LiveCategory category in categories)
      for (final LiveArea area in category.children) area.areaName ?? '',
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
  });

  tearDownAll(() async {
    await Hive.close();
  });

  test('同名子分区带上父分组名，避免分区页出现一堆重名项', () async {
    final site = _siteWith(<Map<String, Object?>>[
      <String, Object?>{
        'id': 'girls',
        'title': '女主播',
        'subList': <Map<String, Object?>>[
          <String, Object?>{'id': 'tag1', 'title': '新主播'},
          <String, Object?>{'id': 'tag2', 'title': '推荐'},
        ],
      },
      <String, Object?>{
        'id': 'couples',
        'title': '情侣',
        'subList': <Map<String, Object?>>[
          <String, Object?>{'id': 'c_tag1', 'title': '新主播'},
          <String, Object?>{'id': 'c_tag2', 'title': '推荐'},
        ],
      },
    ]);

    final List<String> names = await _areaNames(site);
    expect(names, <String>['女主播 · 新主播', '女主播 · 推荐', '情侣 · 新主播', '情侣 · 推荐']);
    expect(names.toSet().length, names.length);
  });

  test('跨父分组重复挂载的同一 areaId 只保留第一份', () async {
    final site = _siteWith(<Map<String, Object?>>[
      <String, Object?>{
        'id': 'girls',
        'title': '女主播',
        'subList': <Map<String, Object?>>[
          <String, Object?>{'id': 'tag1', 'title': '新主播'},
          <String, Object?>{'id': 'tag2', 'title': '推荐'},
        ],
      },
      <String, Object?>{
        'id': 'couples',
        'title': '情侣',
        'subList': <Map<String, Object?>>[
          <String, Object?>{'id': 'tag1', 'title': '新主播'},
          <String, Object?>{'id': 'tag2', 'title': '推荐'},
        ],
      },
    ]);

    final List<String> names = await _areaNames(site);
    expect(names, <String>['新主播', '推荐']);
  });

  test('独占名字的分组保持原名，不会平白加前缀', () async {
    final site = _siteWith(<Map<String, Object?>>[
      <String, Object?>{
        'id': 'laixiu',
        'title': '🎤来秀直播',
        'subList': <Map<String, Object?>>[
          <String, Object?>{'id': 'laixiu_all', 'title': '全部直播'},
          <String, Object?>{'id': 'laixiu_hot', 'title': '舞蹈'},
        ],
      },
      <String, Object?>{'id': 'changliao', 'title': '💬畅聊直播'},
    ]);

    final List<String> names = await _areaNames(site);
    expect(names, <String>['全部直播', '舞蹈', '💬畅聊直播']);
  });

  test('同一父分组内重复的 areaId 只保留一条', () async {
    final site = _siteWith(<Map<String, Object?>>[
      <String, Object?>{
        'id': 'girls',
        'title': '女主播',
        'subList': <Map<String, Object?>>[
          <String, Object?>{'id': 'tag1', 'title': '新主播'},
          <String, Object?>{'id': 'tag1', 'title': '新主播'},
        ],
      },
    ]);

    final List<String> names = await _areaNames(site);
    expect(names, <String>['新主播']);
  });

  test('hiddenAreaGroupIds 里的分组整组不展示', () async {
    final site = AngelPluginLiveSite(
      siteId: 'liveall',
      displayName: '直播聚合',
      invoker: (String function, Map<String, Object?> payload) async => jsonEncode(<Map<String, Object?>>[
        <String, Object?>{'id': 'laixiu', 'title': '🎤来秀直播'},
        <String, Object?>{'id': 'panda', 'title': '🐼PandaTV'},
        <String, Object?>{
          'id': 'sports1',
          'title': '⚽体育直播',
          'subList': <Map<String, Object?>>[
            <String, Object?>{'id': 'sports1_live', 'title': '正在直播'},
          ],
        },
        <String, Object?>{
          'id': 'stripchat_girls',
          'title': '🌍女主播',
          'subList': <Map<String, Object?>>[
            <String, Object?>{'id': 'tag1', 'title': '新主播'},
          ],
        },
      ]),
      hiddenAreaGroupIds: const <String>{'sports1', 'stripchat_girls'},
    );

    final List<String> names = await _areaNames(site);
    expect(names, <String>['🎤来秀直播', '🐼PandaTV']);
  });
}
