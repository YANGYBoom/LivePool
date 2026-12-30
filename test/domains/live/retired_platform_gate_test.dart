import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/plugins/angel/install/bundled_plugins.dart';
import 'package:livepool/plugins/angel/install/plugin_store.dart';
import 'package:livepool/plugins/angel/model/retired_plugins.dart';

Uint8List _pluginZip({required String pluginId, required String version}) {
  final List<int> manifest = utf8.encode(
    jsonEncode(<String, Object?>{
      'pluginId': pluginId,
      'version': version,
      'apiVersion': 1,
      'displayName': pluginId,
      'entry': 'index.js',
    }),
  );
  final Archive archive = Archive()
    ..addFile(ArchiveFile('manifest.json', manifest.length, manifest))
    ..addFile(ArchiveFile('index.js', 2, utf8.encode('//')));
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void _writePlugin(Directory root, String pluginId, String version) {
  final Directory dir = Directory('${root.path}/$pluginId/$version')..createSync(recursive: true);
  File('${dir.path}/manifest.json').writeAsStringSync(
    jsonEncode(<String, Object?>{
      'pluginId': pluginId,
      'version': version,
      'apiVersion': 1,
      'displayName': pluginId,
      'entry': 'index.js',
    }),
  );
  File('${dir.path}/index.js').writeAsStringSync('//');
}

void main() {
  test('LOOK 直播、niconico、TikTok、小红书、YouTube 已下线：不在可选平台中，也不再视为支持', () {
    for (final String id in <String>['looklive', 'niconico', 'tiktok', 'xiaohongshu', 'youtube']) {
      expect(Sites.isSupported(id), isFalse, reason: id);
      expect(Sites.isRetired(id), isTrue, reason: id);
      expect(Sites.supportSites.any((Site site) => site.id == id), isFalse, reason: id);
    }
    expect(Sites.isRetiredLink('https://look.163.com/live?id=123'), isTrue);
    expect(Sites.isRetiredLink('https://live.nicovideo.jp/watch/lv352124384'), isTrue);
    expect(Sites.isRetiredLink('https://www.tiktok.com/@someone/live'), isTrue);
    expect(Sites.isRetiredLink('https://www.xiaohongshu.com/livestream/123'), isTrue);
    expect(Sites.isRetiredLink('https://xhslink.com/a/abc'), isTrue);
    expect(Sites.isRetiredLink('https://www.youtube.com/watch?v=abc'), isTrue);
    expect(Sites.isRetiredLink('https://youtu.be/abc'), isTrue);
    expect(Sites.defaultEnabledSiteIds, isNot(contains('xiaohongshu')));
  });

  test('Stripchat 插件已下线：站点与分享链接按已下线处理', () {
    expect(isRetiredAngelPluginId('stripchat'), isTrue);
    expect(isRetiredAngelPluginId('angel_stripchat'), isTrue);
    expect(isRetiredAngelPluginId('xiaoxinxin'), isFalse);
    expect(Sites.isRetired('angel_stripchat'), isTrue);
    expect(Sites.isSupported('angel_stripchat'), isFalse);
    expect(Sites.isRetiredLink('https://stripchat.com/xiaokui777'), isTrue);
  });

  test('已下线插件不会通过内置包安装，也不会被本地扫描注册', () async {
    final Directory root = Directory.systemTemp.createTempSync('angel_retired_');
    addTearDown(() => root.deleteSync(recursive: true));

    await BundledAngelPlugins.installPackages(root, <String, Uint8List>{
      'stripchat-1.1.6.zip': _pluginZip(pluginId: 'stripchat', version: '1.1.6'),
      'xiaoxinxin-1.0.10.zip': _pluginZip(pluginId: 'xiaoxinxin', version: '1.0.10'),
    });

    expect(Directory('${root.path}/stripchat').existsSync(), isFalse);
    expect(File('${root.path}/xiaoxinxin/1.0.10/manifest.json').existsSync(), isTrue);

    _writePlugin(root, 'stripchat', '1.1.6');
    final PluginScanResult result = await PluginStore(root).scan();
    expect(result.plugins.map((plugin) => plugin.pluginId), contains('xiaoxinxin'));
    expect(result.plugins.map((plugin) => plugin.pluginId), isNot(contains('stripchat')));
  });
}
