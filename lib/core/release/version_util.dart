import 'dart:async';

import 'package:livepool/gen/env.g.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/logging/app_log.dart';
import 'package:livepool/core/network/race_http.dart';
import 'package:livepool/core/consts/app_consts.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:livepool/core/release/github_mirror.dart';
import 'package:livepool/core/models/release_model.dart';
import 'package:livepool/core/platform/platform_utils.dart';
import 'package:livepool/core/release/release_asset_urls.dart';
import 'package:livepool/core/release/release_history_source.dart';

class LatestRelease {
  const LatestRelease({required this.version, required this.notes, required this.pageUrl});

  /// Release 的 tag，例如 `v1.2.0`。
  final String version;

  /// Release 说明（Markdown）。
  final String notes;

  /// 该 Release 的 GitHub 页面地址，取不到时回退到项目的 releases 列表页。
  final String pageUrl;
}

class VersionUtil {
  static PackageInfo? _packageInfo;

  static final String updateOwner = AppConfig.livepoolUpdateOwner;
  static final String updateRepository = AppConfig.livepoolUpdateRepository;

  static const String upstreamProjectUrl = 'https://github.com/liuchuancong/pure_live';

  static final String projectUrl = 'https://github.com/$updateOwner/$updateRepository';

  static final String issuesUrl = '$projectUrl/issues';

  static final String githubUrl = 'https://github.com/$updateOwner';

  static const String email = '17792321552@163.com';
  static const String emailUrl = 'mailto:17792321552@163.com?subject=LivePool Feedback';

  static const String telegramGroup = 't.me/livepool_channel';
  static const String telegramGroupUrl = 'https://t.me/livepool_channel';

  static final String releaseUrl = 'https://api.github.com/repos/$updateOwner/$updateRepository/releases?per_page=30';

  /// 项目的 GitHub 发布页：手动检查更新命中后，下载入口指向这里。
  static final String releasesPageUrl = '$projectUrl/releases';

  /// 最新 Release 的 API（返回 tag_name / body / html_url）。
  static final String latestReleaseApiUrl =
      'https://api.github.com/repos/$updateOwner/$updateRepository/releases/latest';

  static final GitHubMirror mirror = GitHubMirror(owner: updateOwner, repo: updateRepository, branch: 'main');

  static List<String> get _versionUrls => SettingsService.to.app.useGitHubOriginForUpdates.v
      ? [mirror.rawUrl('assets/version.json')]
      : mirror.mirrors('assets/version.json');

  final isHasNewVersion = false.obs;

  static String latestVersion = '';
  static int? latestBuildNumber;
  static int latestVersionNum = 0;
  static String latestUpdateLog = '';
  static bool prerelease = false;
  static String downloadUrl = '';

  static Set<String> latestAndroidAbis = AppConsts.supportAndroidAbis;

  static List<Map<String, dynamic>> latestAssets = [];

  static bool latestWindowsMsixAvailable = false;

  var allReleased = [].obs;

  static Map<String, dynamic>? _cachedVersionJson;

  static final RxBool historyLoading = false.obs;
  static final RxBool historyError = false.obs;

  /// 鸿蒙上没有 package_info_plus 实现（插件注册表里没它），
  /// `PackageInfo.fromPlatform()` 拿不到值，关于页会显示 v0.0.0。
  /// 这里兜一个编译期常量，取值必须与 `pubspec.yaml` 的 `version` 保持一致
  /// （发版时两处一起改）。
  ///
  /// 注意：系统「应用信息」里的版本号来自 `pubspec.yaml` 的 `version`——
  /// `flutter build hap` 会把它传给 hvigor 覆盖 `AppScope/app.json5` 的
  /// versionName / versionCode，所以只改 app.json5 不生效。
  /// 当前按 `AppScope/app.json5` 的版本显示：1.0.1 / 2。
  static const String harmonyVersion = '1.0.1';
  static const int harmonyBuildNumber = 2;

  static Future<void> initPackageInfo() async {
    try {
      _packageInfo = await PackageInfo.fromPlatform();
    } catch (_) {
      _packageInfo = null;
    }
  }

  static String get version {
    final String? resolved = _packageInfo?.version;
    if (resolved != null && resolved.isNotEmpty && resolved != '0.0.0') return resolved;
    if (PlatformUtils.isOhos) return harmonyVersion;
    return resolved ?? '0.0.0';
  }

  static int get buildNumber {
    final int? resolved = int.tryParse(_packageInfo?.buildNumber ?? '');
    if (resolved != null && resolved > 0) return resolved;
    if (PlatformUtils.isOhos) return harmonyBuildNumber;
    return resolved ?? 0;
  }

