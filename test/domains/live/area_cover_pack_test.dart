import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/domain/area_cover_pack.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_artwork_view.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_builtin_pack.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_pack_store.dart';
import 'package:remixicon/remixicon.dart';

const String _musicUrl = 'https://example.com/music.png';

String _manifestJson({
  String id = 'demo',
  bool includeLicense = true,
  bool includeAuthor = true,
  Map<String, dynamic>? extraPack,
}) {
  final List<Map<String, dynamic>> packs = <Map<String, dynamic>>[];
  if (extraPack != null) packs.add(extraPack);
  packs.add(<String, dynamic>{
    'id': id,
    'name': '示例风格',
    'description': '测试清单',
    if (includeLicense) 'license': 'CC0 1.0',
    if (includeAuthor) 'author': 'Example Author',
    'sourceUrl': 'https://example.com/source',
    'categories': <Map<String, dynamic>>[
      <String, dynamic>{
        'label': '音乐',
        'keywords': <String>['音乐', '唱歌'],
        'cover': _musicUrl,
      },
      <String, dynamic>{
        'label': '舞蹈',
        'keywords': <String>['舞蹈', '跳舞'],
        'cover': 'https://example.com/dance.png',
      },
    ],
  });
  return jsonEncode(<String, dynamic>{'version': 1, 'packs': packs});
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final List<String> builtinIds = builtinAreaCoverPacks.map((AreaCoverPack p) => p.id).toList();

  setUpAll(() async {
    await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
  });

  setUp(() async {
    await HivePrefUtil.remove('area_cover_pack_manifest_cache');
    await HivePrefUtil.remove('area_cover_pack_active_id');
    await HivePrefUtil.remove('area_cover_pack_manifest_updated_at');
  });

  tearDownAll(() async {
    await Hive.close();
  });

  group('封面风格模型', () {
    test('内置风格覆盖 40 个语义且封面唯一', () {
      expect(builtinAreaCoverPack.id, builtinAreaCoverPackId);
      expect(builtinAreaCoverPack.entries.length, 40);
      final covers = builtinAreaCoverPack.entries.map((e) => e.cover).toSet();
      expect(covers, hasLength(builtinAreaCoverPack.entries.length));
      expect(covers.every((cover) => builtinAreaArtworkOf(cover) != null), isTrue);
      expect(builtinAreaCoverPack.license, isNotEmpty);
      expect(builtinAreaCoverPack.author, isNotEmpty);
    });

    test('五套内置风格都覆盖 40 个语义且封面可解析', () {
      expect(builtinAreaCoverPacks, hasLength(5));
      for (final AreaCoverPack pack in builtinAreaCoverPacks) {
        expect(pack.builtin, isTrue);
        expect(pack.entries, hasLength(40));
        final Set<String> covers = pack.entries.map((AreaCoverEntry e) => e.cover).toSet();
        expect(covers, hasLength(40));
        expect(covers.every((cover) => builtinAreaArtworkOf(cover) != null), isTrue);
      }
      expect(builtinAreaArtworkOf('builtin:music')?.style, BuiltinArtworkStyle.gradient);
      expect(builtinAreaArtworkOf('builtin:dark:music')?.style, BuiltinArtworkStyle.dark);
      expect(builtinAreaArtworkOf('builtin:pastel:music')?.style, BuiltinArtworkStyle.pastel);
      expect(builtinAreaArtworkOf('builtin:flat:music')?.style, BuiltinArtworkStyle.flat);
      expect(builtinAreaArtworkOf('builtin:illustrated:music')?.style, BuiltinArtworkStyle.asset);
      expect(builtinAreaArtworkOf('builtin:illustrated:music')?.assetPath, 'assets/cover_packs/illustrated/music.jpg');
    });

    test('3D 插画风格的 40 张随包图片都存在', () {
      final AreaCoverPack illustrated = builtinAreaCoverPacks.firstWhere(
        (AreaCoverPack pack) => pack.id == 'builtin-illustrated',
      );
      for (final AreaCoverEntry entry in illustrated.entries) {
        final BuiltinAreaArtwork? artwork = builtinAreaArtworkOf(entry.cover);
        expect(artwork, isNotNull);
        expect(artwork!.assetPath, isNotNull);
        expect(File(artwork.assetPath!).existsSync(), isTrue, reason: 'missing ${artwork.assetPath}');
      }
    });

    test('预览去重后保留 40 个不同标签与封面', () {
      final previews = builtinAreaCoverPack.previewEntries;
      expect(previews, hasLength(40));
      expect(previews.map((e) => e.label).toSet(), hasLength(40));
      expect(previews.map((e) => e.cover).toSet(), hasLength(40));
    });

    test('包含匹配优先取最长关键字，避免宽别名误命中', () {
      expect(builtinAreaCoverPack.match('交友'), builtinAreaCoverPack.match('相亲'));
      expect(builtinAreaCoverPack.match('交友互动'), builtinAreaCoverPack.match('闲聊'));
      expect(builtinAreaCoverPack.match('舞蹈直播'), builtinAreaCoverPack.match('舞蹈'));
      expect(builtinAreaCoverPack.match('音乐台'), builtinAreaCoverPack.match('音乐'));
      expect(builtinAreaCoverPack.match('户外探险'), builtinAreaCoverPack.match('户外'));
    });

    test('带许可的清单可解析，缺许可或缺作者的风格被拒绝', () {
      final packs = AreaCoverPack.parseManifest(_manifestJson(), reservedIds: <String>{builtinAreaCoverPackId});
      expect(packs, hasLength(1));
      expect(packs.single.license, 'CC0 1.0');
      expect(packs.single.author, 'Example Author');
      expect(packs.single.match('唱歌'), isNotEmpty);

      final missingLicense = AreaCoverPack.parseManifest(
        _manifestJson(includeLicense: false),
        reservedIds: <String>{builtinAreaCoverPackId},
      );
      expect(missingLicense, isEmpty);

      final missingAuthor = AreaCoverPack.parseManifest(
        _manifestJson(includeAuthor: false),
        reservedIds: <String>{builtinAreaCoverPackId},
      );
      expect(missingAuthor, isEmpty);
    });

    test('坏风格被跳过，不拖垮同清单里的正常风格', () {
      final packs = AreaCoverPack.parseManifest(
        _manifestJson(
          extraPack: <String, dynamic>{
            'id': 'broken',
            'name': '坏风格',
            'license': 'CC0',
            'author': 'x',
            'categories': <Map<String, dynamic>>[
              <String, dynamic>{
                'label': '音乐',
                'keywords': <String>['音乐'],
                'cover': 'javascript:alert(1)',
              },
            ],
          },
        ),
        reservedIds: <String>{builtinAreaCoverPackId},
      );
      expect(packs.map((p) => p.id), <String>['demo']);
    });

    test('保留 id 冲突与非法 id 都被拒绝', () {
      final conflict = AreaCoverPack.parseManifest(
        _manifestJson(id: builtinAreaCoverPackId),
        reservedIds: <String>{builtinAreaCoverPackId},
      );
      expect(conflict, isEmpty);

      final badId = AreaCoverPack.parseManifest(
        _manifestJson(id: 'Bad ID!'),
        reservedIds: <String>{builtinAreaCoverPackId},
      );
      expect(badId, isEmpty);
    });

    test('版本不匹配的清单直接拒绝', () {
      expect(
        () => AreaCoverPack.parseManifest(
          jsonEncode(<String, dynamic>{'version': 2, 'packs': <Object>[]}),
          reservedIds: <String>{builtinAreaCoverPackId},
        ),
        throwsFormatException,
      );
      expect(
        () => AreaCoverPack.parseManifest('not json', reservedIds: <String>{builtinAreaCoverPackId}),
        throwsFormatException,
      );
    });

    test('随包内置清单可解析并带有完整授权信息', () {
      final raw = File('assets/cover_packs/manifest.json').readAsStringSync();
      final packs = AreaCoverPack.parseManifest(raw, reservedIds: <String>{builtinAreaCoverPackId});
      expect(packs, isNotEmpty);
      for (final pack in packs) {
        expect(pack.id, isNot(builtinAreaCoverPackId));
        expect(pack.license, isNotEmpty);
        expect(pack.author, isNotEmpty);
        expect(pack.sourceUrl, startsWith('https://'));
        expect(pack.entries, isNotEmpty);
        expect(pack.entries.every((entry) => entry.cover.startsWith('https://')), isTrue);
      }
      final twemoji = packs.firstWhere((pack) => pack.id == 'twemoji');
      expect(twemoji.entries, hasLength(40));
      expect(twemoji.license, contains('CC-BY'));
    });
  });

  group('封面风格仓库', () {
    test('在线刷新后发现并切换到新风格，切回内置立即生效', () async {
      final store = AreaCoverPackStore.forTest(
        manifestUrl: 'https://example.com/manifest.json',
        fetcher: (String url) async => _manifestJson(),
      );
      expect(store.packs.map((p) => p.id), builtinIds);
      expect(store.matchActive('音乐'), startsWith('builtin:'));

      final ok = await store.refreshOnline();
      expect(ok, isTrue);
      expect(store.packs.map((p) => p.id), <String>[...builtinIds, 'demo']);
      expect(store.packs.last.entries, hasLength(2));

      expect(await store.selectPack('demo'), isTrue);
      expect(store.activePackId, 'demo');
      expect(store.matchActive('音乐'), _musicUrl);

      expect(await store.selectPack(builtinAreaCoverPackId), isTrue);
      expect(store.matchActive('音乐'), startsWith('builtin:'));

      expect(await store.selectPack('missing'), isFalse);
    });

    test('在线刷新失败时保留已有风格与缓存', () async {
      int calls = 0;
      final store = AreaCoverPackStore.forTest(
        manifestUrl: 'https://example.com/manifest.json',
        fetcher: (String url) async {
          calls++;
          if (calls == 1) return _manifestJson();
          throw const SocketException('offline');
        },
      );
      expect(await store.refreshOnline(), isTrue);
      expect(store.packs, hasLength(builtinIds.length + 1));
      await store.selectPack('demo');

      final ok = await store.refreshOnline();
      expect(ok, isFalse);
      expect(store.packs, hasLength(builtinIds.length + 1));
      expect(store.activePackId, 'demo');
      expect(store.matchActive('音乐'), _musicUrl);
      expect(store.lastError, isNotEmpty);
    });

    test('在线清单没有合法风格时不清空现有风格', () async {
      final store = AreaCoverPackStore.forTest(
        manifestUrl: 'https://example.com/manifest.json',
        fetcher: (String url) async => _manifestJson(includeLicense: false),
      );
      expect(await store.refreshOnline(), isFalse);
      expect(store.packs.map((p) => p.id), builtinIds);
    });

    test('切换结果写入偏好，新实例启动即可恢复', () async {
      await HivePrefUtil.setString('area_cover_pack_manifest_cache', _manifestJson());
      await HivePrefUtil.setString('area_cover_pack_active_id', 'demo');
      addTearDown(() async {
        await HivePrefUtil.remove('area_cover_pack_manifest_cache');
        await HivePrefUtil.remove('area_cover_pack_active_id');
        await HivePrefUtil.remove('area_cover_pack_manifest_updated_at');
      });

      final store = AreaCoverPackStore.forTest(
        manifestUrl: 'https://example.com/manifest.json',
        fetcher: (String url) async => throw const SocketException('offline'),
      );
      expect(store.packs.map((p) => p.id), <String>[...builtinIds, 'demo']);
      expect(store.activePackId, 'demo');
      expect(store.matchActive('唱歌'), _musicUrl);
    });

    test('缓存的清单失效时回退内置风格且不抛错', () async {
      await HivePrefUtil.setString('area_cover_pack_manifest_cache', '{broken');
      await HivePrefUtil.setString('area_cover_pack_active_id', 'demo');
      addTearDown(() async {
        await HivePrefUtil.remove('area_cover_pack_manifest_cache');
        await HivePrefUtil.remove('area_cover_pack_active_id');
      });

      final store = AreaCoverPackStore.forTest(
        manifestUrl: 'https://example.com/manifest.json',
        fetcher: (String url) async => throw const SocketException('offline'),
      );
      expect(store.packs.map((p) => p.id), builtinIds);
      expect(store.activePack.id, builtinAreaCoverPackId);
    });
  });

  group('内置封面渲染', () {
    testWidgets('内置风格显示渐变图标而不是网络图片', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: SizedBox(width: 92, height: 92, child: BuiltinAreaCoverTile(source: 'builtin:music')),
        ),
      );
      expect(find.byIcon(Remix.music_2_fill), findsOneWidget);
    });

    testWidgets('未知内置封面显示占位图标', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: SizedBox(width: 92, height: 92, child: BuiltinAreaCoverTile(source: 'builtin:does-not-exist')),
        ),
      );
      expect(find.byIcon(Remix.image_line), findsOneWidget);
    });
  });
}
