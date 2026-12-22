import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:livepool/core/release/github_mirror.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/domain/area_cover_pack.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_builtin_pack.dart';
import 'package:livepool/get/get.dart';

/// 封面风格仓库：内置风格 + 在线公开清单，支持在线刷新与即时切换。
///
/// 在线清单与封面只接受带明确开放许可与署名的素材；解析失败的风格会被跳过，
/// 网络失败时保留上次缓存与内置风格，不影响已有封面映射。
class AreaCoverPackStore {
  AreaCoverPackStore._({
    String? manifestUrl,
    Future<String> Function(String url)? fetcher,
    this._loadBundledAsset = true,
    this._autoRefresh = true,
  }) : _manifestUrlOverride = manifestUrl,
       _fetcher = fetcher ?? _fetchText {
    _packs = <AreaCoverPack>[builtinAreaCoverPack].obs;
    _activePackId = builtinAreaCoverPackId.obs;
    _ensureLocalLoaded();
  }

  static final AreaCoverPackStore instance = AreaCoverPackStore._();

  /// 测试入口：可指定清单地址、注入抓取函数，并关闭内置资产/自动联网。
  factory AreaCoverPackStore.forTest({
    String? manifestUrl,
    Future<String> Function(String url)? fetcher,
    bool loadBundledAsset = false,
    bool autoRefresh = false,
  }) {
    return AreaCoverPackStore._(
      manifestUrl: manifestUrl,
      fetcher: fetcher,
      loadBundledAsset: loadBundledAsset,
      autoRefresh: autoRefresh,
    );
  }

  static const String assetPath = 'assets/cover_packs/manifest.json';
  static const String _manifestPath = 'assets/cover_packs/manifest.json';
  static const String _owner = 'YANGYBoom';
  static const String _repo = 'LivePool';
  static const String _branch = 'main';

  static const String _activeKey = 'area_cover_pack_active_id';
  static const String _cacheKey = 'area_cover_pack_manifest_cache';
  static const String _updatedAtKey = 'area_cover_pack_manifest_updated_at';

  static const Duration _requestTimeout = Duration(seconds: 8);

  final String? _manifestUrlOverride;
  final Future<String> Function(String url) _fetcher;
  final bool _loadBundledAsset;
  bool _autoRefresh;

  late final RxList<AreaCoverPack> _packs;
  late final RxString _activePackId;
  final RxBool _refreshing = false.obs;
  final RxString _lastError = ''.obs;
  final RxInt _updatedAt = 0.obs;
  final RxInt _revision = 0.obs;

  bool _localLoaded = false;
  bool _bundledLoaded = false;

  /// 当前可用的全部风格（内置始终在第一位）。
  List<AreaCoverPack> get packs {
    _revision.value;
    return _packs;
  }

  String get activePackId {
    _revision.value;
    return _activePackId.value;
  }

  bool get refreshing => _refreshing.value;

  String get lastError => _lastError.value;

  DateTime? get lastUpdated {
    final int ts = _updatedAt.value;
    return ts > 0 ? DateTime.fromMillisecondsSinceEpoch(ts) : null;
  }

  bool get hasBundledSeed => _bundledLoaded;

  AreaCoverPack get activePack {
    _revision.value;
    final String id = _activePackId.value;
    for (final AreaCoverPack pack in _packs) {
      if (pack.id == id) return pack;
    }
    return builtinAreaCoverPack;
  }

  String matchActive(String? areaName) => activePack.match(areaName);

  List<AreaCoverEntry> get activePreviewEntries => activePack.previewEntries;

  void _ensureLocalLoaded() {
    if (_localLoaded) return;
    _localLoaded = true;
    try {
      final String? id = HivePrefUtil.getString(_activeKey);
      if (id != null && id.trim().isNotEmpty) _activePackId.value = id.trim();
    } catch (_) {
      // 存储尚未初始化时保持默认内置风格。
    }
    try {
      final int? ts = HivePrefUtil.getInt(_updatedAtKey);
      if (ts != null && ts > 0) _updatedAt.value = ts;
    } catch (_) {}
    try {
      final String? cached = HivePrefUtil.getString(_cacheKey);
      if (cached != null && cached.isNotEmpty) {
        _applyManifestRaw(cached, persist: false);
      }
    } catch (_) {
      // 缓存损坏时忽略，继续使用内置风格。
    }
  }

  /// 启动预热或页面进入时调用：加载缓存与内置清单，并在需要时后台刷新一次在线清单。
  /// 应用启动阶段传 `checkOnline: false`，只预热本地内容，避免启动即联网。
  Future<void> bootstrap({bool checkOnline = true}) async {
    _ensureLocalLoaded();
    if (_loadBundledAsset && !_bundledLoaded) {
      _bundledLoaded = true;
      try {
        final String raw = await rootBundle.loadString(assetPath);
        if (raw.trim().isNotEmpty) _applyManifestRaw(raw, persist: false);
      } catch (_) {
        // 缺少内置清单不影响内置风格。
      }
    }
    if (checkOnline && _autoRefresh) {
      _autoRefresh = false;
      await refreshOnline(silent: true);
    }
  }

