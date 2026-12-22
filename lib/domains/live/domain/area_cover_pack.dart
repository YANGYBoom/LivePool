import 'dart:convert';

import 'package:string_similarity/string_similarity.dart';

/// 一套「板块语义 → 封面」映射。
///
/// 一套风格就是一个 [AreaCoverPack]。内置风格随应用打包，在线风格由
/// 远端公开清单下发；两者共用同一个解析与匹配规则。
class AreaCoverPack {
  AreaCoverPack({
    required this.id,
    required this.name,
    this.description = '',
    required this.license,
    required this.author,
    this.sourceUrl = '',
    this.builtin = false,
    required this.entries,
  });

  final String id;
  final String name;
  final String description;

  /// 素材许可，例如 `Apache-2.0`、`CC-BY 4.0`。在线清单必填。
  final String license;

  /// 素材作者或署名主体。在线清单必填。
  final String author;

  /// 素材来源页，方便核对许可与出处。
  final String sourceUrl;

  final bool builtin;
  final List<AreaCoverEntry> entries;

  /// 关键字索引懒构建；重复关键字以首次出现为准。
  late final Map<String, String> _keywordIndex = <String, String>{
    for (final AreaCoverEntry entry in entries)
      for (final String keyword in entry.keywords) keyword: entry.cover,
  };

  late final List<MapEntry<String, String>> _keywordEntries = _keywordIndex.entries.toList(growable: false);

  /// 板块名到封面的匹配结果缓存，避免同一名称在卡片重建时反复算相似度。
  final Map<String, String> _matchCache = <String, String>{};

  /// 按板块名挑封面。三级阶梯：精确 → 包含 → 相似度。
  /// 匹配不到返回空串，交给后续「直播间封面 → 首字占位」兜底。
  String match(String? areaName) {
    final String name = (areaName ?? '').trim().toLowerCase();
    if (name.isEmpty || entries.isEmpty) return '';

    final String? cached = _matchCache[name];
    if (cached != null) return cached;
    final String result = _matchUncached(name);
    if (_matchCache.length >= 512) _matchCache.clear();
    _matchCache[name] = result;
    return result;
  }

  String _matchUncached(String name) {
    final String? exact = _keywordIndex[name];
    if (exact != null) return exact;

    // 板块名里包含关键字：取最长的关键字，避免「交友互动」抢走「交友」。
    String bestKey = '';
    String bestCover = '';
    for (final MapEntry<String, String> entry in _keywordEntries) {
      final String keyword = entry.key;
      if (keyword.length < 2) continue;
      if (name.contains(keyword) && keyword.length > bestKey.length) {
        bestKey = keyword;
        bestCover = entry.value;
      }
    }
    if (bestCover.isNotEmpty) return bestCover;

    // 关键字里包含板块名：取最短的关键字，避免过宽的别名误命中。
    String shortestKey = '';
    for (final MapEntry<String, String> entry in _keywordEntries) {
      final String keyword = entry.key;
      if (keyword.length < 2 || !keyword.contains(name)) continue;
      if (shortestKey.isEmpty || keyword.length < shortestKey.length) {
        shortestKey = keyword;
        bestCover = entry.value;
      }
    }
    if (bestCover.isNotEmpty) return bestCover;

    double bestScore = 0;
    for (final MapEntry<String, String> entry in _keywordEntries) {
      if (entry.key.length < 2) continue;
      final double score = StringSimilarity.compareTwoStrings(name, entry.key);
      if (score > bestScore) {
        bestScore = score;
        bestCover = entry.value;
      }
    }
    return bestScore >= 0.62 ? bestCover : '';
  }

  /// 供页面预览的去重列表（标签与封面都去重）。
  List<AreaCoverEntry> get previewEntries {
    final List<AreaCoverEntry> result = <AreaCoverEntry>[];
    final Set<String> seenLabels = <String>{};
    final Set<String> seenCovers = <String>{};
    for (final AreaCoverEntry entry in entries) {
      if (!seenLabels.add(entry.label)) continue;
      if (!seenCovers.add(entry.cover)) continue;
      result.add(entry);
    }
    return result;
  }

  static const int maxEntries = 120;
  static const int maxKeywordsPerEntry = 40;
  static final RegExp _idPattern = RegExp(r'^[a-z0-9][a-z0-9_-]{1,39}$');

