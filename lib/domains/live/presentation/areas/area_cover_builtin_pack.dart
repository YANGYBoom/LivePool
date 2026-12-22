import 'package:flutter/material.dart';
import 'package:livepool/domains/live/domain/area_cover_pack.dart';
import 'package:remixicon/remixicon.dart';

/// 内置封面风格的保留 id；在线清单不允许覆盖这些 id。
const String builtinAreaCoverPackId = 'builtin';

/// 内置封面的渲染风格：决定底色与图标的画法。
enum BuiltinArtworkStyle { gradient, dark, pastel, flat, asset }

/// 一张内置封面：Remix Icon（Apache-2.0）实心图标 + 原创配色，
/// 或随包携带的原创插画图片（[assetPath] 非空时优先使用图片）。
class BuiltinAreaArtwork {
  const BuiltinAreaArtwork(
    this.icon,
    this.startColor,
    this.endColor, {
    this.style = BuiltinArtworkStyle.gradient,
    this.assetPath,
  });

  final IconData icon;
  final Color startColor;
  final Color endColor;
  final BuiltinArtworkStyle style;

  /// 随包图片资源的路径；设置后渲染为图片封面。
  final String? assetPath;
}

/// 40 个板块语义的基准配色（原生渐变风格）。
const Map<String, BuiltinAreaArtwork> builtinAreaArtworks = <String, BuiltinAreaArtwork>{
  'hot': BuiltinAreaArtwork(Remix.fire_fill, Color(0xFFFF5F6D), Color(0xFFFFC371)),
  'beauty': BuiltinAreaArtwork(Remix.women_fill, Color(0xFFF857A6), Color(0xFFFF5858)),
  'star': BuiltinAreaArtwork(Remix.star_smile_fill, Color(0xFF8E2DE2), Color(0xFF4A00E0)),
  'talent': BuiltinAreaArtwork(Remix.mic_2_fill, Color(0xFFF7971E), Color(0xFFFFD200)),
  'dance': BuiltinAreaArtwork(Remix.footprint_fill, Color(0xFFFF4E8A), Color(0xFFB621FE)),
  'talk': BuiltinAreaArtwork(Remix.chat_smile_2_fill, Color(0xFF7B4397), Color(0xFFDC2430)),
  'chat': BuiltinAreaArtwork(Remix.chat_3_fill, Color(0xFF2193B0), Color(0xFF6DD5ED)),
  'music': BuiltinAreaArtwork(Remix.music_2_fill, Color(0xFF7F00FF), Color(0xFFE100FF)),
  'radio': BuiltinAreaArtwork(Remix.radio_fill, Color(0xFF396AFC), Color(0xFF2948FF)),
  'outdoor': BuiltinAreaArtwork(Remix.tent_fill, Color(0xFF11998E), Color(0xFF38EF7D)),
  'food': BuiltinAreaArtwork(Remix.restaurant_fill, Color(0xFFFF8008), Color(0xFFFFC837)),
  'acg': BuiltinAreaArtwork(Remix.ghost_smile_fill, Color(0xFFDA22FF), Color(0xFF9733EE)),
  'guofeng': BuiltinAreaArtwork(Remix.brush_fill, Color(0xFFB71C1C), Color(0xFFE65100)),
  'sports': BuiltinAreaArtwork(Remix.football_fill, Color(0xFF16A34A), Color(0xFF4ADE80)),
  'tech': BuiltinAreaArtwork(Remix.cpu_fill, Color(0xFF0EA5E9), Color(0xFF2563EB)),
  'knowledge': BuiltinAreaArtwork(Remix.book_open_fill, Color(0xFF475569), Color(0xFF1E293B)),
  'travel': BuiltinAreaArtwork(Remix.plane_fill, Color(0xFF00B4DB), Color(0xFF0083B0)),
  'shopping': BuiltinAreaArtwork(Remix.shopping_bag_3_fill, Color(0xFFF97316), Color(0xFFFB923C)),
  'card': BuiltinAreaArtwork(Remix.apps_fill, Color(0xFF134E4A), Color(0xFF0D9488)),
  'friend': BuiltinAreaArtwork(Remix.heart_3_fill, Color(0xFFEC4899), Color(0xFFFB7185)),
  'watch': BuiltinAreaArtwork(Remix.film_fill, Color(0xFF4C1D95), Color(0xFF1E1B4B)),
  'pet': BuiltinAreaArtwork(Remix.bear_smile_fill, Color(0xFFF59E0B), Color(0xFFFDE047)),
  'game': BuiltinAreaArtwork(Remix.gamepad_fill, Color(0xFF2563EB), Color(0xFF7C3AED)),
  'lol': BuiltinAreaArtwork(Remix.sword_fill, Color(0xFF1D4ED8), Color(0xFF60A5FA)),
  'kings': BuiltinAreaArtwork(Remix.vip_crown_fill, Color(0xFFB45309), Color(0xFFFBBF24)),
  'fps': BuiltinAreaArtwork(Remix.crosshair_fill, Color(0xFFEA580C), Color(0xFFF97316)),
  'genshin': BuiltinAreaArtwork(Remix.sparkling_fill, Color(0xFF0D9488), Color(0xFF67E8F9)),
  'minecraft': BuiltinAreaArtwork(Remix.stack_fill, Color(0xFF15803D), Color(0xFF65A30D)),
  'wow': BuiltinAreaArtwork(Remix.shield_fill, Color(0xFF92400E), Color(0xFF451A03)),
  'hearthstone': BuiltinAreaArtwork(Remix.diamond_fill, Color(0xFF7C2D12), Color(0xFFF59E0B)),
  'racing': BuiltinAreaArtwork(Remix.steering_2_fill, Color(0xFFDC2626), Color(0xFF7F1D1D)),
  'car': BuiltinAreaArtwork(Remix.car_fill, Color(0xFF334155), Color(0xFF64748B)),
  'fitness': BuiltinAreaArtwork(Remix.heart_pulse_fill, Color(0xFF059669), Color(0xFF34D399)),
  'variety': BuiltinAreaArtwork(Remix.tv_2_fill, Color(0xFFDB2777), Color(0xFFF472B6)),
  'paint': BuiltinAreaArtwork(Remix.paint_brush_fill, Color(0xFF8B5CF6), Color(0xFFEC4899)),
  'camera': BuiltinAreaArtwork(Remix.camera_fill, Color(0xFF0284C7), Color(0xFF38BDF8)),
  'farm': BuiltinAreaArtwork(Remix.plant_fill, Color(0xFF4D7C0F), Color(0xFFA3E635)),
  'military': BuiltinAreaArtwork(Remix.shield_fill, Color(0xFF3F6212), Color(0xFF1A2E05)),
  'finance': BuiltinAreaArtwork(Remix.stock_fill, Color(0xFFB91C1C), Color(0xFFEF4444)),
  'life': BuiltinAreaArtwork(Remix.live_fill, Color(0xFFF97316), Color(0xFFEC4899)),
};

