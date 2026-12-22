import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:livepool/core/models/live_area.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';

/// 「我的 → 直播平台分区管理」里手动隐藏的分区。
///
/// 键是平台 id（`douyu` / `angel_stripchat` …），值是 [LiveArea.identityKey]
/// 的字符串列表：带上平台和命名空间，插件平台的同名分区不会互相误伤。
/// 分区页拉完目录后按这份列表过滤，管理页读写的也是同一份数据。
///
/// 另外记录「整个平台已关闭所有分区」的标记和之后手动打开的白名单：
/// 平台目录会变（虎牙等接口不同请求返回的分区 ID 会有增减），如果只按当时
/// 抓到的 ID 列表隐藏，后面新冒出来的分区就不在隐藏列表里，会莫名其妙重新
/// 显示出来。有标记时，任何新出现的分区默认算隐藏，只有用户亲手打开过的
/// 才放行。
///
/// 全局不变量：**隐藏列表只增不减**。只有用户明确「打开某个分区」或点
/// 「打开所有」才会移除记录；目录刷新（[reconcile]）和「关闭所有」
/// （[hideAll]）都不会抹掉已有记录。管理页和分区页各自拉目录，两次结果
/// 可能不一致，任何一次用目录整体覆盖隐藏列表，都会让用户手动关掉的分区
/// 悄悄回到分区页。
class AreaVisibilityStore {
  AreaVisibilityStore._();

  static final AreaVisibilityStore instance = AreaVisibilityStore._();

  static const String _prefix = 'hidden_areas_';
  static const String _hideAllPrefix = 'hidden_all_';
  static const String _allowedPrefix = 'allowed_areas_';

  /// 任何一次显隐变更都会 +1：分区页监听它重新拉取分类，
  /// 管理页改完返回时不用用户手动刷新。
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  String _storageKey(String platformId) => '$_prefix${platformId.trim().toLowerCase()}';

  String _hideAllKey(String platformId) => '$_hideAllPrefix${platformId.trim().toLowerCase()}';

  String _allowedKey(String platformId) => '$_allowedPrefix${platformId.trim().toLowerCase()}';

  bool _hideAllEnabled(String platformId) => HivePrefUtil.getBool(_hideAllKey(platformId)) ?? false;

  Set<String> _allowedFor(String platformId) {
    final List<String>? stored = HivePrefUtil.getStringList(_allowedKey(platformId));
    if (stored == null || stored.isEmpty) return <String>{};
    return stored.where((String key) => key.trim().isNotEmpty).toSet();
  }

  Set<String> hiddenFor(String platformId) {
    final String id = platformId.trim().toLowerCase();
    if (id.isEmpty) return <String>{};
    final List<String>? stored = HivePrefUtil.getStringList(_storageKey(id));
    if (stored == null || stored.isEmpty) return <String>{};
    return stored.where((String key) => key.trim().isNotEmpty).toSet();
  }

  bool isVisible(String platformId, LiveArea area) {
    final String? key = area.identityKey;
    if (key == null) return true;
    return !hiddenFor(platformId).contains(key);
  }

  /// 平台是否已通过「关闭所有分区」进入整体隐藏状态。
  bool hasHideAllMarker(String platformId) => _hideAllEnabled(platformId);

  /// 平台的所有分区当前是否都不可见。
  ///
  /// 房间列表（推荐、热门等）拿不到分区 id，无法逐条判断；但只要整个平台
  /// 的分区都被关掉了，就按平台隐藏处理，别再从别的入口把这批房间露出来。
  bool isPlatformAreasAllHidden(String platformId) {
    final String id = platformId.trim().toLowerCase();
    if (id.isEmpty) return false;
    if (_hideAllEnabled(id)) return _allowedFor(id).isEmpty;
    return false;
  }

  Future<void> setHidden(String platformId, String key, {required bool hidden}) async {
    final String id = platformId.trim().toLowerCase();
    if (id.isEmpty) return;
    final Set<String> keys = hiddenFor(id);
    final bool changed = hidden ? keys.add(key) : keys.remove(key);
    // 「关闭所有」之后用户手动打开/关闭的分区要记进白名单：下次目录刷新时
    // 即使分区 ID 发生变化，也只有白名单里的分区保持可见。
    final bool hideAll = _hideAllEnabled(id);
    final Set<String> allowed = hideAll ? _allowedFor(id) : <String>{};
    final bool allowedChanged = hideAll && (hidden ? allowed.remove(key) : allowed.add(key));
    if (!changed && !allowedChanged) return;
    if (allowedChanged) {
      await HivePrefUtil.setStringList(_allowedKey(id), allowed.toList()..sort());
    }
    if (changed) {
      await HivePrefUtil.setStringList(_storageKey(id), keys.toList()..sort());
    }
    revision.value += 1;
  }

