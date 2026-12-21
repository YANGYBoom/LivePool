import 'dart:convert';

import 'package:livepool/core/index.dart';
import 'package:livepool/core/logging/app_log.dart';
import 'package:livepool/features/version/app_update_flow.dart';
import 'package:livepool/core/network/race_http.dart';
import 'package:livepool/core/network/http_client.dart';
import 'package:livepool/core/models/release_model.dart';

typedef ReleaseHistoryExternalLauncher = Future<bool> Function(Uri uri);
typedef ReleaseHistoryDownloadHandler = Future<void> Function(String url, {String? fileName});
typedef ReleaseHistoryLoader = Future<List<ReleaseModel>> Function();

class ReleaseHistoryRepository {
  ReleaseHistoryRepository._();

  static final ReleaseHistoryRepository instance = ReleaseHistoryRepository._();

  static const Map<String, String> defaultHeaders = <String, String>{
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
        'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/151.0.0.0 Safari/537.36',
    'Accept': 'application/json,text/plain,*/*',
  };

  static const String releaseAssetPath = 'assets/releases.json';
  static const String releaseNotesPath = 'RELEASE_NOTES_OHOS.md';

  static const Duration _resolveTimeout = Duration(seconds: 10);
  static const Duration _fetchTimeout = Duration(seconds: 15);

  List<ReleaseModel>? _cache;

  /// Loads release history from this project's own GitHub repository.
  ///
  /// Priority:
  /// 1. GitHub Releases API (`YANGYBoom/LivePool`), with the kkgithub API
  ///    mirror raced as a fallback.
  /// 2. `RELEASE_NOTES_OHOS.md` on the repository's default branch, parsed
  ///    into one entry per `## vX.Y.Z（date）` section.
  /// 3. The legacy `assets/releases.json` manifest.
  ///
  /// Each source is only skipped when it is unreachable or empty, so a repo
  /// with no published Releases still shows its Markdown release notes.
  Future<List<ReleaseModel>> load({bool forceRefresh = false}) async {
    if (!forceRefresh && _cache != null) {
      return _cache!;
    }

    final fromGitHubReleases = await _loadGitHubReleases();
    if (fromGitHubReleases.isNotEmpty) {
      _cache = fromGitHubReleases;
      return fromGitHubReleases;
    }

    final fromReleaseNotes = await _loadReleaseNotes();
    if (fromReleaseNotes.isNotEmpty) {
      _cache = fromReleaseNotes;
      return fromReleaseNotes;
    }

    final fromLegacyAsset = await _loadLegacyReleaseAsset();
    _cache = fromLegacyAsset;
    return fromLegacyAsset;
  }

  void clearCache() {
    _cache = null;
  }

  List<String> _releaseNotesSourceUrls() {
    final raw = VersionUtil.mirror.rawUrl(releaseNotesPath);
    final mirrors = VersionUtil.mirror.mirrors(releaseNotesPath);

    final sourceUrls = SettingsService.to.app.useGitHubOriginForUpdates.v
        ? <String>[raw, ...mirrors]
        : <String>[...mirrors, raw];

    final timestamp = DateTime.now().millisecondsSinceEpoch.toString();
    return sourceUrls
        .map((source) {
          final uri = Uri.parse(source);
          return uri.replace(queryParameters: {...uri.queryParameters, 'ts': timestamp}).toString();
        })
        .toList(growable: false);
  }

  Future<List<ReleaseModel>> _loadGitHubReleases() async {
    final owner = VersionUtil.updateOwner;
    final repository = VersionUtil.updateRepository;
    final urls = <String>[
      'https://api.github.com/repos/$owner/$repository/releases?per_page=100',
      'https://api.kkgithub.com/repos/$owner/$repository/releases?per_page=100',
    ];

    try {
      final body = await RaceHttp.fetchText(
        urls,
        timeout: _resolveTimeout,
        headers: {...defaultHeaders, 'Accept': 'application/vnd.github+json'},
      );
      if (body == null || body.trim().isEmpty) {
        return const <ReleaseModel>[];
      }
      return parseGitHubReleases(json.decode(body));
    } catch (e) {
      Log.w('[release-history] GitHub Releases 获取失败: $e');
      return const <ReleaseModel>[];
    }
  }