Color _recolor(Color color, {double? lightness, double? saturation}) {
  final HSLColor hsl = HSLColor.fromColor(color);
  return hsl
      .withLightness((lightness ?? hsl.lightness).clamp(0.0, 1.0))
      .withSaturation((saturation ?? hsl.saturation).clamp(0.0, 1.0))
      .toColor();
}

/// 暗夜霓虹：压低亮度、保留饱和，深色底 + 白色实心图标。
final Map<String, BuiltinAreaArtwork> builtinDarkArtworks = <String, BuiltinAreaArtwork>{
  for (final MapEntry<String, BuiltinAreaArtwork> entry in builtinAreaArtworks.entries)
    entry.key: BuiltinAreaArtwork(
      entry.value.icon,
      _recolor(entry.value.startColor, lightness: 0.16, saturation: 0.88),
      _recolor(entry.value.endColor, lightness: 0.16, saturation: 0.88),
      style: BuiltinArtworkStyle.dark,
    ),
};

/// 莫兰迪：提亮、降饱和，柔和浅色底 + 深色实心图标。
final Map<String, BuiltinAreaArtwork> builtinPastelArtworks = <String, BuiltinAreaArtwork>{
  for (final MapEntry<String, BuiltinAreaArtwork> entry in builtinAreaArtworks.entries)
    entry.key: BuiltinAreaArtwork(
      entry.value.icon,
      _recolor(entry.value.startColor, lightness: 0.82, saturation: 0.34),
      _recolor(entry.value.endColor, lightness: 0.82, saturation: 0.34),
      style: BuiltinArtworkStyle.pastel,
    ),
};

