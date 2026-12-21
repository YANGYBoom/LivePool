import 'dart:io';

// 模块内部统一用相对导入：让 model/install 这两层可以脱离 Flutter 依赖被
// 独立脚本（tool/angel）直接跑，做插件包的批量体检。
import 'plugin_manifest.dart';

/// 一个已经落在本地、可以直接加载的插件包。
///
/// 目录约定与上游一致：`<插件根>/manifest.json`、`<插件根>/index.js`、
/// 可选的预加载脚本和 `assets/` 图标。宿主只读不写这个目录。
class LoadedPlugin {
  LoadedPlugin({required this.manifest, required this.root});

  final AngelPluginManifest manifest;
  final Directory root;

  String get pluginId => manifest.pluginId;
  String get version => manifest.version;

  /// 站点 id 统一加 `angel_` 前缀，避免和内置适配器同名（内置的 `bilibili`
  /// 和插件的 `bilibili` 是两套实现，收藏、历史都会按 id 区分）。
  String get siteId => 'angel_$pluginId';

  File file(String relativeName) {
    return File('${root.path}${Platform.pathSeparator}$relativeName');
  }

  File get entryFile => file(manifest.entry);

  /// 存在且可读的预加载脚本。缺失的文件不会阻塞加载，只会在诊断里记一条。
  List<File> get preloadFiles {
    return <File>[
      for (final String name in manifest.preloadScripts)
        if (name.isNotEmpty && file(name).existsSync()) file(name),
    ];
  }

  List<String> get missingPreloadScripts {
    return <String>[
      for (final String name in manifest.preloadScripts)
        if (name.isNotEmpty && !file(name).existsSync()) name,
    ];
  }

  /// 按文件名挑选界面图标。插件包里图标命名不统一，只做「像图标」的弱匹配。
  String? iconPath({bool tv = false}) {
    final Directory assets = Directory('${root.path}${Platform.pathSeparator}assets');
    if (!assets.existsSync()) {
      return null;
    }
    final List<File> files = assets
        .listSync()
        .whereType<File>()
        .where((File file) => file.path.toLowerCase().endsWith('.png'))
        .toList();
    if (files.isEmpty) {
      return null;
    }
    final List<String> preferred = tv ? <String>['tv_', 'live_card', 'icon'] : <String>['live_card', 'icon', 'logo'];
    for (final String token in preferred) {
      for (final File file in files) {
        if (file.path.toLowerCase().contains(token)) {
          return file.path;
        }
      }
    }
    return files.first.path;
  }

  static Future<LoadedPlugin> loadDirectory(Directory directory) async {
    final File manifestFile = File('${directory.path}${Platform.pathSeparator}manifest.json');
    if (!manifestFile.existsSync()) {
      throw FileSystemException('缺少 manifest.json', directory.path);
    }
    final AngelPluginManifest manifest = await AngelPluginManifest.load(manifestFile);
    final List<String> issues = manifest.validate();
    if (issues.isNotEmpty) {
      throw FormatException('插件 ${manifest.pluginId} 不可加载：${issues.join('；')}');
    }
    return LoadedPlugin(manifest: manifest, root: directory);
  }

  @override
  String toString() => 'LoadedPlugin($pluginId $version @${root.path})';
}