  Future<List<ReleaseModel>> _loadReleaseNotes() async {
    try {
      final text = await RaceHttp.fetchText(
        _releaseNotesSourceUrls(),
        timeout: _resolveTimeout,
        headers: {...defaultHeaders, 'Accept': 'text/plain,*/*'},
      );
      if (text == null || text.trim().isEmpty) {
        return const <ReleaseModel>[];
      }
      return parseReleaseNotesMarkdown(text);
    } catch (e) {
      Log.w('[release-history] RELEASE_NOTES_OHOS.md 获取失败: $e');
      return const <ReleaseModel>[];
    }
  }

  Future<List<ReleaseModel>> _loadLegacyReleaseAsset() async {
    try {
      final url = await _resolveSourceUrl();
      final response = await HttpClient.instance.getJson(url, header: defaultHeaders).timeout(_fetchTimeout);

      final decoded = response is String ? json.decode(response) : response;
      return parse(decoded);
    } catch (e) {
      Log.w('[release-history] releases.json 获取失败: $e');
      throw StateError('No release history source returned entries');
    }
  }

  Future<String> _resolveSourceUrl() async {
    final raw = VersionUtil.mirror.rawUrl(releaseAssetPath);
    final mirrors = VersionUtil.mirror.mirrors(releaseAssetPath);

    final sourceUrls = SettingsService.to.app.useGitHubOriginForUpdates.v
        ? <String>[raw, ...mirrors]
        : <String>[...mirrors, raw];

    final timestamp = DateTime.now().millisecondsSinceEpoch.toString();
    final urls = sourceUrls
        .map((source) {
          final uri = Uri.parse(source);
          return uri.replace(queryParameters: {...uri.queryParameters, 'ts': timestamp}).toString();
        })
        .toList(growable: false);

    final url = await RaceHttp.findFastestUrl(urls, headers: defaultHeaders).timeout(_resolveTimeout);

    if (url == null) {
      throw StateError('No release history source responded');
    }
    return url;
  }

  List<ReleaseModel> parse(Object? decoded) {
    final rawReleases = switch (decoded) {
      List values => values,
      Map values when values['releases'] is List => values['releases'] as List,
      _ => null,
    };
    if (rawReleases == null) {
      throw const FormatException('Invalid release history payload');
    }

    final releases = <ReleaseModel>[];
    for (final entry in rawReleases) {
      if (entry is! Map) continue;
      final release = ReleaseModel.fromJson(Map<String, dynamic>.from(entry));
      if (release.version.trim().isEmpty) continue;
      releases.add(release);
    }
    _sortNewestFirst(releases);
    return List.unmodifiable(releases);
  }

  Uri? webUri(String rawUrl) => updateDownloadUri(rawUrl);
}

void _sortNewestFirst(List<ReleaseModel> releases) {
  releases.sort((left, right) {
    final byDate = right.date.compareTo(left.date);
    return byDate != 0 ? byDate : compareReleaseVersions(right.version, left.version);
  });
}

String _stripLeadingV(String value) => value.trim().replaceFirst(RegExp(r'^[vV]'), '');

String _releaseDate(Object? value) {
  final raw = (value ?? '').toString().trim();
  if (raw.length >= 10 && RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(raw)) {
    return raw.substring(0, 10);
  }
  return raw;
}