/// 糖果撞色：保留色相、拉满饱和，纯色底 + 白色实心图标。
final Map<String, BuiltinAreaArtwork> builtinFlatArtworks = <String, BuiltinAreaArtwork>{
  for (final MapEntry<String, BuiltinAreaArtwork> entry in builtinAreaArtworks.entries)
    entry.key: BuiltinAreaArtwork(
      entry.value.icon,
      _recolor(entry.value.startColor, lightness: 0.46, saturation: 0.96),
      _recolor(entry.value.endColor, lightness: 0.46, saturation: 0.96),
      style: BuiltinArtworkStyle.flat,
    ),
};

/// 随包携带的原创插画封面资源目录。
const String builtinIllustratedAssetDir = 'assets/cover_packs/illustrated';

/// 3D 插画：随包携带的原创立体插画封面，离线可用。
final Map<String, BuiltinAreaArtwork> builtinIllustratedArtworks = <String, BuiltinAreaArtwork>{
  for (final MapEntry<String, BuiltinAreaArtwork> entry in builtinAreaArtworks.entries)
    entry.key: BuiltinAreaArtwork(
      entry.value.icon,
      entry.value.startColor,
      entry.value.endColor,
      style: BuiltinArtworkStyle.asset,
      assetPath: '$builtinIllustratedAssetDir/${entry.key}.jpg',
    ),
};

final Map<String, Map<String, BuiltinAreaArtwork>> _themes = <String, Map<String, BuiltinAreaArtwork>>{
  'gradient': builtinAreaArtworks,
  'dark': builtinDarkArtworks,
  'pastel': builtinPastelArtworks,
  'flat': builtinFlatArtworks,
  'illustrated': builtinIllustratedArtworks,
};

BuiltinAreaArtwork? builtinAreaArtworkOf(String cover) {
  if (!cover.startsWith('builtin:')) return null;
  final String rest = cover.substring('builtin:'.length);
  final int separator = rest.indexOf(':');
  if (separator < 0) return builtinAreaArtworks[rest];
  final String theme = rest.substring(0, separator);
  final String artId = rest.substring(separator + 1);
  return _themes[theme]?[artId];
}

class _BuiltinCategory {
  const _BuiltinCategory(this.label, this.keywords, this.artId);

  final String label;
  final List<String> keywords;
  final String artId;
}

