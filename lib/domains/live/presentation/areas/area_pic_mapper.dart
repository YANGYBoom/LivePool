import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:livepool/domains/live/presentation/areas/area_cover_override_store.dart';
import 'package:livepool/domains/live/domain/area_cover_pack.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_pack_store.dart';
import 'package:livepool/domains/live/presentation/areas/category_artwork.dart';
import 'package:livepool/core/models/live_category.dart';
import 'package:string_similarity/string_similarity.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';

class AreaPicMapper {
  static final Map<String, String> _picMap = {};
  static bool _isLoaded = false;

  /// 平台没有给分类封面时的兜底封面：用该分类第一个直播间的封面。
  ///
  /// 键是 `平台id:分类id`。这份映射会落盘（[autoCoverPrefKey]）：插件平台的
  /// 分区大多没有 icon，每张卡片都要问一次插件才能拿到封面，重启后全部重来
  /// 就是「每次进 App 都在重新加载分区图标」。写盘用 2 秒去抖，滚动时不会每张
  /// 图都落一次盘。
  static final Map<String, String> _autoCovers = {};
  static const String autoCoverPrefKey = 'cached_auto_area_covers';
  static const int _autoCoverLimit = 1500;
  static bool _autoCoversLoaded = false;
  static Timer? _autoCoverFlushTimer;