/// Converts the GitHub Releases API payload for this repository into
/// [ReleaseModel] entries. Drafts are skipped; prereleases are kept.
List<ReleaseModel> parseGitHubReleases(Object? decoded) {
  if (decoded is! List) {
    return const <ReleaseModel>[];
  }

  final releases = <ReleaseModel>[];
  for (final entry in decoded) {
    if (entry is! Map) continue;
    final json = Map<String, dynamic>.from(entry);
    if (json['draft'] == true) continue;

    final version = _stripLeadingV((json['tag_name'] ?? json['name'] ?? '').toString());
    if (version.isEmpty) continue;

    final author = json['author'] is Map ? Map<String, dynamic>.from(json['author'] as Map) : <String, dynamic>{};
    final rawAssets = json['assets'];
    final assets = rawAssets is List ? rawAssets : const <dynamic>[];

    final files = <ReleaseFileModel>[];
    for (final asset in assets) {
      if (asset is! Map) continue;
      final file = Map<String, dynamic>.from(asset);
      final url = (file['browser_download_url'] ?? '').toString().trim();
      if (url.isEmpty) continue;
      files.add(
        ReleaseFileModel(
          name: (file['name'] ?? '').toString().trim(),
          size: _formatAssetSize(file['size']),
          downloads: _assetInt(file['download_count']),
          url: url,
        ),
      );
    }

    releases.add(
      ReleaseModel(
        version: version,
        title: (json['name'] ?? '').toString().trim(),
        date: _releaseDate(json['published_at'] ?? json['created_at']),
        github: (json['html_url'] ?? '').toString().trim(),
        author: AuthorModel(
          name: (author['login'] ?? '').toString().trim(),
          avatar: (author['avatar_url'] ?? '').toString().trim(),
          profile: (author['html_url'] ?? '').toString().trim(),
        ),
        changelog: (json['body'] ?? '').toString().trim(),
        files: files,
      ),
    );
  }

  _sortNewestFirst(releases);
  return List.unmodifiable(releases);
}

int _assetInt(Object? value) {
  return switch (value) {
    int number => number,
    num number => number.toInt(),
    String text => int.tryParse(text.trim()) ?? 0,
    _ => 0,
  };
}

String _formatAssetSize(Object? value) {
  if (value is num) {
    return '${(value / (1024 * 1024)).toStringAsFixed(2)}mb';
  }
  return '0.0mb';
}

/// Parses `RELEASE_NOTES_OHOS.md` into one release per second-level heading:
///
/// ```markdown
/// ## v1.2.0（2026-11-30）
/// ...
/// ```
List<ReleaseModel> parseReleaseNotesMarkdown(String markdown) {
  final heading = RegExp(r'^##\s+[vV]?(\d+(?:\.\d+)+)\s*(?:[（(]([^）)]*)[）)])?.*$');
  final datePattern = RegExp(r'\d{4}[-/.]\d{1,2}[-/.]\d{1,2}');

  final releases = <ReleaseModel>[];
  String? currentVersion;
  String currentDate = '';
  final currentLines = <String>[];

  void flush() {
    final version = currentVersion;
    if (version == null) return;
    final changelog = currentLines.join('\n').trim();
    releases.add(
      ReleaseModel(
        version: version,
        title: 'v$version',
        date: currentDate,
        github: '${VersionUtil.projectUrl}/blob/main/RELEASE_NOTES_OHOS.md',
        author: AuthorModel(name: '', avatar: '', profile: ''),
        changelog: changelog,
        files: const <ReleaseFileModel>[],
      ),
    );
  }

  for (final line in markdown.split(RegExp(r'\r\n|\n|\r'))) {
    final match = heading.firstMatch(line);
    if (match != null) {
      flush();
      currentVersion = match.group(1);
      final rawDate = (match.group(2) ?? '').trim();
      final dateMatch = datePattern.firstMatch(rawDate);
      currentDate = dateMatch?.group(0) ?? rawDate;
      currentLines.clear();
      continue;
    }
    if (currentVersion != null) {
      currentLines.add(line);
    }
  }
  flush();

  _sortNewestFirst(releases);
  return List.unmodifiable(releases);
}

/// Numeric comparison of dotted versions, so 3.2.10 sorts after 3.2.9 when two
/// releases share a date. Non-numeric parts fall back to text order.
int compareReleaseVersions(String left, String right) {
  List<String> parts(String value) => value.trim().replaceFirst(RegExp(r'^[vV]'), '').split(RegExp(r'[.+-]'));
  final a = parts(left);
  final b = parts(right);
  for (var i = 0; i < a.length || i < b.length; i++) {
    final x = i < a.length ? a[i] : '0';
    final y = i < b.length ? b[i] : '0';
    final nx = int.tryParse(x);
    final ny = int.tryParse(y);
    final byPart = nx != null && ny != null ? nx.compareTo(ny) : x.compareTo(y);
    if (byPart != 0) return byPart;
  }
  return 0;
}
