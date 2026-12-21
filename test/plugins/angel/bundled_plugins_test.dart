import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/plugins/angel/install/bundled_plugins.dart';

Uint8List _zip({required String pluginId, required String version, String entry = 'index.js'}) {
  final List<int> manifest = utf8.encode(
    jsonEncode(<String, Object?>{
      'pluginId': pluginId,
      'version': version,
      'apiVersion': 1,
      'displayName': pluginId,
      'entry': entry,
    }),
  );
  final Archive archive = Archive()
    ..addFile(ArchiveFile('manifest.json', manifest.length, manifest))
    ..addFile(ArchiveFile(entry, 2, utf8.encode('//')));
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('angel_bundled_');
  });

  tearDown(() {
    root.deleteSync(recursive: true);
  });

  test('空插件目录会装上内置包', () async {
    await BundledAngelPlugins.installPackages(root, <String, Uint8List>{
      'xiaoxinxin-1.0.4.zip': _zip(pluginId: 'xiaoxinxin', version: '1.0.4'),
    });

    expect(File('${root.path}/xiaoxinxin/1.0.4/manifest.json').existsSync(), isTrue);
  });

  test('本地已有更高版本时内置的旧版本不会覆盖它', () async {
    final File installed = File('${root.path}/xiaoxinxin/1.0.5/manifest.json');
    installed.parent.createSync(recursive: true);
    installed.writeAsStringSync('{}');

    await BundledAngelPlugins.installPackages(root, <String, Uint8List>{
      'xiaoxinxin-1.0.4.zip': _zip(pluginId: 'xiaoxinxin', version: '1.0.4'),
    });

    expect(Directory('${root.path}/xiaoxinxin/1.0.4').existsSync(), isFalse);
    expect(installed.existsSync(), isTrue);
  });

  test('坏包只跳过自己，不影响其它内置包', () async {
    await BundledAngelPlugins.installPackages(root, <String, Uint8List>{
      'broken.zip': Uint8List.fromList(<int>[1, 2, 3]),
      'huajiao-1.1.0.zip': _zip(pluginId: 'huajiao', version: '1.1.0'),
    });

    expect(File('${root.path}/huajiao/1.1.0/manifest.json').existsSync(), isTrue);
  });
}