const List<_BuiltinCategory> _builtinCategories = <_BuiltinCategory>[
  _BuiltinCategory('热门', <String>['热门', '热门推荐', '推荐', '娱乐推荐', '精选', '首页推荐', '新人', '热门榜'], 'hot'),
  _BuiltinCategory('颜值', <String>['颜值', '美女', '竖屏美女', '颜值（横屏）', '颜值(横屏)', '女神', '高颜值', '颜值主播', 'plmm'], 'beauty'),
  _BuiltinCategory('星秀', <String>['星秀', '秀场', '娱乐', '娱乐天地', '新秀', '星光'], 'star'),
  _BuiltinCategory('才艺', <String>['才艺', '原创', '原创ip', '虚拟偶像', '舞见', '唱见', '达人'], 'talent'),
  _BuiltinCategory('舞蹈', <String>['跳舞', '舞蹈', '宅舞', '舞力全开', '劲舞团', '舞蹈才艺', '国标舞', '广场舞'], 'dance'),
  _BuiltinCategory('脱口秀', <String>['脱口秀', '搞笑', '相声', '小品', '喜剧', '整活', '段子'], 'talk'),
  _BuiltinCategory('聊天', <String>['聊天', '闲聊', '谈心', '情感', '连麦', '交友互动', '陪聊'], 'chat'),
  _BuiltinCategory('音乐', <String>['音乐', '唱歌', '点唱', '歌', 'ktv', '听歌', '音乐台', '演奏'], 'music'),
  _BuiltinCategory('电台', <String>['电台', 'fm', '心动fm', '音频', '声优', 'asmr', '助眠', '情感电台'], 'radio'),
  _BuiltinCategory('户外', <String>['户外', '野播', '露营', '徒步', '钓鱼', '赶海', '探险', '自驾', '户外探险'], 'outdoor'),
  _BuiltinCategory('美食', <String>['美食', '吃播', '吃货', '烹饪', '做饭', '探店', '烘焙', '夜宵'], 'food'),
  _BuiltinCategory('二次元', <String>['二次元', '动漫', 'acg', '酷次元', '虚拟主播', '虚拟', 'vtuber', 'vtb', 'vup', '虚拟区'], 'acg'),
  _BuiltinCategory('国风', <String>['国风', '古风', '汉服', '汉风', '戏曲', '民乐', '中国风', '传统', '非遗'], 'guofeng'),
  _BuiltinCategory('体育', <String>['体育', '足球', '篮球', '赛事', '运动', '健身', 'nba', '台球', '乒乓球', '羽毛球', '网球', '搏击'], 'sports'),
  _BuiltinCategory('科技', <String>['科技', '数码', '手机', '电脑', 'it', '评测', '编程', 'ai', '人工智能', '硬件'], 'tech'),
  _BuiltinCategory('知识', <String>['知识', '文化', '教育', '学习', '科普', '历史', '读书', '文化历史', '人文'], 'knowledge'),
  _BuiltinCategory('旅游', <String>['旅游', '旅行', '风景', '出行', '自驾游', '酒店', '景点'], 'travel'),
  _BuiltinCategory('购物', <String>['购物', '带货', '电商', '好物', '一起买', '剁手', '推荐好物'], 'shopping'),
  _BuiltinCategory('棋牌', <String>['棋牌', '斗地主', '麻将', '德州', '桌游', '象棋', '围棋', '五子棋', '狼人杀', '剧本杀'], 'card'),
  _BuiltinCategory('交友', <String>['交友', '相亲', '社交', '脱单', '恋爱', '约会', '同城', '交友娱乐'], 'friend'),
  _BuiltinCategory('一起看', <String>['一起看', '放映', '观影', '追剧', '电视剧'], 'watch'),
  _BuiltinCategory('宠物', <String>['宠物', '萌宠', '猫', '狗', '动物', '仓鼠', '爬宠'], 'pet'),
  _BuiltinCategory('游戏', <String>['游戏', '网游', '手游', '单机', '主机', '电竞', '网游竞技', '竞技游戏', '动漫游戏', '游戏直播'], 'game'),
  _BuiltinCategory('英雄联盟', <String>['英雄联盟', 'lol', '云顶之弈', '金铲铲', '金铲铲之战', 'moba'], 'lol'),
  _BuiltinCategory('王者荣耀', <String>['王者荣耀', '王者', 'honorofkings'], 'kings'),
  _BuiltinCategory('和平精英', <String>['和平精英', '吃鸡', 'pubg', '绝地求生', '射击游戏', 'fps', 'cs2', 'csgo', 'cf', '穿越火线'], 'fps'),
  _BuiltinCategory('原神', <String>['原神', '崩坏', '星穹铁道', '崩坏星穹铁道', '绝区零', '米哈游', '角色扮演', 'rpg', 'mmo'], 'genshin'),
  _BuiltinCategory('我的世界', <String>['我的世界', 'minecraft', '沙盒', '迷你世界'], 'minecraft'),
  _BuiltinCategory('魔兽世界', <String>['魔兽世界', '魔兽', 'wow', '剑网3', '逆水寒', 'mmorpg'], 'wow'),
  _BuiltinCategory('炉石传说', <String>['炉石传说', '炉石', 'hearthstone', '卡牌'], 'hearthstone'),
  _BuiltinCategory('赛车', <String>['赛车', '跑跑卡丁车', 'qq飞车', '竞速', '赛车竞速'], 'racing'),
  _BuiltinCategory('汽车', <String>['汽车', '试驾', '车评', '二手车'], 'car'),
  _BuiltinCategory('健身', <String>['健身', '瑜伽', '运动健身', '塑形', '普拉提', '舞蹈健身'], 'fitness'),
  _BuiltinCategory('综艺', <String>['综艺', '真人秀', '选秀', '娱乐综艺'], 'variety'),
  _BuiltinCategory('绘画', <String>['绘画', '手绘', '插画', '手工', 'diy', '手作', '书法'], 'paint'),
  _BuiltinCategory('摄影', <String>['摄影', '拍照', '摄像', '相机', '航拍'], 'camera'),
  _BuiltinCategory('农业', <String>['农业', '三农', '乡村', '种植', '养殖', '田园'], 'farm'),
  _BuiltinCategory('军事', <String>['军事', '军迷', '武器', '历史军事', '国防'], 'military'),
  _BuiltinCategory('财经', <String>['财经', '股票', '基金', '投资', '经济', '证券'], 'finance'),
  _BuiltinCategory('生活', <String>['生活', '日常', 'vlog', '记录', '生活日常'], 'life'),
];