  /// 在线刷新公开清单。失败时保留已有风格并返回 false。
  Future<bool> refreshOnline({bool silent = false}) async {
    if (_refreshing.value) return false;
    _refreshing.value = true;
    if (!silent) _lastError.value = '';
    try {
      Object? lastFailure;
      for (final String url in _candidateUrls()) {
        try {
          final String raw = await _fetcher(url).timeout(_requestTimeout);
          if (raw.trim().isEmpty) throw const FormatException('empty manifest');
          _applyManifestRaw(raw, persist: true);
          _lastError.value = '';
          return true;
        } on Object catch (error) {
          lastFailure = error;
        }
      }
      throw lastFailure ?? StateError('no manifest source available');
    } on Object catch (error) {
      if (!silent) _lastError.value = error.toString();
      return false;
    } finally {
      _refreshing.value = false;
    }
  }

  List<String> _candidateUrls() {
    final String? override = _manifestUrlOverride;
    if (override != null) return <String>[override];
    final GitHubMirror mirror = GitHubMirror(owner: _owner, repo: _repo, branch: _branch);
    final String raw = mirror.rawUrl(_manifestPath);
    return <String>[raw, 'https://gh-proxy.com/$raw', 'https://cdn.gh-proxy.org/$raw', mirror.jsdelivr(_manifestPath)];
  }

  void _applyManifestRaw(String raw, {required bool persist}) {
    if (raw.length > AreaCoverPack.maxManifestChars) {
      throw const FormatException('manifest too large');
    }
    final List<AreaCoverPack> remote = AreaCoverPack.parseManifest(raw, reservedIds: <String>{builtinAreaCoverPackId});
    if (remote.isEmpty) throw const FormatException('no valid packs');
    _applyRemotePacks(remote, raw: raw, persist: persist);
  }

  void _applyRemotePacks(List<AreaCoverPack> remote, {required String raw, required bool persist}) {
    _packs.assignAll(<AreaCoverPack>[builtinAreaCoverPack, ...remote]);
    final bool activeExists = _packs.any((AreaCoverPack pack) => pack.id == _activePackId.value);
    if (!activeExists) _activePackId.value = builtinAreaCoverPackId;
    _revision.value++;
    if (!persist) return;
    final int now = DateTime.now().millisecondsSinceEpoch;
    _updatedAt.value = now;
    try {
      HivePrefUtil.setString(_cacheKey, raw);
      HivePrefUtil.setInt(_updatedAtKey, now);
      if (!activeExists) HivePrefUtil.setString(_activeKey, builtinAreaCoverPackId);
    } catch (_) {
      // 持久化失败只影响下次启动，不影响本次运行。
    }
  }

  /// 切换当前风格并持久化；切换后分区卡片会随可观察状态即时重绘。
  Future<bool> selectPack(String id) async {
    _ensureLocalLoaded();
    final bool exists = _packs.any((AreaCoverPack pack) => pack.id == id);
    if (!exists) return false;
    if (_activePackId.value != id) {
      _activePackId.value = id;
      _revision.value++;
    }
    try {
      await HivePrefUtil.setString(_activeKey, id);
    } catch (_) {}
    return true;
  }

  /// 备份恢复用：用传入的清单缓存与当前风格快照刷新运行时状态。
  ///
  /// 持久化键由备份导入方批量写入，本方法只负责让页面立即看到恢复后的风格。
  void restoreFromBackup({required String activeId, required String manifest, required int updatedAt}) {
    _ensureLocalLoaded();
    if (manifest.trim().isEmpty) {
      _packs.assignAll(<AreaCoverPack>[builtinAreaCoverPack]);
    } else {
      try {
        _applyManifestRaw(manifest, persist: false);
      } on Object {
        _packs.assignAll(<AreaCoverPack>[builtinAreaCoverPack]);
      }
    }
    final String wanted = activeId.trim();
    _activePackId.value = wanted.isEmpty ? builtinAreaCoverPackId : wanted;
    final bool exists = _packs.any((AreaCoverPack pack) => pack.id == _activePackId.value);
    if (!exists) _activePackId.value = builtinAreaCoverPackId;
    _updatedAt.value = updatedAt > 0 ? updatedAt : 0;
    _revision.value++;
  }

  static Future<String> _fetchText(String url) async {
    final http.Response response = await http.get(
      Uri.parse(url),
      headers: const <String, String>{
        'Accept': 'application/json',
        'User-Agent': 'LivePool/1.0 (+https://github.com/$_owner/$_repo)',
      },
    );
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode}');
    }
    if (response.bodyBytes.length > AreaCoverPack.maxManifestChars) {
      throw const FormatException('manifest too large');
    }
    return utf8.decode(response.bodyBytes);
  }
}

class HttpException implements Exception {
  const HttpException(this.message);

  final String message;

  @override
  String toString() => 'HttpException: $message';
}