  /// 手动检查更新：先读 GitHub Releases，取不到再退回 `assets/version.json`。
  ///
  /// 只读 GitHub API 是不够的：这条网络下 api.github.com 经常不可达，
  /// 而 raw / jsdelivr 镜像通常可用，所以保留版本文件作为兜底。
  /// 返回 null 表示两条路都失败，调用方应提示"检查失败"。
  static Future<LatestRelease?> checkLatestRelease() async {
    final fromApi = await _fetchLatestReleaseFromApi();
    if (fromApi != null) return fromApi;
    return _fetchLatestReleaseFromVersionJson();
  }

  static Future<LatestRelease?> _fetchLatestReleaseFromApi() async {
    final urls = <String>[
      latestReleaseApiUrl,
      // GitHub API 在部分网络下不可达，kkgithub 提供同构接口兜底。
      'https://api.kkgithub.com/repos/$updateOwner/$updateRepository/releases/latest',
    ];
    try {
      final Map<String, dynamic>? data = await RaceHttp.fetchJson(
        urls,
        headers: {'User-Agent': 'LivePool', 'Accept': 'application/vnd.github+json'},
      ).timeout(const Duration(seconds: 8));
      if (data == null) return null;

      final tag = (data['tag_name'] ?? data['name'] ?? '').toString().trim();
      if (tag.isEmpty) return null;

      final pageUrl = (data['html_url'] ?? '').toString().trim();
      return LatestRelease(
        version: tag,
        notes: (data['body'] ?? '').toString(),
        pageUrl: pageUrl.isEmpty ? releasesPageUrl : pageUrl,
      );
    } catch (e) {
      Log.w('[version] 检查 GitHub Release 失败: $e');
      return null;
    }
  }

