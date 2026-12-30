import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';

import '../model/retired_plugins.dart';
import 'plugin_installer.dart';
import 'plugin_store.dart';

/// 一个随 App 内置的插件包信息（用于在插件源页列出内置包）。
class BundledAngelPackage {
  const BundledAngelPackage({
    required this.asset,
    required this.pluginId,
    required this.version,
    required this.displayName,
  });

  final String asset;
  final String pluginId;
  final String version;
  final String displayName;
}

/// 随 App 一起打包的 Angel Live 插件（`assets/angellive_plugins/*.zip`）。
///
/// 插件包在仓库里和源码一起维护，启动时自动装进 `ANGEL_PLUGINS` 目录，用户
/// 打开 App 就能在平台列表看到，不必再从链接或本地文件安装。
///
/// 安装过内置版本、或本地已经有更高版本时只写一个标记不重复安装：用户手动删掉
/// 内置插件后不会在下次启动时复活，只有内置版本号变大才会再装一次。
abstract final class BundledAngelPlugins {
  static const String assetDirectory = 'assets/angellive_plugins';

  /// 内置包列表的展示顺序：小心心在前、来秀在后，其余按名称排。
  static const List<String> sortFirstPluginIds = <String>['xiaoxinxin', 'laixiu'];

  /// 启动时不自动安装的内置包：只在插件源页「内置插件包」里列出（未勾选），
  /// 由用户自己手动勾选后才安装。目前已没有需要手动勾选的内置包。
  static const Set<String> manualInstallPluginIds = <String>{};

  static Future<void> seed(Directory root) async {
    final Map<String, Uint8List> packages = <String, Uint8List>{};
    for (final String asset in await _zipAssets()) {
      try {
        final Uint8List bytes = (await rootBundle.load(asset)).buffer.asUint8List();
        final ({String pluginId, String version})? info = _readIdentity(bytes);
        if (info == null || isRetiredAngelPluginId(info.pluginId) || manualInstallPluginIds.contains(info.pluginId)) {
          continue;
        }
        packages[asset] = bytes;
      } on Object {
        // 单个资源读不出来不影响其它内置包。
      }
    }
    await installPackages(root, packages);
  }

  /// 列出 `assets/angellive_plugins/*.zip` 里的全部内置包。
  static Future<List<BundledAngelPackage>> listPackages() async {
    final List<String> assets = (await _zipAssets()).toList()..sort();
    final List<BundledAngelPackage> packages = <BundledAngelPackage>[];
    for (final String asset in assets) {
      try {
        final Uint8List bytes = (await rootBundle.load(asset)).buffer.asUint8List();
        final ({String pluginId, String version, String displayName})? info = _readManifestInfo(bytes);
        if (info == null || isRetiredAngelPluginId(info.pluginId)) {
          continue;
        }
        packages.add(
          BundledAngelPackage(
            asset: asset,
            pluginId: info.pluginId,
            version: info.version,
            displayName: info.displayName,
          ),
        );
      } on Object {
        // 单个资源读不出来不影响其它内置包展示。
      }
    }
    // 固定展示的插件按管理页同样的顺序（小心心 → 来秀）排前面，其余按名称排。
    packages.sort((BundledAngelPackage a, BundledAngelPackage b) {
      final int ai = sortFirstPluginIds.indexOf(a.pluginId);
      final int bi = sortFirstPluginIds.indexOf(b.pluginId);
      final int aRank = ai < 0 ? sortFirstPluginIds.length : ai;
      final int bRank = bi < 0 ? sortFirstPluginIds.length : bi;
      if (aRank != bRank) {
        return aRank.compareTo(bRank);
      }
      return a.displayName.compareTo(b.displayName);
    });
    return packages;
  }

  /// 用户删掉内置插件后调用：把这些内置包标成「已经装过」，下次启动不再自动补装。
  static Future<void> rememberUninstalled(String pluginId) async {
    for (final BundledAngelPackage package in await listPackages()) {
      if (package.pluginId == pluginId) {
        await _mark('angelBundled_${package.pluginId}_${package.version}');
      }
    }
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
      if (info == null || isRetiredAngelPluginId(info.pluginId)) {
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
    final ({String pluginId, String version, String displayName})? info = _readManifestInfo(bytes);
    return info == null ? null : (pluginId: info.pluginId, version: info.version);
  }

  /// 从 ZIP 里读 manifest 的 `pluginId` / `version` / `displayName`。
  static ({String pluginId, String version, String displayName})? _readManifestInfo(Uint8List bytes) {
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
      final Object? rawDisplayName = decoded['displayName'];
      final String displayName = rawDisplayName is String && rawDisplayName.trim().isNotEmpty
          ? rawDisplayName.trim()
          : id;
      return (pluginId: id, version: ver, displayName: displayName);
    } on Object {
      return null;
    }
  }
}
