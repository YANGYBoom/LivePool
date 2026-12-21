import 'dart:convert';

import 'package:livepool/domains/live/presentation/areas/area_cover_override_store.dart';
import 'package:livepool/domains/live/presentation/areas/category_artwork.dart';
import 'package:livepool/core/models/live_category.dart';
import 'package:string_similarity/string_similarity.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';

class AreaPicMapper {
  static final Map<String, String> _picMap = {};
  static bool _isLoaded = false;

  /// 平台没有给分类封面时的兜底封面：用该分类第一个直播间的封面。
  /// 键是 `平台id:分类id`，只在本次运行内缓存，重启后重新取一次。
  static final Map<String, String> _autoCovers = {};

  static String? getAutoCover(String? platform, String? areaId) {
    if (platform == null || areaId == null || platform.isEmpty || areaId.isEmpty) return null;
    return _autoCovers['$platform:$areaId'];
  }

  static void setAutoCover(String? platform, String? areaId, String cover) {
    if (platform == null || areaId == null || platform.isEmpty || areaId.isEmpty || cover.isEmpty) return;
    _autoCovers['$platform:$areaId'] = cover;
  }

  // 精选分类封面图源，全部取自斗鱼 / 虎牙 / SOOP 正在使用的官方分类图。
  static const String _douyuXingxiu = 'https://sta-op.douyucdn.cn/dycatr/13054bd5068b08d7716a207efe6e4b01.png';
  static const String _douyuCaiyi = 'https://sta-op.douyucdn.cn/dycatr/05ab98bf4ca86475ad6c10489a019e3f.png';
  static const String _douyuSing = 'https://sta-op.douyucdn.cn/dycatr/b2613bb2c1dfef85a6b0459025130cdb.png';
  static const String _douyuBeauty = 'https://cs-op.douyucdn.cn/dycatr/game_cate/d1546cfd3f7f985719f894496f2a7b2e.png';
  static const String _douyuOutdoor = 'https://cs-op.douyucdn.cn/dycatr/game_cate/b24b716b2a13bc0b758632e5b20e0835.png';
  static const String _douyuFood = 'https://sta-op.douyucdn.cn/dycatr/695949a51d22548a26880235cb6f9c13.png';
  static const String _douyuAcg = 'https://sta-op.douyucdn.cn/dycatr/346f48f437946cd2ef2a00bb0314e6f3.jpg';
  static const String _douyuFriend = 'https://sta-op.douyucdn.cn/dycatr/02b572dd6b730b1a6e63750bcd67b9a1.png';
  static const String _douyuWatch = 'https://sta-op.douyucdn.cn/dycatr/af69eeb1943a9444d2362a7f06c22dc6.png';
  static const String _douyuRadio = 'https://sta-op.douyucdn.cn/dycatr/fc75d6139460f578028b6d8ababfa4ba.png';
  static const String _douyuCard = 'https://cs-op.douyucdn.cn/dycatr/game_cate/1ba73805803186ac8bcbf1c044b53fd1.jpg';
  static const String _douyuRecommend = 'https://sta-op.douyucdn.cn/dycatr/6def7235dc5e010575ec3254425cc2bf.png';
  static const String _huyaGame = 'https://huyaimg.msstatic.com/cdnimage/game/100022-MS.jpg';
  static const String _huyaSports = 'https://huyaimg.msstatic.com/cdnimage/game/2356-MS.jpg';
  static const String _huyaTech = 'https://huyaimg.msstatic.com/cdnimage/game/2408-MS.jpg';
  static const String _huyaCulture = 'https://huyaimg.msstatic.com/cdnimage/game/4089-MS.jpg';
  static const String _huyaTravel = 'https://huyaimg.msstatic.com/cdnimage/game/6791-MS.jpg';
  static const String _huyaShopping = 'https://huyaimg.msstatic.com/cdnimage/game/7759-MS.jpg';
  static const String _huyaAcg = 'https://huyaimg.msstatic.com/cdnimage/game/2633-MS.jpg';
  static const String _soopDance = 'https://admin.img.sooplive.com/category_img/2026/02/24/8756699d057512777.jpg';
  static const String _soopTalk = 'https://admin.img.sooplive.com/category_img/2024/10/15/7849670d90c7abaa8.png';
  static const String _soopPet = 'https://admin.img.sooplive.com/category_img/2024/10/15/2985670d91519b52a.png';
  // 国风类板块没有现成分类图，借用斗鱼《天涯明月刀》的水墨书法图（风格契合且国内可直连）。
  static const String _guofeng = 'https://cs-op.douyucdn.cn/dycatr/game_cate/5a8f00f7c729644b0470ec08d101f6a8.jpg';