  static Future<LatestRelease?> _fetchLatestReleaseFromVersionJson() async {
    try {
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final urls = _versionUrls.map((e) => '$e?ts=$timestamp').toList();
      final Map<String, dynamic>? data = await RaceHttp.fetchJson(
        urls,
        headers: {'User-Agent': 'LivePool', 'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 8));
      if (data == null) return null;

      final selected = selectPlatformVersionData(data, platform: _currentPlatformKey);
      final parsedVersion = (selected['version'] ?? '').toString().trim();
      if (parsedVersion.isEmpty) return null;

      // 这个仓库是从上游 fork 来的，`assets/version.json` 里可能还留着上游的
      // 版本号与下载地址；后者指向别人的仓库时不能当作本项目的发布信息，
      // 否则会把 3.x 的旧数据误报成"有新版本"。
      final downloadUrl = (selected['download_url'] ?? '').toString();
      if (!downloadUrl.contains('$updateOwner/$updateRepository')) {
        Log.w('[version] version.json 不属于 $updateOwner/$updateRepository，已忽略');
        return null;
      }

      return LatestRelease(
        version: parsedVersion,
        notes: (selected['version_desc'] ?? '').toString(),
        pageUrl: releasesPageUrl,
      );
    } catch (e) {
      Log.w('[version] 读取 version.json 失败: $e');
      return null;
    }
  }

  Future<bool> checkUpdate() async {
    if (!SettingsService.to.app.enableAutoCheckUpdate.v) {
      Log.d('[version] 自动更新已全局关闭，跳过更新检查');
      return false;
    }
    if (_cachedVersionJson != null) {
      Log.d('[version]: version=${_cachedVersionJson!['version']} build=${_cachedVersionJson!['build_number']}');
      try {
        _applyVersionData(_cachedVersionJson!);
        await _loadLatestReleaseAssets();
        isHasNewVersion.value = hasNewVersion();
        return true;
      } catch (_) {
        _cachedVersionJson = null;
        _resetAfterFailedCheck();
        return false;
      }
    }

    try {
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final urls = _versionUrls.map((e) => '$e?ts=$timestamp').toList();
      final data = await RaceHttp.fetchJson(
        urls,
        headers: {
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
              'AppleWebKit/537.36 (KHTML, like Gecko) '
              'Chrome/120.0.0.0 Safari/537.36',
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 10));

      if (data == null) {
        _resetAfterFailedCheck();
        return false;
      }

      _applyVersionData(data);

      await _loadLatestReleaseAssets();

      _cachedVersionJson = data;

      isHasNewVersion.value = hasNewVersion();

      return true;
    } catch (e, s) {
      Log.e('[version] 更新检查失败: $e', s);
      _resetAfterFailedCheck();
      return false;
    }
  }

  static Future<void> _loadLatestReleaseAssets() async {
    latestAssets = [];
    final version = _normalizeVersion(latestVersion);

    if (version.isEmpty) {
      return;
    }
    try {
      final releases = await ReleaseHistorySource.load(forceRefresh: true);
      ReleaseModel? currentRelease;
      for (final release in releases) {
        if (_normalizeVersion(release.version) == version) {
          currentRelease = release;
          break;
        }
      }

      if (currentRelease == null) {
        return;
      }

      final assetList = <Map<String, dynamic>>[];
      for (final file in currentRelease.files) {
        final name = file.name.trim();
        final url = file.url.trim();
        if (name.isEmpty || url.isEmpty) {
          continue;
        }
        assetList.add(<String, dynamic>{'name': name, 'browser_download_url': url});
      }

      final assets = ReleaseAssetUrls(assets: assetList);
      latestAssets = assets.all.entries
          .map((entry) => <String, dynamic>{'name': entry.key, 'url': entry.value})
          .toList();
    } catch (e, s) {
      Log.e('[version] releases.json 获取失败: $e', s);
      latestAssets = [];
    }
  }

  static String _normalizeVersion(String value) {
    return value.replaceFirst(RegExp(r'^[vV]'), '').trim();
  }

  static void _applyVersionData(Map<String, dynamic> data) {
    final selected = selectPlatformVersionData(data, platform: _currentPlatformKey);

    final parsedVersion = selected['version']?.toString().trim() ?? '';

    final parsedBuildNumber = _versionInt(selected['build_number']);

    if (parsedVersion.isEmpty || parsedBuildNumber == null || parsedBuildNumber <= 0) {
      throw const FormatException('Incomplete release identity');
    }

    latestVersion = parsedVersion;

    latestVersionNum = _versionInt(selected['version_num']) ?? 0;

    latestBuildNumber = parsedBuildNumber;

    latestUpdateLog = selected['version_desc']?.toString() ?? '';

    prerelease = selected['prerelease'] == true;

    downloadUrl = selected['download_url']?.toString() ?? '';

    latestAndroidAbis = selectAndroidAbis(selected);

    latestWindowsMsixAvailable = selected['windows_msix_available'] == true;
  }

  static Set<String> selectAndroidAbis(Map<String, dynamic> data) {
    final raw = data['android_abis'];

    if (raw is! List) {
      return const {'arm64-v8a'};
    }

    return raw.map((item) => item.toString()).where(AppConsts.supportAndroidAbis.contains).toSet();
  }

  static Map<String, dynamic> selectPlatformVersionData(Map<String, dynamic> data, {required String platform}) {
    final platforms = data['platforms'];

    final platformData = platforms is Map ? platforms[platform] : null;

    if (platformData is! Map) {
      return data;
    }

    return {...data, ...Map<String, dynamic>.from(platformData)};
  }

  static String get _currentPlatformKey {
    if (PlatformUtils.isWindows) {
      return 'windows';
    }

    if (PlatformUtils.isAndroid) {
      return 'android';
    }

    if (PlatformUtils.isMacOS) {
      return 'macos';
    }

    if (PlatformUtils.isIOS) {
      return 'ios';
    }

    if (PlatformUtils.isLinux) {
      return 'linux';
    }

    return 'default';
  }

  static bool hasNewVersion() {
    return isNewerVersion(latestVersion, version);
  }

  static bool isNewerVersion(String latest, String current) {
    try {
      final latestClean = latest.split(RegExp(r'[-+]'))[0].replaceFirst(RegExp('^[vV]'), '').trim();

      final currentClean = current.split(RegExp(r'[-+]'))[0].replaceFirst(RegExp('^[vV]'), '').trim();

      final latestParts = latestClean.split('.').map(int.parse).toList();

      final currentParts = currentClean.split('.').map(int.parse).toList();

      final maxLength = latestParts.length > currentParts.length ? latestParts.length : currentParts.length;

      while (latestParts.length < maxLength) {
        latestParts.add(0);
      }

      while (currentParts.length < maxLength) {
        currentParts.add(0);
      }

      for (int i = 0; i < maxLength; i++) {
        if (latestParts[i] > currentParts[i]) {
          return true;
        }

        if (latestParts[i] < currentParts[i]) {
          return false;
        }
      }
    } catch (_) {}

    return false;
  }

  static int? _versionInt(Object? value) {
    return switch (value) {
      int number => number,
      num number => number.toInt(),
      String text => int.tryParse(text.trim()),
      _ => null,
    };
  }

  void _resetAfterFailedCheck() {
    latestVersion = version;

    latestBuildNumber = buildNumber > 0 ? buildNumber : null;

    latestVersionNum = 0;
    latestUpdateLog = '';
    prerelease = false;
    downloadUrl = '';

    latestAndroidAbis = AppConsts.supportAndroidAbis;

    latestAssets = [];

    latestWindowsMsixAvailable = false;

    isHasNewVersion.value = false;
  }
}
