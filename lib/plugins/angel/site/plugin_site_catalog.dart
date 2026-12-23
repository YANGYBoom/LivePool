import 'package:flutter/foundation.dart';
import 'package:livepool/shared/platforms/live_site.dart';

// 模块内部相对导入。
import '../model/loaded_plugin.dart';
import 'plugin_brand_icon.dart';
import 'plugin_live_site.dart';

/// 已经装好、可以出现在平台列表里的一个插件。
///
/// 只持有会话入口和站点实例，不关心 JS 引擎来自哪里。引擎装配在外层完成，
/// 这样 `Sites` 和界面层都不需要知道 QuickJS。
class AngelPluginSiteHandle {
  AngelPluginSiteHandle({required this.plugin, required this.invoker, this.transactionCookies, this.enabled = true});

  final LoadedPlugin plugin;
  final AngelPluginInvoker invoker;

  /// 停用后平台列表不再展示，但插件仍装着、登录态保留。
  bool enabled;

  /// 读取一次登录事务里抓到的 Cookie（扫码登录成功后落盘用），可为空。
  final Future<String> Function(String transactionId, List<String> domains)? transactionCookies;

  String get siteId => plugin.siteId;
  String get displayName => plugin.manifest.displayTitle;

  bool get _declaresHomeFeed {
    final Object? capabilities = plugin.manifest.raw['capabilities'];
    if (capabilities is! Map) {
      return false;
    }
    final Object? homeFeed = capabilities['homeFeed'];
    if (homeFeed is! Map) {
      return false;
    }
    return '${homeFeed['status'] ?? ''}'.toLowerCase() == 'available';
  }

  /// 插件包里自带图标（assets/live_card_*.png 等）。`PlatformLogoAsset` 同时
  /// 支持 assets 与绝对文件路径，所以这里直接给文件路径；插件没带图标时用
  /// 按插件 id 内置的品牌图标，最后才退回应用默认图标。
  String get logoAsset => plugin.iconPath() ?? angelPluginBrandIcon(plugin.pluginId) ?? 'assets/images/logo.png';

  /// 一个插件只保留一个站点实例，让播放信息缓存和会话状态不被界面重绘清掉。
  late final AngelPluginLiveSite liveSite = AngelPluginLiveSite(
    siteId: siteId,
    displayName: displayName,
    invoker: invoker,
    supportsHomeFeed: _declaresHomeFeed,
    verifyStateFromRoomList: roomListStateVerificationFor(siteId),
    hiddenAreaGroupIds: hiddenAreaGroupsFor(siteId),
    hiddenAreaIds: hiddenAreaIdsFor(siteId),
  );
}

/// 聚合类插件里要隐藏的分区组。
///
/// 「直播聚合」（liveall）把 9 个平台拼成一个目录：PandaTV 之后的体育直播、
/// 蜘蛛直播与四个 Stripchat 性别分组内容高度重复，且小平台大多拿不到可播地址，
/// 所以按需求先只保留到 PandaTV；畅聊直播整块也不要。改这里即可增减，
/// 不需要动插件本身。
const Map<String, Set<String>> kHiddenAngelAreaGroups = <String, Set<String>>{
  'liveall': <String>{
    'sports1',
    'sports2',
    'stripchat_girls',
    'stripchat_couples',
    'stripchat_men',
    'stripchat_trans',
    'changliao',
  },
};

/// 聚合类插件里要隐藏的单个分区（某个平台下的二级分区）。
const Map<String, Set<String>> kHiddenAngelAreaIds = <String, Set<String>>{
  // 来秀的「男主播」分区。
  'liveall': <String>{'laixiu_male'},
};

/// 自报开播状态不可信的聚合插件。
///
/// 「直播聚合」（liveall）的 `getLiveState` 是固定返回在播的占位实现，
/// `getRoomDetail` 也只回写死在播和占位资料；关注页照着刷新会把所有房间都
/// 显示成正在直播，分不出开播还是没开播。列在这里的插件改由宿主核对
/// 「房间是否还出现在对应子平台的直播列表里」，不再相信 `getLiveState`。
const Set<String> kRoomListVerifiedAngelPlugins = <String>{'liveall'};

/// 某个插件站点的开播状态是否要用直播列表核验。站点 id 可能是插件 id，
/// 也可能带 `angel_` 前缀，两种都认。
bool roomListStateVerificationFor(String siteId) {
  final String id = siteId.trim().toLowerCase();
  if (kRoomListVerifiedAngelPlugins.contains(id)) return true;
  const String prefix = 'angel_';
  return id.startsWith(prefix) && kRoomListVerifiedAngelPlugins.contains(id.substring(prefix.length));
}

/// 站点 id 可能是插件 id，也可能带 `angel_` 前缀（宿主站点 id 约定），两种都认。
Set<String> _hiddenFor(Map<String, Set<String>> table, String siteId) {
  final String id = siteId.toLowerCase();
  if (table.containsKey(id)) return table[id]!;
  const String prefix = 'angel_';
  if (id.startsWith(prefix)) {
    return table[id.substring(prefix.length)] ?? const <String>{};
  }
  return const <String>{};
}

Set<String> hiddenAreaGroupsFor(String siteId) => _hiddenFor(kHiddenAngelAreaGroups, siteId);

Set<String> hiddenAreaIdsFor(String siteId) => _hiddenFor(kHiddenAngelAreaIds, siteId);

/// 插件站点注册表。
///
/// 默认是空的：没有装插件时，`Sites` 的行为和改造前完全一致。装配层扫描完
/// 本地插件目录后调用 [replaceAll] 一次性替换。
class AngelPluginCatalog {
  AngelPluginCatalog._();

  static final AngelPluginCatalog instance = AngelPluginCatalog._();

  final Map<String, AngelPluginSiteHandle> _handles = <String, AngelPluginSiteHandle>{};

  /// 注册表版本号：安装、卸载、启用状态变化时递增，页面据此自动刷新。
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  List<AngelPluginSiteHandle> get handles => List<AngelPluginSiteHandle>.unmodifiable(_handles.values);

  AngelPluginSiteHandle? handleFor(String id) => _handles[id.trim().toLowerCase()];

  bool contains(String id) => _handles.containsKey(id.trim().toLowerCase());

  bool isEnabled(String id) => handleFor(id)?.enabled ?? false;

  /// 切换启用状态；返回是否命中插件。平台列表由调用方刷新。
  bool setEnabled(String id, bool enabled) {
    final AngelPluginSiteHandle? handle = handleFor(id);
    if (handle == null) {
      return false;
    }
    handle.enabled = enabled;
    revision.value++;
    return true;
  }

  void replaceAll(Iterable<AngelPluginSiteHandle> handles) {
    _handles.clear();
    for (final AngelPluginSiteHandle handle in handles) {
      _handles[handle.siteId.toLowerCase()] = handle;
    }
    revision.value++;
  }

  void clear() {
    _handles.clear();
    revision.value++;
  }

  /// 只在测试和离线工具里用，避免跨用例残留。
  LiveSite? liveSiteFor(String id) => handleFor(id)?.liveSite;
}
