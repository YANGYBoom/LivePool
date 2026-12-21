import 'package:livepool/core/index.dart';
import 'package:livepool/features/browser/browser_preferences.dart';

class BrowserSite {
  const BrowserSite({
    required this.name,
    required this.url,
    this.pinned = false,
    this.iconUrl = '',
    this.prefs = BrowserSitePrefs.defaults,
  });
  final String name;
  final String url;
  final bool pinned;
  final String iconUrl;

  /// 站点级浏览配置；未设置项跟随全局。
  final BrowserSitePrefs prefs;

  BrowserSite copyWith({String? name, String? url, bool? pinned, String? iconUrl, BrowserSitePrefs? prefs}) =>
      BrowserSite(
        name: name ?? this.name,
        url: url ?? this.url,
        pinned: pinned ?? this.pinned,
        iconUrl: iconUrl ?? this.iconUrl,
        prefs: prefs ?? this.prefs,
      );

  Map<String, dynamic> toJson() => {
    'name': name,
    'url': url,
    'pinned': pinned,
    'iconUrl': iconUrl,
    'prefs': prefs.toJson(),
  };
  factory BrowserSite.fromJson(Map<String, dynamic> json) => BrowserSite(
    name: json['name'] as String? ?? '',
    url: json['url'] as String? ?? '',
    pinned: json['pinned'] as bool? ?? false,
    iconUrl: json['iconUrl'] as String? ?? '',
    prefs: BrowserSitePrefs.fromJson(
      json['prefs'] is Map ? Map<String, dynamic>.from(json['prefs'] as Map) : const <String, dynamic>{},
    ),
  );
}

class BrowserSiteController extends GetxController {
  // 默认站点优先指向手机版页面，桌面版在手机 WebView 里排版和操作都不顺手。
  // 谷歌不要用 /m：那是已废弃的旧版移动页，现在的手机版由 www.google.com 按 UA 自适应。
  static const defaults = <BrowserSite>[
    BrowserSite(name: '谷歌搜索', url: 'https://www.google.com'),
    BrowserSite(name: '必应搜索', url: 'https://m.bing.com'),
    BrowserSite(name: 'YouTube', url: 'https://m.youtube.com'),
    BrowserSite(name: '推特', url: 'https://m.twitter.com'),
  ];

  /// 老版本写进 Hive 的桌面版/旧移动版默认地址，启动时静默换成手机版。
  static const _legacyDefaultUrls = <String, String>{
    'https://www.google.com/m': 'https://www.google.com',
    'https://www.bing.com': 'https://m.bing.com',
    'https://www.youtube.com': 'https://m.youtube.com',
    'https://x.com': 'https://m.twitter.com',
  };