  /// 解析远端的单套风格；任何字段不合法都抛 [FormatException]。
  /// 许可与作者必须显式声明，避免把来源不明的图片带进应用。
  static AreaCoverPack fromManifestEntry(dynamic raw, {required bool allowBuiltin}) {
    if (raw is! Map) throw const FormatException('pack must be an object');
    String text(String key, {int max = 200, bool required = false}) {
      final dynamic value = raw[key];
      final String out = value is String ? value.trim() : '';
      if (required && out.isEmpty) throw FormatException('missing $key');
      if (out.length > max) throw FormatException('$key too long');
      return out;
    }

    final String id = text('id', max: 40, required: true);
    if (!_idPattern.hasMatch(id) || id == 'builtin') {
      throw const FormatException('invalid pack id');
    }
    final String name = text('name', max: 40, required: true);
    final String license = text('license', max: 60, required: true);
    final String author = text('author', max: 80, required: true);
    final String sourceUrl = text('sourceUrl', max: 500);
    if (sourceUrl.isNotEmpty) _validateHttpUrl(sourceUrl, field: 'sourceUrl');

    final dynamic rawCategories = raw['categories'];
    if (rawCategories is! List || rawCategories.isEmpty) {
      throw const FormatException('categories must be a non-empty list');
    }
    if (rawCategories.length > maxEntries) throw const FormatException('too many categories');

    final List<AreaCoverEntry> entries = <AreaCoverEntry>[];
    final Set<String> seenKeywords = <String>{};
    for (final dynamic rawCategory in rawCategories) {
      if (rawCategory is! Map) throw const FormatException('category must be an object');
      final dynamic rawLabel = rawCategory['label'];
      final dynamic rawKeywords = rawCategory['keywords'];
      final dynamic rawCover = rawCategory['cover'];
      if (rawCover is! String) throw const FormatException('category cover must be a string');
      final String cover = rawCover.trim();
      if (cover.isEmpty || cover.length > 1000) throw const FormatException('invalid cover');
      if (allowBuiltin && cover.startsWith('builtin:')) {
        if (cover.length <= 'builtin:'.length) throw const FormatException('invalid builtin cover');
      } else {
        _validateHttpUrl(cover, field: 'cover');
      }
      if (rawKeywords is! List || rawKeywords.isEmpty) throw const FormatException('keywords required');
      if (rawKeywords.length > maxKeywordsPerEntry) throw const FormatException('too many keywords');

      final List<String> keywords = <String>[];
      for (final dynamic rawKeyword in rawKeywords) {
        if (rawKeyword is! String) continue;
        final String keyword = rawKeyword.trim().toLowerCase();
        if (keyword.isEmpty || keyword.length > 30) continue;
        if (seenKeywords.add(keyword)) keywords.add(keyword);
      }
      if (keywords.isEmpty) continue;
      final String label = (rawLabel is String ? rawLabel.trim() : '').isNotEmpty
          ? (rawLabel as String).trim()
          : keywords.first;
      entries.add(
        AreaCoverEntry(label: label.length > 30 ? label.substring(0, 30) : label, keywords: keywords, cover: cover),
      );
    }
    if (entries.isEmpty) throw const FormatException('no usable categories');

    return AreaCoverPack(
      id: id,
      name: name,
      description: text('description', max: 200),
      license: license,
      author: author,
      sourceUrl: sourceUrl,
      builtin: false,
      entries: entries,
    );
  }

  /// 解析在线清单：`{ "version": 1, "packs": [...] }`。
  static List<AreaCoverPack> parseManifest(String raw, {required Set<String> reservedIds}) {
    final dynamic decoded = _decodeJson(raw);
    if (decoded is! Map) throw const FormatException('manifest must be an object');
    final dynamic version = decoded['version'];
    if (version is! int || version != 1) throw const FormatException('unsupported manifest version');
    final dynamic rawPacks = decoded['packs'];
    if (rawPacks is! List) throw const FormatException('packs must be a list');
    if (rawPacks.length > maxPacks) throw const FormatException('too many packs');

    final List<AreaCoverPack> result = <AreaCoverPack>[];
    final Set<String> seenIds = <String>{...reservedIds};
    for (final dynamic rawPack in rawPacks) {
      final AreaCoverPack pack;
      try {
        pack = AreaCoverPack.fromManifestEntry(rawPack, allowBuiltin: false);
      } on FormatException {
        // 单套风格坏掉不应拖垮整个在线清单：跳过并继续解析其它风格。
        continue;
      }
      if (!seenIds.add(pack.id)) continue;
      result.add(pack);
    }
    return result;
  }

  static const int maxPacks = 24;
  static const int maxManifestChars = 256 * 1024;

  static void _validateHttpUrl(String value, {required String field}) {
    final Uri? uri = Uri.tryParse(value);
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw FormatException('invalid $field');
    }
  }

  static dynamic _decodeJson(String raw) {
    try {
      return const JsonCodec().decode(raw);
    } on FormatException {
      rethrow;
    } on Object {
      throw const FormatException('invalid json');
    }
  }
}

class AreaCoverEntry {
  const AreaCoverEntry({required this.label, required this.keywords, required this.cover});

  final String label;
  final List<String> keywords;
  final String cover;
}