  /// 恢复某个平台的全部分区。
  Future<void> showAll(String platformId) async {
    final String id = platformId.trim().toLowerCase();
    if (id.isEmpty) return;
    final bool hadState = hiddenFor(id).isNotEmpty || _hideAllEnabled(id) || _allowedFor(id).isNotEmpty;
    if (!hadState) return;
    await HivePrefUtil.setBool(_hideAllKey(id), false);
    await HivePrefUtil.setStringList(_allowedKey(id), const <String>[]);
    await HivePrefUtil.setStringList(_storageKey(id), const <String>[]);
    revision.value += 1;
  }

  /// 一次性隐藏某个平台给定的全部分区（用于「全部关闭」）。
  ///
  /// 只增不减：已经隐藏的分区不会因为这次拿到的目录不全而被放出来。用户想
  /// 全部恢复走 [showAll]。
  Future<void> hideAll(String platformId, Iterable<String> keys) async {
    final String id = platformId.trim().toLowerCase();
    if (id.isEmpty) return;
    final Set<String> incoming = keys.map((String key) => key.trim()).where((String key) => key.isNotEmpty).toSet();
    if (incoming.isEmpty) return;
    final Set<String> current = hiddenFor(id);
    final Set<String> allowed = _allowedFor(id);
    // 白名单里的分区是用户手动打开过的，「全部关闭」要一并关掉。
    final Set<String> next = <String>{...current, ...incoming, ...allowed};
    if (_hideAllEnabled(id) && allowed.isEmpty && current.length == next.length) return;
    await HivePrefUtil.setBool(_hideAllKey(id), true);
    await HivePrefUtil.setStringList(_allowedKey(id), const <String>[]);
    await HivePrefUtil.setStringList(_storageKey(id), next.toList()..sort());
    revision.value += 1;
  }

  /// 一次性恢复所有给定平台的全部分区显示（用于「全部打开」）。
  Future<void> showAllPlatforms(Iterable<String> platformIds) async {
    bool changed = false;
    for (final String platformId in platformIds) {
      final String id = platformId.trim().toLowerCase();
      if (id.isEmpty) continue;
      if (hiddenFor(id).isEmpty && !_hideAllEnabled(id) && _allowedFor(id).isEmpty) continue;
      await HivePrefUtil.setBool(_hideAllKey(id), false);
      await HivePrefUtil.setStringList(_allowedKey(id), const <String>[]);
      await HivePrefUtil.setStringList(_storageKey(id), const <String>[]);
      changed = true;
    }
    if (changed) revision.value += 1;
  }

  /// 目录加载后校准隐藏列表：平台处于「关闭所有」状态时，把当前目录里
  /// 不在白名单中的分区补进隐藏列表，新出现的分区也会被自动隐藏。
  ///
  /// 只增不减：管理页和分区页各自拉目录，两次结果不一定一样（插件平台会
  /// 复查目录、空分区会被剔除、网络抖动也会少返回几个）。如果这里拿当前目录
  /// 整体覆盖隐藏列表，用户在管理页手动关掉的分区会因为某次目录缺项而丢掉
  /// 隐藏标记，下次目录补回来时它就又出现在分区页了 —— 这正是「分区管理里关
  /// 掉的分区，分区页还能看到」的成因。
  ///
  /// 因此这里只补进新分区，已有隐藏记录一律保留，只有白名单里的分区才放行。
  ///
  /// 不递增 [revision]：这个方法本身就在刷新目录的流程里调用，递增会导致
  /// 分区页刷新死循环。
  Future<void> reconcile(String platformId, Iterable<String> allKeys) async {
    final String id = platformId.trim().toLowerCase();
    if (id.isEmpty || !_hideAllEnabled(id)) return;
    final Set<String> keys = allKeys.map((String key) => key.trim()).where((String key) => key.isNotEmpty).toSet();
    if (keys.isEmpty) return;
    final Set<String> current = hiddenFor(id);
    final Set<String> next = <String>{...current, ...keys}..removeAll(_allowedFor(id));
    if (current.length == next.length && current.containsAll(next)) return;
    await HivePrefUtil.setStringList(_storageKey(id), next.toList()..sort());
  }

  /// 导出备份用的完整分区显隐状态，包含各平台的隐藏列表、整体隐藏标记与白名单。
  Map<String, dynamic> exportState() {
    final Map<String, List<String>> hiddenAreas = <String, List<String>>{};
    final Map<String, bool> hiddenAll = <String, bool>{};
    final Map<String, List<String>> allowedAreas = <String, List<String>>{};
    for (final String id in _knownPlatformIds()) {
      final Set<String> hidden = hiddenFor(id);
      if (hidden.isNotEmpty) hiddenAreas[id] = hidden.toList()..sort();
      if (_hideAllEnabled(id)) hiddenAll[id] = true;
      final Set<String> allowed = _allowedFor(id);
      if (allowed.isNotEmpty) allowedAreas[id] = allowed.toList()..sort();
    }
    return <String, dynamic>{'hiddenAreas': hiddenAreas, 'hiddenAll': hiddenAll, 'allowedAreas': allowedAreas};
  }