  static void _ensureAutoCoversLoaded() {
    if (_autoCoversLoaded) return;
    String? raw;
    try {
      raw = HivePrefUtil.getString(autoCoverPrefKey);
    } catch (_) {
      // Hive 还没初始化（启动早期）：保持未加载，下一次调用再试。
      return;
    }
    _autoCoversLoaded = true;
    if (raw == null || raw.isEmpty) return;
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      decoded.forEach((Object? key, Object? value) {
        final String cacheKey = '${key ?? ''}'.trim();
        final String url = '${value ?? ''}'.trim();
        if (cacheKey.isNotEmpty && url.isNotEmpty) _autoCovers[cacheKey] = url;
      });
    } catch (_) {
      // 旧格式/损坏的缓存不影响启动，重新攒一份就好。
    }
  }

  static String? getAutoCover(String? platform, String? areaId) {
    if (platform == null || areaId == null || platform.isEmpty || areaId.isEmpty) return null;
    _ensureAutoCoversLoaded();
    return _autoCovers['$platform:$areaId'];
  }

  static void setAutoCover(String? platform, String? areaId, String cover) {
    if (platform == null || areaId == null || platform.isEmpty || areaId.isEmpty || cover.isEmpty) return;
    _ensureAutoCoversLoaded();
    final String key = '$platform:$areaId';
    if (_autoCovers[key] == cover) return;
    _autoCovers[key] = cover;
    _trimAutoCovers();
    _scheduleAutoCoverFlush();
  }

  /// 超过上限时丢掉最早写入的一批（Dart Map 保持插入顺序），避免无限增长。
  static void _trimAutoCovers() {
    final int overflow = _autoCovers.length - _autoCoverLimit;
    if (overflow <= 0) return;
    for (final String key in _autoCovers.keys.take(overflow).toList(growable: false)) {
      _autoCovers.remove(key);
    }
  }

  static void _scheduleAutoCoverFlush() {
    _autoCoverFlushTimer?.cancel();
    _autoCoverFlushTimer = Timer(const Duration(seconds: 2), () {
      _autoCoverFlushTimer = null;
      unawaited(flushAutoCovers());
    });
  }

  /// 把兜底封面写进本地设置；退出前/测试里可以直接 await。
  static Future<void> flushAutoCovers() async {
    _autoCoverFlushTimer?.cancel();
    _autoCoverFlushTimer = null;
    if (!_autoCoversLoaded) return;
    try {
      await HivePrefUtil.setString(autoCoverPrefKey, jsonEncode(_autoCovers));
    } catch (_) {
      // 写盘失败只影响下次启动的首次展示，不打断页面。
    }
  }

  /// 测试用：清空内存与落盘状态，模拟一次冷启动。
  @visibleForTesting
  static void resetAutoCoversForTesting() {
    _autoCoverFlushTimer?.cancel();
    _autoCoverFlushTimer = null;
    _autoCovers.clear();
    _autoCoversLoaded = false;
  }

  /// 按板块名从当前启用的封面风格里挑封面。匹配不到返回空串。
  static String matchCurated(String? areaName) => AreaCoverPackStore.instance.matchActive(areaName);

  /// 当前封面风格的预览清单，供「映射合集」页面展示。
  static List<AreaCoverEntry> get curatedCollections => AreaCoverPackStore.instance.activePreviewEntries;

  /// 板块最终展示的封面。
  ///
  /// 平台开启了「一键替换」时优先用精选合集；否则沿用平台原图，
  /// 平台没给图再回落到历史缓存 / 相似度匹配。
  static String resolveCover({String? platform, String? areaName, String? areaPic}) {
    if (AreaCoverOverrideStore.instance.prefersCurated(platform)) {
      final String curated = matchCurated(areaName);
      if (curated.isNotEmpty) return curated;
    }
    final String raw = (areaPic ?? '').trim();
    if (raw.isNotEmpty) return raw;
    return getPic(areaName);
  }

  static final Map<String, String> _hardcodedAliases = {
    '射击游戏': '穿越火线',
    'fps': '穿越火线',
    'cs2': '穿越火线',
    'csgo': '穿越火线',
    'cf': '穿越火线',

    '网游竞技': '英雄联盟',
    '竞技游戏': '英雄联盟',
    'moba': '英雄联盟',
    'dota2': '英雄联盟',

    '休闲益智': '互动组队',
    '文化': '成年教育',

    '娱乐生活': '户外',
    '交友娱乐': '户外',
    '吃喝玩乐': '户外',

    '角色扮演': '原神',
    'rpg': '原神',
    'mmo': '原神',

    '策略卡牌': '金铲铲之战',
    '棋牌策略': '金铲铲之战',
  };

  static void _ensureLoaded() {
    if (_isLoaded) return;
    try {
      final String? jsonStr = HivePrefUtil.getString('cached_area_pics');
      if (jsonStr != null && jsonStr.isNotEmpty) {
        final Map<String, dynamic> decoded = jsonDecode(jsonStr);
        decoded.forEach((key, value) {
          final picture = value.toString();
          if (!isCategoryIconSprite(picture)) _picMap[key] = picture;
        });
      }
    } catch (_) {}
    _isLoaded = true;
  }

  static void updateAreaListMaps(List<LiveCategory> categories) {
    _ensureLoaded();
    bool hasChanged = false;
    for (var cat in categories) {
      if (cat.children.isNotEmpty) {
        for (var area in cat.children) {
          if (isCategoryIconSprite(area.areaPic)) continue;
          if (area.areaName != null && area.areaPic != null && area.areaPic!.isNotEmpty) {
            if (_picMap[area.areaName!] != area.areaPic!) {
              _picMap[area.areaName!] = area.areaPic!;
              hasChanged = true;
            }
          }
        }
      }
    }
    if (hasChanged) {
      HivePrefUtil.setString('cached_area_pics', jsonEncode(_picMap));
    }
  }

  static String getPic(String? areaName) {
    if (areaName == null || areaName.isEmpty) return '';
    _ensureLoaded();

    final cleanLowerName = areaName.trim().toLowerCase();

    // 精选映射优先：让同类板块在各平台看起来一致。
    final curated = matchCurated(cleanLowerName);
    if (curated.isNotEmpty) return curated;

    for (final cachedKey in _picMap.keys) {
      if (cachedKey.trim().toLowerCase() == cleanLowerName) {
        return _picMap[cachedKey]!;
      }
    }

    if (_hardcodedAliases.containsKey(cleanLowerName)) {
      final standardLowerName = _hardcodedAliases[cleanLowerName]!.trim().toLowerCase();
      for (final cachedKey in _picMap.keys) {
        if (cachedKey.trim().toLowerCase() == standardLowerName) {
          return _picMap[cachedKey]!;
        }
      }
    }

    for (final cachedKey in _picMap.keys) {
      final cachedLowerKey = cachedKey.trim().toLowerCase();
      if (cleanLowerName.contains(cachedLowerKey) || cachedLowerKey.contains(cleanLowerName)) {
        if (_picMap[cachedKey]!.isNotEmpty) {
          return _picMap[cachedKey]!;
        }
      }
    }

    String bestMatchKey = '';
    double bestScore = 0.0;

    for (final cachedName in _picMap.keys) {
      final score = _fuzzyMatchScoreAnd(cleanLowerName, [cachedName]);
      if (score > bestScore) {
        bestScore = score;
        bestMatchKey = cachedName;
      }
    }

    if (bestScore > 0.0 && bestMatchKey.isNotEmpty) {
      return _picMap[bestMatchKey]!;
    }

    for (final alias in _hardcodedAliases.keys) {
      if (cleanLowerName.contains(alias)) {
        final standardLowerName = _hardcodedAliases[alias]!.trim().toLowerCase();
        for (final cachedKey in _picMap.keys) {
          if (cachedKey.trim().toLowerCase() == standardLowerName) {
            return _picMap[cachedKey]!;
          }
        }
      }
    }

    String fallbackMatchKey = '';
    double fallbackBestScore = 0.0;

    for (final cachedName in _picMap.keys) {
      final score = _fuzzyMatchScoreOr(cleanLowerName, [cachedName]);
      if (score > fallbackBestScore) {
        fallbackBestScore = score;
        fallbackMatchKey = cachedName;
      }
    }

    if (fallbackBestScore > 0.0 && fallbackMatchKey.isNotEmpty) {
      return _picMap[fallbackMatchKey]!;
    }

    return '';
  }

  static List<String> _tokenizeQuery(String query) {
    return query.toLowerCase().split(RegExp(r'[\s,;|：:_—\-]+')).where((t) => t.isNotEmpty && t.length > 1).toList();
  }

  static String _buildSearchBlob(List<String?> fields) {
    return fields.where((f) => f != null).join(' ').toLowerCase();
  }

  static double _fuzzyMatchScoreAnd(String query, List<String?> fields) {
    final tokens = _tokenizeQuery(query);
    if (tokens.isEmpty) return 0.0;

    final blob = _buildSearchBlob(fields);
    final blobWords = blob.split(RegExp(r'[\s,;|：:_—\-]+')).where((w) => w.isNotEmpty).toList();

    var score = 0.0;
    for (final token in tokens) {
      if (blob.contains(token)) {
        score += 1.0;
      } else {
        var bestSim = 0.0;
        for (final word in blobWords) {
          final sim = StringSimilarity.compareTwoStrings(token, word);
          if (sim > bestSim) bestSim = sim;
        }
        if (bestSim > 0.6) {
          score += 0.5;
        } else {
          return 0.0;
        }
      }
    }
    return score;
  }

  static double _fuzzyMatchScoreOr(String query, List<String?> fields) {
    final tokens = _tokenizeQuery(query);
    if (tokens.isEmpty) return 0.0;

    final blob = _buildSearchBlob(fields);
    final blobWords = blob.split(RegExp(r'[\s,;|：:_—\-]+')).where((w) => w.isNotEmpty).toList();

    var totalScore = 0.0;
    bool hasAnyMatch = false;

    for (final token in tokens) {
      if (blob.contains(token)) {
        totalScore += 1.0;
        hasAnyMatch = true;
      } else {
        var bestSim = 0.0;
        for (final word in blobWords) {
          final sim = StringSimilarity.compareTwoStrings(token, word);
          if (sim > bestSim) bestSim = sim;
        }
        if (bestSim > 0.6) {
          totalScore += 0.5;
          hasAnyMatch = true;
        }
      }
    }
    return hasAnyMatch ? totalScore : 0.0;
  }
}
