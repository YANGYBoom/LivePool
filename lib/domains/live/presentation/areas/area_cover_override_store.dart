import 'dart:async';

import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/get/get.dart';

/// 平台级的「板块封面一键替换」偏好。
///
/// 开启后该平台的分区板块统一使用精选合集里的封面，关闭则回到平台自带封面。
/// 偏好按平台 id 持久化，[platforms] 是响应式的，卡片读取它会随开关即时重绘。
class AreaCoverOverrideStore {
  AreaCoverOverrideStore._();

  static final AreaCoverOverrideStore instance = AreaCoverOverrideStore._();

  static const String _prefsKey = 'area_cover_curated_platforms';

  /// 是否已经保存过偏好。区分「首次安装走默认平台」与「用户明确关掉全部」。
  static const String _savedKey = 'area_cover_curated_saved';

  /// 首次安装（还没有保存过偏好）时默认套用精选封面的平台。
  ///
  /// 小心心直播的粉色 3D 板块封面风格过于统一，先用斗鱼 / SOOP 的官方分类图
  /// 替换；插件 id 可能带后缀，所以再按 [_defaultPlatformTokens] 兜一层。
  static const List<String> _defaultPlatformIds = <String>['angel_xiaoxinxin'];
  static const List<String> _defaultPlatformTokens = <String>['xiaoxinxin', 'xiaoxin'];

  bool _loaded = false;
  bool _hasSavedPrefs = false;

  /// 已开启一键替换的平台（小写 id）。
  final RxSet<String> platforms = RxSet<String>(<String>{});

  void _ensureLoaded() {
    if (_loaded) return;
    _loaded = true;
    List<String>? saved;
    bool? savedFlag;
    try {
      saved = HivePrefUtil.getStringList(_prefsKey);
      savedFlag = HivePrefUtil.getBool(_savedKey);
    } catch (_) {
      // 测试或存储尚未初始化时退回默认值。
    }
    if (saved != null && (savedFlag ?? true)) {
      _hasSavedPrefs = true;
      platforms.assignAll(_normalizeAll(saved));
    } else {
      _hasSavedPrefs = false;
      platforms.assignAll(_defaultPlatformIds);
    }
  }

  static Iterable<String> _normalizeAll(Iterable<String> ids) {
    return ids.map((String id) => id.trim().toLowerCase()).where((String id) => id.isNotEmpty);
  }

  static bool _matchesDefault(String id) {
    return _defaultPlatformTokens.any(id.contains);
  }

  /// 该平台是否走精选合集封面。
  bool prefersCurated(String? platform) {
    final String id = platform?.trim().toLowerCase() ?? '';
    if (id.isEmpty) return false;
    _ensureLoaded();
    if (platforms.contains(id)) return true;
    // 还没有保存过偏好时，小心心直播默认替换。
    return !_hasSavedPrefs && _matchesDefault(id);
  }

  Future<void> setPreferred(String platform, bool enabled) async {
    final String id = platform.trim().toLowerCase();
    if (id.isEmpty) return;
    _ensureLoaded();
    if (enabled) {
      platforms.add(id);
    } else {
      platforms.remove(id);
    }
    _hasSavedPrefs = true;
    final List<String> sorted = platforms.toSet().toList()..sort();
    await HivePrefUtil.setPrefs(<String, dynamic>{_prefsKey: sorted, _savedKey: true});
  }

  Future<bool> toggle(String platform) async {
    final bool next = !prefersCurated(platform);
    await setPreferred(platform, next);
    return next;
  }

  Map<String, dynamic> exportState() {
    _ensureLoaded();
    final List<String> sorted = platforms.toSet().toList()..sort();
    return <String, dynamic>{'platforms': sorted, 'saved': _hasSavedPrefs};
  }

  static void validateState(Object? raw) {
    parseState(raw);
  }

  static Map<String, dynamic> parseState(Object? raw) {
    if (raw is! Map || raw.keys.any((Object? key) => key is! String)) {
      throw const FormatException('Invalid backup section: areaCoverMapping');
    }
    final Object? platformsRaw = raw['platforms'];
    final Object? savedRaw = raw['saved'];
    if (platformsRaw is! List || platformsRaw.any((Object? item) => item is! String)) {
      throw const FormatException('Invalid backup field: platforms');
    }
    if (savedRaw != null && savedRaw is! bool) {
      throw const FormatException('Invalid backup field: saved');
    }
    final Set<String> ids = _normalizeAll(platformsRaw.cast<String>()).toSet();
    final List<String> sorted = ids.toList()..sort();
    return <String, dynamic>{'platforms': sorted, 'saved': savedRaw as bool? ?? true};
  }

  /// 用备份恢复平台的一键替换偏好；「从未设置」会还原为默认平台。
  void importState(Object? raw) {
    final Map<String, dynamic> parsed = parseState(raw);
    final bool saved = parsed['saved'] as bool;
    final List<String> stored = saved ? parsed['platforms'] as List<String> : const <String>[];
    _loaded = true;
    _hasSavedPrefs = saved;
    platforms.assignAll(saved ? stored : _defaultPlatformIds);
    unawaited(HivePrefUtil.setPrefs(<String, dynamic>{_prefsKey: stored, _savedKey: saved}));
  }
}