  final Rx<List<BrowserSite>> sites = hiveObject(
    // 键名带版本：默认站点调整后，老用户不会被旧的常用网站缓存挡住。
    'browserSitesV2',
    <BrowserSite>[],
    fromJson: (json) => (json['list'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => BrowserSite.fromJson(Map<String, dynamic>.from(item)))
        .where((site) => site.url.isNotEmpty)
        .toList(),
    toJson: (items) => {'list': items.map((site) => site.toJson()).toList()},
  );
  final RxInt columns = hiveInt('browserSiteColumns', 4);
  final RxDouble iconSize = hiveDouble('browserSiteIconSize', 56);

  @override
  void onInit() {
    super.onInit();
    if (sites.v.isEmpty) {
      sites.v = defaults;
      return;
    }
    var changed = false;
    final migrated = sites.v.map((site) {
      final next = _legacyDefaultUrls[site.url];
      if (next == null) return site;
      changed = true;
      return site.copyWith(url: next);
    }).toList();
    if (changed) sites.v = migrated;
  }

  /// 顺序就是列表里保存的顺序，用户在站点管理里拖动后立即生效。
  List<BrowserSite> get ordered => sites.v;

  /// 按主机名找已保存站点，用于应用站点级配置。
  BrowserSite? siteForHost(String? host) {
    final target = host?.trim().toLowerCase() ?? '';
    if (target.isEmpty) return null;
    for (final site in sites.v) {
      if (Uri.tryParse(site.url)?.host.toLowerCase() == target) return site;
    }
    return null;
  }

  void updateSitePrefs(BrowserSite site, BrowserSitePrefs prefs) {
    final next = List<BrowserSite>.from(sites.v);
    final index = next.indexWhere((item) => item.url == site.url);
    if (index < 0) return;
    next[index] = next[index].copyWith(prefs: prefs);
    sites.v = next;
  }

  void saveSite({
    required String name,
    required String url,
    String iconUrl = '',
    String? oldUrl,
    BrowserSitePrefs? prefs,
  }) {
    final uri = BrowserControllerAddress.parse(url);
    if (uri == null || name.trim().isEmpty) return;
    final next = List<BrowserSite>.from(sites.v);
    final index = oldUrl == null ? -1 : next.indexWhere((site) => site.url == oldUrl);
    final previous = index >= 0 ? next.removeAt(index) : null;
    next.removeWhere((site) => site.url == uri);
    final updated = BrowserSite(
      name: name.trim(),
      url: uri,
      pinned: previous?.pinned ?? false,
      iconUrl: iconUrl.trim(),
      // 编辑时未传配置就保留原值，避免顺手把站点设置清空。
      prefs: prefs ?? previous?.prefs ?? BrowserSitePrefs.defaults,
    );
    if (index >= 0) {
      // 编辑已有站点时保持它当前的位置，避免顺手把顺序打乱。
      next.insert(index.clamp(0, next.length), updated);
    } else {
      next.add(updated);
    }
    sites.v = next;
  }

  /// 未置顶时置顶（移到第一位），已置顶则取消但保持在原位。
  void togglePinned(BrowserSite site) {
    final next = List<BrowserSite>.from(sites.v);
    final index = next.indexWhere((item) => item.url == site.url);
    if (index < 0) return;
    final item = next[index];
    if (!item.pinned) {
      next.removeAt(index);
      next.insert(0, item.copyWith(pinned: true));
    } else {
      next[index] = item.copyWith(pinned: false);
    }
    sites.v = next;
  }

  /// [newIndex] 来自 onReorderItem，已经按移除原项后的位置修正过，直接搬移即可。
  void moveSite(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= sites.v.length) return;
    final target = newIndex.clamp(0, sites.v.length - 1);
    if (target == oldIndex) return;
    final next = List<BrowserSite>.from(sites.v);
    next.insert(target, next.removeAt(oldIndex));
    sites.v = next;
  }

  /// 起始页长按拖动后的新顺序。
  void applyOrder(List<BrowserSite> next) => sites.v = next;

  void setGrid({int? columns, double? iconSize}) {
    if (columns != null) this.columns.value = columns.clamp(2, 6);
    if (iconSize != null) this.iconSize.value = iconSize.clamp(40, 88);
  }

  void remove(BrowserSite site) => sites.v = sites.v.where((item) => item.url != site.url).toList();

  /// 备份用：导出的字段名。
  static Map<String, dynamic> extractConfig(Map<String, dynamic>? data) =>
      const {'list': <dynamic>[], 'columns': 4, 'iconSize': 56.0};

  Map<String, dynamic> toJson() => {
    'list': sites.v.map((site) => site.toJson()).toList(),
    'columns': columns.v,
    'iconSize': iconSize.v,
  };

  void fromJson(Map<String, dynamic> json) {
    sites.v = (json['list'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => BrowserSite.fromJson(Map<String, dynamic>.from(item)))
        .where((site) => site.url.isNotEmpty)
        .toList();
    final nextColumns = json['columns'];
    if (nextColumns is num) columns.value = nextColumns.toInt().clamp(2, 6);
    final nextIconSize = json['iconSize'];
    if (nextIconSize is num) iconSize.value = nextIconSize.toDouble().clamp(40, 88);
  }
}

class BrowserControllerAddress {
  static String? parse(String raw) {
    final value = raw.trim();
    final uri = Uri.tryParse(value.contains('://') ? value : 'https://$value');
    if (uri == null || !{'http', 'https'}.contains(uri.scheme) || uri.host.isEmpty) return null;
    return uri.toString();
  }
}
