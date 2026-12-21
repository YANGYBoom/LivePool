import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';

import 'plugin_installer.dart';
import 'plugin_store.dart';

/// 随 App 一起打包的 Angel Live 插件（`assets/angellive_plugins/*.zip`）。
///
/// 插件包在仓库里和源码一起维护，启动时自动装进 `ANGEL_PLUGINS` 目录，用户
/// 打开 App 就能在平台列表看到，不必再从链接或本地文件安装。
///
/// 安装过内置版本、或本地已经有更高版本时只写一个标记不重复安装：用户手动删掉
/// 内置插件后不会在下次启动时复活，只有内置版本号变大才会再装一次。
abstract final class BundledAngelPlugins {
  static const String assetDirectory = 'assets/angellive_plugins';

  static Future<void> seed(Directory root) async {
    final Map<String, Uint8List> packages = <String, Uint8List>{};
    for (final String asset in await _zipAssets()) {
      try {
        packages[asset] = (await rootBundle.load(asset)).buffer.asUint8List();
      } on Object {
        // 单个资源读不出来不影响其它内置包。
      }
    }
    await installPackages(root, packages);
  }

  /// 安装一批内置包，key 只用于错误提示。抽出来是为了能在测试里直接喂字节。
  @visibleForTesting
  static Future<void> installPackages(Directory root, Map<String, Uint8List> packages) async {
    if (packages.isEmpty) {
      return;
    }
    final PluginInstaller installer = PluginInstaller(root);
    final PluginStore store = PluginStore(root);
    for (final MapEntry<String, Uint8List> entry in packages.entries) {
      final ({String pluginId, String version})? info = _readIdentity(entry.value);
      if (info == null) {
        continue;
      }
      final String marker = 'angelBundled_${info.pluginId}_${info.version}';
      if (_isMarked(marker)) {
        continue;
      }
      if (!_shouldInstall(store, info.pluginId, info.version)) {
        await _mark(marker);
        continue;
      }
      try {
        await installer.installZipBytes(entry.value, fileName: entry.key);
        await _mark(marker);
      } on Object {
        // 内置包损坏不该拖住启动；不写标记，下次启动再试一次。
      }
    }
  }

  /// 只有本地没有任何版本、且所有已装版本都低于内置版本时才装。
  ///
  /// 用户从在线插件源装了更新的版本后，内置的老版本不能把它顶回去。
  static bool _shouldInstall(PluginStore store, String pluginId, String version) {
    final List<String> installed = store.installedVersions(pluginId);
    return installed.every((String each) => PluginStore.comparePluginVersionStrings(each, version) < 0);
  }

  /// 标记读写都不能打断启动：Hive 还没就绪时最多是下次启动再判断一次。
  static bool _isMarked(String key) {
    try {
      return HivePrefUtil.getBool(key) ?? false;
    } on Object {
      return false;
    }
  }

  static Future<void> _mark(String key) async {
    try {
      await HivePrefUtil.setBool(key, true);
    } on Object {
      // 标记写不进去只会让下次启动多判断一次，不影响本次安装结果。
    }
  }

  static Future<List<String>> _zipAssets() async {
    try {
      final AssetManifest manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      return manifest
          .listAssets()
          .where((String key) => key.startsWith('$assetDirectory/') && key.toLowerCase().endsWith('.zip'))
          .toList(growable: false);
    } on Object {
      return const <String>[];
    }
  }

  /// 从 ZIP 里读 `pluginId` / `version`，避免为每个包再维护一份索引文件。
  static ({String pluginId, String version})? _readIdentity(Uint8List bytes) {
    try {
      final Archive archive = ZipDecoder().decodeBytes(bytes);
      String manifestPath = '';
      ArchiveFile? manifestFile;
      for (final ArchiveFile entry in archive.files) {
        if (!entry.isFile) {
          continue;
        }
        final String name = entry.name.replaceAll('\\', '/');
        if (name != 'manifest.json' && !name.endsWith('/manifest.json')) {
          continue;
        }
        if (manifestPath.isEmpty || name.split('/').length < manifestPath.split('/').length) {
          manifestPath = name;
          manifestFile = entry;
        }
      }
      if (manifestFile == null) {
        return null;
      }
      final Object? decoded = jsonDecode(utf8.decode(manifestFile.readBytes() ?? <int>[]));
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      final Object? pluginId = decoded['pluginId'];
      final Object? version = decoded['version'];
      if (pluginId is! String || version is! String) {
        return null;
      }
      final String id = pluginId.trim();
      final String ver = version.trim();
      if (id.isEmpty || ver.isEmpty) {
        return null;
      }
      return (pluginId: id, version: ver);
    } on Object {
      return null;
    }
  }
}