  /// 分类封面精选库：按「板块语义」分组，每组收录同类板块在不同平台上的
  /// 常见叫法。新接入的平台（尤其 AngelLive 插件自定义的板块名）不需要改
  /// 代码，靠 [matchCurated] 的「精确 → 包含 → 相似度」三级匹配自动套图。
  static const List<_ArtworkGroup> _artworkGroups = <_ArtworkGroup>[
    _ArtworkGroup(['热门', '热门推荐', '推荐', '娱乐推荐', '精选', '首页推荐', '新人'], _douyuRecommend),
    _ArtworkGroup(['颜值', '美女', '竖屏美女', '颜值（横屏）', '女神', '高颜值'], _douyuBeauty),
    _ArtworkGroup(['星秀', '秀场', '娱乐', '娱乐天地', '新秀'], _douyuXingxiu),
    _ArtworkGroup(['才艺', '原创', '原创ip', '虚拟偶像', '舞见', '唱见'], _douyuCaiyi),
    _ArtworkGroup(['跳舞', '舞蹈', '宅舞', '舞力全开', '劲舞团', '舞蹈才艺'], _soopDance),
    _ArtworkGroup(['脱口秀', '搞笑', '相声', '小品', '喜剧', '整活'], _soopTalk),
    _ArtworkGroup(['聊天', '闲聊', '谈心', '情感', '连麦', '交友互动'], _soopTalk),
    _ArtworkGroup(['音乐', '唱歌', '点唱', '歌', 'ktv', '听歌'], _douyuSing),
    _ArtworkGroup(['电台', 'fm', '心动fm', '音频', '声优', 'asmr'], _douyuRadio),
    _ArtworkGroup(['户外', '野播', '露营', '徒步', '钓鱼'], _douyuOutdoor),
    _ArtworkGroup(['美食', '吃播', '吃货', '烹饪', '做饭', '探店'], _douyuFood),
    _ArtworkGroup(['二次元', '动漫', 'acg', '酷次元', '虚拟主播', '虚拟', 'vtuber', 'vtb', 'vup'], _douyuAcg),
    // 国风类板块各平台都没有官方图，用公有领域的《千里江山图》局部兜底。
    _ArtworkGroup(['国风', '古风', '汉服', '汉风', '戏曲', '民乐', '中国风', '传统'], _guofeng),
    _ArtworkGroup(['体育', '足球', '篮球', '赛事', '运动', '健身', 'nba', '台球'], _huyaSports),
    _ArtworkGroup(['科技', '数码', '手机', '电脑', 'it', '评测'], _huyaTech),
    _ArtworkGroup(['知识', '文化', '教育', '学习', '科普', '历史', '读书', '财经', '股票'], _huyaCulture),
    _ArtworkGroup(['旅游', '旅行', '风景', '出行'], _huyaTravel),
    _ArtworkGroup(['购物', '带货', '电商', '好物', '一起买'], _huyaShopping),
    _ArtworkGroup(['棋牌', '斗地主', '麻将', '德州', '桌游'], _douyuCard),
    _ArtworkGroup(['交友', '相亲', '社交', '脱单'], _douyuFriend),
    _ArtworkGroup(['一起看', '放映', '观影', '追剧'], _douyuWatch),
    _ArtworkGroup(['宠物', '萌宠', '猫', '狗', '动物'], _soopPet),
    _ArtworkGroup(['动漫游戏', '游戏', '网游', '手游', '单机', '主机', '电竞'], _huyaGame),
    _ArtworkGroup(['虚拟', '二次元'], _huyaAcg),
  ];

  static final Map<String, String> _keywordIndex = <String, String>{
    for (final _ArtworkGroup group in _artworkGroups)
      for (final String keyword in group.keywords) keyword: group.url,
  };

  /// 按板块名挑精选封面。三个阶梯：
  /// 1. 精确命中关键字（多数情况）；
  /// 2. 互相包含，兼容「舞蹈直播」「唱歌/点唱」这类带修饰的写法；
  /// 3. 与任一关键字做相似度匹配，兜住插件起的奇怪名字。
  /// 匹配不到返回空串，交给后续「直播间封面 → 首字占位」兜底。
  static String matchCurated(String? areaName) {
    final String name = (areaName ?? '').trim().toLowerCase();
    if (name.isEmpty) return '';

    final String? exact = _keywordIndex[name];
    if (exact != null) return exact;

    for (final MapEntry<String, String> entry in _keywordIndex.entries) {
      if (entry.key.length >= 2 && (name.contains(entry.key) || entry.key.contains(name))) {
        return entry.value;
      }
    }

    double bestScore = 0;
    String bestUrl = '';
    for (final MapEntry<String, String> entry in _keywordIndex.entries) {
      if (entry.key.length < 2) continue;
      final double score = StringSimilarity.compareTwoStrings(name, entry.key);
      if (score > bestScore) {
        bestScore = score;
        bestUrl = entry.value;
      }
    }
    return bestScore >= 0.62 ? bestUrl : '';
  }

  /// 精选合集清单：按语义分组去重后的封面，供「映射合集」页面预览。
  static List<({String label, String url})> get curatedCollections {
    final List<({String label, String url})> result = <({String label, String url})>[];
    final Set<String> seen = <String>{};
    for (final _ArtworkGroup group in _artworkGroups) {
      final String label = group.keywords.first;
      if (!seen.add(label)) continue;
      result.add((label: label, url: group.url));
    }
    return result;
  }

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

/// 一个板块语义下的一组同义叫法，共用同一张精选封面。
class _ArtworkGroup {
  const _ArtworkGroup(this.keywords, this.url);

  final List<String> keywords;
  final String url;
}