String _builtinCover(String theme, String artId) => theme == 'gradient' ? 'builtin:$artId' : 'builtin:$theme:$artId';

AreaCoverPack _builtinPack({
  required String id,
  required String name,
  required String description,
  required String theme,
}) {
  return AreaCoverPack(
    id: id,
    name: name,
    description: description,
    license: 'Apache-2.0（Remix Icon）',
    author: 'LivePool',
    sourceUrl: 'https://github.com/Remix-Design/RemixIcon',
    builtin: true,
    entries: <AreaCoverEntry>[
      for (final _BuiltinCategory category in _builtinCategories)
        AreaCoverEntry(label: category.label, keywords: category.keywords, cover: _builtinCover(theme, category.artId)),
    ],
  );
}

final AreaCoverPack builtinAreaCoverPack = _builtinPack(
  id: builtinAreaCoverPackId,
  name: '原生渐变',
  description: '内置实心图标与渐变底色，离线可用',
  theme: 'gradient',
);

final AreaCoverPack builtinDarkAreaCoverPack = _builtinPack(
  id: 'builtin-dark',
  name: '暗夜霓虹',
  description: '深色渐变底 + 高饱和实心图标，离线可用',
  theme: 'dark',
);

final AreaCoverPack builtinPastelAreaCoverPack = _builtinPack(
  id: 'builtin-pastel',
  name: '莫兰迪',
  description: '柔和浅色底 + 深色实心图标，离线可用',
  theme: 'pastel',
);

final AreaCoverPack builtinFlatAreaCoverPack = _builtinPack(
  id: 'builtin-flat',
  name: '糖果撞色',
  description: '高饱和纯色底 + 白色实心图标，离线可用',
  theme: 'flat',
);

final AreaCoverPack builtinIllustratedAreaCoverPack = _builtinPack(
  id: 'builtin-illustrated',
  name: '3D 插画',
  description: '原创立体插画封面，平台分区质感，离线可用',
  theme: 'illustrated',
);

/// 全部内置风格，按展示顺序排列；内置风格始终排在在线风格之前。
final List<AreaCoverPack> builtinAreaCoverPacks = <AreaCoverPack>[
  builtinAreaCoverPack,
  builtinIllustratedAreaCoverPack,
  builtinDarkAreaCoverPack,
  builtinPastelAreaCoverPack,
  builtinFlatAreaCoverPack,
];

/// 在线清单解析时需要保留的内置风格 id。
final Set<String> builtinAreaCoverPackReservedIds = <String>{
  for (final AreaCoverPack pack in builtinAreaCoverPacks) pack.id,
};