  static void validateState(Object? raw) {
    _parseState(raw);
  }

  static Map<String, _AreaVisibilityState> _parseState(Object? raw) {
    if (raw is! Map || raw.keys.any((Object? key) => key is! String)) {
      throw const FormatException('Invalid backup section: areaVisibility');
    }
    final Map<String, Set<String>> hiddenAreas = _parseKeyLists(raw['hiddenAreas'], 'hiddenAreas');
    final Map<String, bool> hiddenAll = _parseKeyBools(raw['hiddenAll'], 'hiddenAll');
    final Map<String, Set<String>> allowedAreas = _parseKeyLists(raw['allowedAreas'], 'allowedAreas');
    final Set<String> ids = <String>{...hiddenAreas.keys, ...hiddenAll.keys, ...allowedAreas.keys};
    return <String, _AreaVisibilityState>{
      for (final String id in ids)
        id: _AreaVisibilityState(
          hidden: hiddenAreas[id] ?? const <String>{},
          hideAll: hiddenAll[id] ?? false,
          allowed: allowedAreas[id] ?? const <String>{},
        ),
    };
  }

  static Map<String, Set<String>> _parseKeyLists(Object? raw, String field) {
    if (raw == null) return <String, Set<String>>{};
    if (raw is! Map || raw.keys.any((Object? key) => key is! String)) {
      throw FormatException('Invalid backup field: $field');
    }
    final Map<String, Set<String>> result = <String, Set<String>>{};
    for (final MapEntry<dynamic, dynamic> entry in raw.entries) {
      final String id = _normalizePlatformId(entry.key as String);
      final Object? values = entry.value;
      if (id.isEmpty || values is! List || values.any((Object? item) => item is! String)) {
        throw FormatException('Invalid backup field: $field');
      }
      final Set<String> keys = result.putIfAbsent(id, () => <String>{});
      for (final String item in values.cast<String>()) {
        final String key = item.trim();
        if (key.isNotEmpty) keys.add(key);
      }
    }
    return result;
  }

  static Map<String, bool> _parseKeyBools(Object? raw, String field) {
    if (raw == null) return <String, bool>{};
    if (raw is! Map || raw.keys.any((Object? key) => key is! String)) {
      throw FormatException('Invalid backup field: $field');
    }
    final Map<String, bool> result = <String, bool>{};
    for (final MapEntry<dynamic, dynamic> entry in raw.entries) {
      final String id = _normalizePlatformId(entry.key as String);
      final Object? value = entry.value;
      if (id.isEmpty || value is! bool) {
        throw FormatException('Invalid backup field: $field');
      }
      result[id] = value;
    }
    return result;
  }

  /// 用备份中的状态覆盖本机全部分区显隐记录。
  ///
  /// 写入沿用「空列表 / false 等于未设置」的语义，因此恢复后不会残留旧平台的隐藏记录。
  void importState(Object? raw) {
    final Map<String, _AreaVisibilityState> incoming = _parseState(raw);
    final Set<String> ids = <String>{..._knownPlatformIds(), ...incoming.keys};
    final Map<String, dynamic> updates = <String, dynamic>{};
    for (final String id in ids) {
      final _AreaVisibilityState state = incoming[id] ?? const _AreaVisibilityState.empty();
      updates[_storageKey(id)] = state.hidden.toList()..sort();
      updates[_hideAllKey(id)] = state.hideAll;
      updates[_allowedKey(id)] = state.allowed.toList()..sort();
    }
    if (updates.isNotEmpty) unawaited(HivePrefUtil.setPrefs(updates));
    revision.value += 1;
  }

  Set<String> _knownPlatformIds() {
    final Set<String> ids = <String>{};
    void collect(String prefix) {
      for (final String key in HivePrefUtil.keysWithPrefix(prefix)) {
        final String id = _normalizePlatformId(key.substring(prefix.length));
        if (id.isNotEmpty) ids.add(id);
      }
    }

    collect(_prefix);
    collect(_hideAllPrefix);
    collect(_allowedPrefix);
    return ids;
  }

  static String _normalizePlatformId(String raw) => raw.trim().toLowerCase();
}

class _AreaVisibilityState {
  const _AreaVisibilityState({required this.hidden, required this.hideAll, required this.allowed});

  const _AreaVisibilityState.empty() : hidden = const <String>{}, hideAll = false, allowed = const <String>{};

  final Set<String> hidden;
  final bool hideAll;
  final Set<String> allowed;
}
