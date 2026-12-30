import 'dart:io';

// 模块内部相对导入，见 model/loaded_plugin.dart 的说明。
import '../model/loaded_plugin.dart';
import '../model/retired_plugins.dart';

/// 一次目录扫描的结果：能加载的插件，以及加载失败的原因。
///
/// 扫描不做任何补救：坏包只记录，不中断其它插件。插件生态里版本落后的包很
/// 常见，一个坏包不能把整页插件列表干掉。
class PluginScanResult {
  PluginScanResult({required this.plugins, required this.failures});

  final List<LoadedPlugin> plugins;
  final List<PluginLoadFailure> failures;

  bool get isEmpty => plugins.isEmpty && failures.isEmpty;
}

class PluginLoadFailure {
  PluginLoadFailure({required this.path, required this.reason});

  final String path;
  final String reason;

  @override
  String toString() => '$path: $reason';
}

/// 已安装插件的本地仓库。
///
/// 目录布局兼容两种写法：
/// - 扁平：`<root>/bilibili/manifest.json`
/// - 带版本：`<root>/bilibili/2.0.14/manifest.json`
///
/// 带版本时取版本号字符串序最大的一份；真正的语义化比较放到升级器里做，扫描
/// 阶段只保证「能挑出一个能跑的」。
class PluginStore {
  PluginStore(this.root);

  final Directory root;

  /// [preferredVersion] 用来指定某个插件加载哪一版（回滚）；没指定时取最高版本。
  Future<PluginScanResult> scan({String? Function(String pluginId)? preferredVersion}) async {
    final List<LoadedPlugin> plugins = <LoadedPlugin>[];
    final List<PluginLoadFailure> failures = <PluginLoadFailure>[];
    if (!root.existsSync()) {
      return PluginScanResult(plugins: plugins, failures: failures);
    }
    for (final FileSystemEntity entity in root.listSync()) {
      if (entity is! Directory) {
        continue;
      }
      final List<File> manifests = _manifestFilesOf(entity);
      if (manifests.isEmpty) {
        continue;
      }
      manifests.sort((File a, File b) => comparePluginVersions(a.parent, b.parent));
      // 一个插件最多留两个版本（回滚用），两份都试着加载；坏包记录原因后
      // 继续试下一份，别让一个坏版本挡住能跑的版本。
      final List<LoadedPlugin> candidates = <LoadedPlugin>[];
      for (final File manifestFile in manifests.reversed) {
        try {
          candidates.add(await LoadedPlugin.loadDirectory(manifestFile.parent));
        } on Object catch (error) {
          failures.add(PluginLoadFailure(path: manifestFile.parent.path, reason: error.toString()));
        }
      }
      if (candidates.isEmpty) {
        continue;
      }
      final String? pinned = preferredVersion?.call(candidates.first.pluginId);
      LoadedPlugin chosen = candidates.first;
      if (pinned != null && pinned.isNotEmpty) {
        chosen = candidates.firstWhere(
          (LoadedPlugin plugin) => plugin.version == pinned,
          orElse: () => candidates.first,
        );
      }
      // 已下线插件即使留在本地目录里也不再参与注册和展示。
      if (isRetiredAngelPluginId(chosen.pluginId)) {
        continue;
      }
      plugins.add(chosen);
    }
    plugins.sort((LoadedPlugin a, LoadedPlugin b) => a.pluginId.compareTo(b.pluginId));
    return PluginScanResult(plugins: plugins, failures: failures);
  }

  /// 列出某插件已装的所有版本，按版本从高到低。
  List<String> installedVersions(String pluginId) {
    final Directory pluginRoot = Directory('${root.path}${Platform.pathSeparator}$pluginId');
    if (!pluginRoot.existsSync()) {
      return const <String>[];
    }
    final List<Directory> dirs = <Directory>[
      for (final FileSystemEntity entity in pluginRoot.listSync())
        if (entity is Directory)
          if (File('${entity.path}${Platform.pathSeparator}manifest.json').existsSync()) entity,
    ];
    dirs.sort((Directory a, Directory b) => comparePluginVersions(b, a));
    return <String>[for (final Directory dir in dirs) dir.uri.pathSegments.where((String s) => s.isNotEmpty).last];
  }

  /// 删除一个插件目录。调用方负责先把站点从注册表摘掉，避免运行中的会话
  /// 引用一个已经消失的脚本。
  Future<void> remove(String pluginId) async {
    final Directory target = Directory('${root.path}${Platform.pathSeparator}$pluginId');
    if (target.existsSync()) {
      await target.delete(recursive: true);
    }
  }

  /// 带版本目录按语义化版本比较：`2.0.14 > 2.0.9`，按字符串比会选错。
  /// 目录名不是数字版本（扁平布局）时退回字符串比较。
  static int comparePluginVersions(Directory a, Directory b) {
    final String leftName = a.uri.pathSegments.where((String s) => s.isNotEmpty).last;
    final String rightName = b.uri.pathSegments.where((String s) => s.isNotEmpty).last;
    if (_versionSegments(leftName).isEmpty || _versionSegments(rightName).isEmpty) {
      return a.path.compareTo(b.path);
    }
    return comparePluginVersionStrings(leftName, rightName);
  }

  /// 只比较版本号字符串，调用方不必有真实目录（内置插件判断版本用）。
  static int comparePluginVersionStrings(String a, String b) {
    final List<int> left = _versionSegments(a);
    final List<int> right = _versionSegments(b);
    if (left.isEmpty || right.isEmpty) {
      return a.compareTo(b);
    }
    final int length = left.length > right.length ? left.length : right.length;
    for (int i = 0; i < length; i++) {
      final int l = i < left.length ? left[i] : 0;
      final int r = i < right.length ? right[i] : 0;
      if (l != r) {
        return l.compareTo(r);
      }
    }
    return 0;
  }

  static List<int> _versionSegments(String name) {
    final RegExpMatch? match = RegExp(r'^(\d+(?:\.\d+)*)').firstMatch(name);
    if (match == null) {
      return const <int>[];
    }
    return match.group(1)!.split('.').map(int.parse).toList();
  }

  List<File> _manifestFilesOf(Directory pluginRoot) {
    final File flat = File('${pluginRoot.path}${Platform.pathSeparator}manifest.json');
    final List<File> versioned = <File>[
      for (final FileSystemEntity child in pluginRoot.listSync())
        if (child is Directory)
          if (File('${child.path}${Platform.pathSeparator}manifest.json').existsSync())
            File('${child.path}${Platform.pathSeparator}manifest.json'),
    ];
    // 版本目录优先：升级到带版本布局后，根目录残留的旧 manifest 不应再被选中。
    if (versioned.isNotEmpty) {
      return versioned;
    }
    if (flat.existsSync()) {
      return <File>[flat];
    }
    return const <File>[];
  }
}
