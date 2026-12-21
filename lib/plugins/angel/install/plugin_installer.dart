import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

// 模块内部相对导入。
import '../model/loaded_plugin.dart';
import 'plugin_store.dart';
import '../model/plugin_manifest.dart';

/// 安装失败的原因。界面可以直接用 [message] 提示用户。
class PluginInstallException implements Exception {
  PluginInstallException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'PluginInstallException($code: $message)';
}

/// 从 ZIP 安装插件包。
///
/// 目标布局与 [PluginStore] 的扫描规则一致：`<root>/<pluginId>/<version>/`。
/// 安装前先校验 manifest 的 `apiVersion`，坏包不落盘——半装的目录会让扫描
/// 每次都失败，用户还得手工清理。
class PluginInstaller {
  PluginInstaller(this.root);

  final Directory root;

  /// 安装一个 ZIP 的字节内容。`fileName` 只用于错误提示。
  Future<LoadedPlugin> installZipBytes(List<int> bytes, {String? fileName, String? expectedSha256}) async {
    final String actualSha256 = sha256.convert(bytes).toString();
    final String? expected = expectedSha256?.trim().toLowerCase();
    if (expected != null && expected.isNotEmpty && expected != actualSha256) {
      throw PluginInstallException('HASH_MISMATCH', '插件包 SHA-256 不匹配（期望 $expected，实际 $actualSha256）');
    }
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } on Object catch (error) {
      throw PluginInstallException('BAD_ZIP', '无法解析压缩包${fileName == null ? '' : '（$fileName）'}：$error');
    }

    final Map<String, ArchiveFile> files = <String, ArchiveFile>{};
    for (final ArchiveFile entry in archive.files) {
      if (!entry.isFile) {
        continue;
      }
      final String name = entry.name.replaceAll('\\', '/');
      if (name.startsWith('/') || name.split('/').contains('..')) {
        // 防目录穿越：插件包不应该往插件根目录以外写文件。
        continue;
      }
      files[name] = entry;
    }

    final String manifestPath = _pickManifestPath(files);
    if (manifestPath.isEmpty) {
      throw PluginInstallException('NO_MANIFEST', '压缩包里没有 manifest.json');
    }
    final String prefix = manifestPath.substring(0, manifestPath.length - 'manifest.json'.length);

    AngelPluginManifest manifest;
    try {
      final Object? decoded = jsonDecode(utf8.decode(files[manifestPath]!.readBytes() ?? <int>[]));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('manifest.json 不是对象');
      }
      manifest = AngelPluginManifest.fromJson(decoded);
    } on Object catch (error) {
      throw PluginInstallException('BAD_MANIFEST', 'manifest.json 解析失败：$error');
    }
    final List<String> problems = manifest.validate();
    if (problems.isNotEmpty) {
      throw PluginInstallException('INVALID_MANIFEST', problems.join('；'));
    }
    if (manifest.pluginId.contains(RegExp(r'[/\\]'))) {
      throw PluginInstallException('INVALID_MANIFEST', 'pluginId 不能包含路径分隔符');
    }

    final String entryPath = '$prefix${manifest.entry}';
    if (!files.containsKey(entryPath)) {
      throw PluginInstallException('MISSING_ENTRY', '缺少入口脚本 ${manifest.entry}');
    }

    final Directory target = Directory(
      '${root.path}${Platform.pathSeparator}${manifest.pluginId}'
      '${Platform.pathSeparator}${manifest.version}',
    );
    // 同版本重装：先清掉旧目录，避免残留上一版的脚本。
    if (target.existsSync()) {
      target.deleteSync(recursive: true);
    }
    target.createSync(recursive: true);

    for (final MapEntry<String, ArchiveFile> entry in files.entries) {
      final String name = entry.key;
      if (!name.startsWith(prefix)) {
        continue;
      }
      final String relative = name.substring(prefix.length);
      if (relative.isEmpty) {
        continue;
      }
      final File output = File(
        '${target.path}${Platform.pathSeparator}'
        '${relative.replaceAll('/', Platform.pathSeparator)}',
      );
      output.parent.createSync(recursive: true);
      output.writeAsBytesSync(entry.value.readBytes() ?? <int>[]);
    }

    final LoadedPlugin plugin = await LoadedPlugin.loadDirectory(target);
    // 只保留刚装好的这一版：留着旧版本会让扫描结果和执行版本都变得不确定，
    // 回滚等 M6 再做的时候再引入显式的版本槽。
    _pruneOtherVersions(manifest.pluginId, manifest.version);
    return plugin;
  }

  /// 每次安装只保留两份：刚装好的版本，加一份版本号最高的旧版本用于回滚。
  void _pruneOtherVersions(String pluginId, String version) {
    final Directory pluginRoot = Directory('${root.path}${Platform.pathSeparator}$pluginId');
    if (!pluginRoot.existsSync()) {
      return;
    }
    final List<Directory> versionDirs = <Directory>[];
    for (final FileSystemEntity entity in pluginRoot.listSync()) {
      if (entity is! Directory) {
        continue;
      }
      final String name = entity.uri.pathSegments.where((String s) => s.isNotEmpty).last;
      if (!RegExp(r'^\d').hasMatch(name)) {
        // 插件根下的 assets 等目录不能误删。
        continue;
      }
      if (!File('${entity.path}${Platform.pathSeparator}manifest.json').existsSync()) {
        continue;
      }
      versionDirs.add(entity);
    }
    versionDirs.sort((Directory a, Directory b) => PluginStore.comparePluginVersions(b, a));
    final Set<String> keep = <String>{version};
    for (final Directory dir in versionDirs) {
      final String name = dir.uri.pathSegments.where((String s) => s.isNotEmpty).last;
      if (name == version) {
        continue;
      }
      // 版本目录里比当前新的（降级安装）优先留作回滚目标；没有就留次高。
      keep.add(name);
      break;
    }
    for (final Directory dir in versionDirs) {
      final String name = dir.uri.pathSegments.where((String s) => s.isNotEmpty).last;
      if (keep.contains(name)) {
        continue;
      }
      try {
        dir.deleteSync(recursive: true);
      } on Object {
        // 删不掉旧版本不影响新版本使用，下次安装还会再试一次。
      }
    }
  }

  /// 找层级最浅的 manifest.json：有的包打成 `<插件目录>/manifest.json`，有的
  /// 直接平铺在根目录。
  String _pickManifestPath(Map<String, ArchiveFile> files) {
    String best = '';
    for (final String name in files.keys) {
      if (name != 'manifest.json' && !name.endsWith('/manifest.json')) {
        continue;
      }
      if (best.isEmpty || name.split('/').length < best.split('/').length) {
        best = name;
      }
    }
    return best;
  }
}
