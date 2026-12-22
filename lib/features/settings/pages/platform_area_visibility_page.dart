import 'dart:async';

import 'package:livepool/core/index.dart';
import 'package:livepool/core/models/live_category.dart';
import 'package:livepool/domains/live/data/area_visibility_store.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_tab.dart';
import 'package:remixicon/remixicon.dart';

/// 打开的分区排在最上面，关闭的沉到下面；两组内部保持目录原有顺序。
List<LiveArea> sortAreasVisibleFirst(List<LiveArea> areas, Set<String> hiddenKeys) {
  final List<LiveArea> visible = <LiveArea>[];
  final List<LiveArea> hidden = <LiveArea>[];
  for (final LiveArea area in areas) {
    final String key = area.identityKey ?? '';
    if (key.isEmpty || hiddenKeys.contains(key)) {
      hidden.add(area);
    } else {
      visible.add(area);
    }
  }
  return <LiveArea>[...visible, ...hidden];
}

/// 「我的 → 直播平台分区管理」。
///
/// 只做一件事：按平台列出该平台当前目录里的全部分区，并允许逐项隐藏。
/// 平台列表与分区页用的是同一份 `Sites().availableSites()`，所以用户看到的
/// 顺序、平台名、插件平台都和分区页一致；分区是展开时才去拉的，避免进页面
/// 就把所有平台的插件目录都请求一遍。
class _AreaCacheEntry {
  const _AreaCacheEntry(this.areas, this.loadedAt);

  final List<LiveArea> areas;
  final DateTime loadedAt;
}

/// 平台目录直到下一次进页面通常不变；跨页面保留一份短 TTL 缓存，
/// 二次进入分区管理不必把 10+ 个平台的目录重新拉一遍。
final Map<String, _AreaCacheEntry> _areaCache = <String, _AreaCacheEntry>{};
const Duration _areaCacheTtl = Duration(minutes: 5);

class PlatformAreaVisibilityPage extends StatefulWidget {
  const PlatformAreaVisibilityPage({super.key});

  @override
  State<PlatformAreaVisibilityPage> createState() => _PlatformAreaVisibilityPageState();
}

class _PlatformAreaVisibilityPageState extends State<PlatformAreaVisibilityPage> {
  late final List<Site> _sites = Sites().availableSites();
  final Map<String, List<LiveArea>> _areas = <String, List<LiveArea>>{};
  final Map<String, bool> _loading = <String, bool>{};
  final Map<String, Future<void>> _loads = <String, Future<void>>{};
  final Set<String> _expanded = <String>{};
  final Set<String> _loadFailed = <String>{};
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;
  String _query = '';
  bool _bulkBusy = false;

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    final String next = value.trim().toLowerCase();
    if (next == _query) return;
    _searchDebounce?.cancel();
    setState(() => _query = next);
    if (next.isEmpty) return;
    // 搜索要跨平台匹配：把还没拉过的平台目录一并补上。输入时防抖，避免每个
    // 字符都触发一轮并发请求；并发上限由 _loadSites 控制。
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted || _query.isEmpty) return;
      unawaited(_loadSites(_sites));
    });
  }

  bool _areaMatches(LiveArea area, String query) {
    if (query.isEmpty) return true;
    final String name = (area.areaName ?? '').toLowerCase();
    final String group = (area.typeName ?? '').toLowerCase();
    return name.contains(query) || group.contains(query);
  }

  /// 搜索时该平台下命中的分区；平台名本身命中时返回全部分区。
  List<LiveArea> _searchMatches(Site site) {
    final List<LiveArea> areas = _areas[site.id] ?? const <LiveArea>[];
    if (_query.isEmpty) return areas;
    if (platformDisplayName(site.id).toLowerCase().contains(_query)) return areas;
    return areas.where((LiveArea area) => _areaMatches(area, _query)).toList();
  }

  /// 同一平台同时只跑一个请求；调用方 await 到的是同一个 Future。
  Future<void> _load(Site site, {bool force = false}) {
    final Future<void>? inFlight = _loads[site.id];
    if (inFlight != null) return inFlight;
    if (!force && !_loadFailed.contains(site.id)) {
      final _AreaCacheEntry? cached = _areaCache[site.id];
      if (cached != null && DateTime.now().difference(cached.loadedAt) < _areaCacheTtl) {
        _areas.putIfAbsent(site.id, () => cached.areas);
        return Future<void>.value();
      }
    }
    final Future<void> future = _fetchAreas(site).whenComplete(() {
      _loads.remove(site.id);
    });
    _loads[site.id] = future;
    return future;
  }

  Future<void> _fetchAreas(Site site) async {
    if (mounted) setState(() => _loading[site.id] = true);
    List<LiveArea> areas = <LiveArea>[];
    bool failed = false;
    try {
      final List<LiveCategory> categories = await site.liveSite.getCategores(1, 1000);
      final Set<String> seen = <String>{};
      for (final LiveCategory category in categories) {
        for (final LiveArea area in category.children) {
          final String key = area.identityKey ?? '';
          if (key.isEmpty || !seen.add(key)) continue;
          areas.add(area);
        }
      }
      areas = _labelDuplicates(areas);
      // 平台目录里可能有新出现的分区：该平台若处于「关闭所有」状态，
      // 这些新分区也要算作关闭，不能默认显示出来。
      await AreaVisibilityStore.instance.reconcile(
        site.id,
        areas.map((LiveArea area) => area.identityKey ?? '').where((String key) => key.isNotEmpty),
      );
    } catch (error) {
      debugPrint('load areas for ${site.id} failed: $error');
      areas = <LiveArea>[];
      failed = true;
    }
    if (!failed) {
      _areaCache[site.id] = _AreaCacheEntry(areas, DateTime.now());
    }
    if (!mounted) return;
    setState(() {
      _areas[site.id] = areas;
      _loading[site.id] = false;
      if (failed) {
        _loadFailed.add(site.id);
      } else {
        _loadFailed.remove(site.id);
      }
    });
  }

  /// 有限并发拉目录：一键关闭/搜索时不再同时打十几个平台接口。
  Future<void> _loadSites(Iterable<Site> sites, {bool force = false, int limit = 3}) async {
    final List<Site> queue = sites.toList();
    final int workers = limit.clamp(1, queue.isEmpty ? 1 : queue.length);
    await Future.wait<List<void>>(
      List.generate(workers, (_) async {
        final List<void> results = <void>[];
        while (queue.isNotEmpty) {
          results.add(await _load(queue.removeAt(0), force: force));
        }
        return results;
      }),
    );
  }

  /// 一键关闭所有平台的全部分区：先补齐还没加载（或之前加载失败）的目录，
  /// 再按各平台当前分区列表整体写入隐藏配置。
  Future<void> _hideAllAreas() async {
    if (_bulkBusy) return;
    setState(() => _bulkBusy = true);
    try {
      // 之前只有失败的平台才强制重拉；这里把并发压到 3，避免一次性打满接口。
      final Iterable<Site> retry = _sites.where((Site site) => _loadFailed.contains(site.id));
      await _loadSites(_sites);
      await _loadSites(retry, force: true);
      int hidden = 0;
      bool skipped = false;
      for (final Site site in _sites) {
        final List<LiveArea>? areas = _areas[site.id];
        final Iterable<String> keys = (areas ?? const <LiveArea>[])
            .map((LiveArea area) => area.identityKey ?? '')
            .where((String key) => key.isNotEmpty);
        if (keys.isEmpty) {
          if (_loadFailed.contains(site.id) || areas == null) skipped = true;
          continue;
        }
        await AreaVisibilityStore.instance.hideAll(site.id, keys);
        hidden += keys.length;
      }
      if (!mounted) return;
      setState(() {});
      _showMessage(
        skipped
            ? i18nOr(
                'platform_area_visibility_bulk_partial',
                '部分平台加载失败，已关闭其余 {count} 个分区',
              ).replaceAll('{count}', '$hidden')
            : i18nOr('platform_area_visibility_bulk_closed', '已关闭全部 {count} 个分区').replaceAll('{count}', '$hidden'),
      );
    } finally {
      if (mounted) setState(() => _bulkBusy = false);
    }
  }

  /// 一键打开所有平台的全部分区：清空所有已知平台（含当前未启用但可能残留配置的
  /// 内置/插件平台）的隐藏记录。
  Future<void> _openAllAreas() async {
    if (_bulkBusy) return;
    setState(() => _bulkBusy = true);
    try {
      final Set<String> ids = <String>{
        ..._sites.map((Site site) => site.id),
        ...Sites.supportSites.map((Site site) => site.id),
      };
      await AreaVisibilityStore.instance.showAllPlatforms(ids);
      if (!mounted) return;
      setState(() {});
      _showMessage(i18nOr('platform_area_visibility_bulk_opened', '已打开所有平台分区'));
    } finally {
      if (mounted) setState(() => _bulkBusy = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  /// 同名分区补上父分组名，和管理页之外的展示规则保持一致。
  List<LiveArea> _labelDuplicates(List<LiveArea> areas) {
    final Map<String, int> counts = <String, int>{};
    for (final LiveArea area in areas) {
      final String name = (area.areaName ?? '').trim();
      counts[name] = (counts[name] ?? 0) + 1;
    }
    return areas.map((LiveArea area) {
      final String name = (area.areaName ?? '').trim();
      final String group = (area.typeName ?? '').trim();
      if ((counts[name] ?? 0) < 2 || group.isEmpty || group == name) return area;
      return LiveArea(
        platform: area.platform,
        areaType: area.areaType,
        typeName: area.typeName,
        areaId: area.areaId,
        areaName: '$group · $name',
        areaPic: area.areaPic,
        shortName: area.shortName,
      );
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final List<Site> sites = _sites;
    final bool searching = _query.isNotEmpty;
    // 搜索时只展示有命中的平台；目录还没拉完的展示加载中。
    final List<Site> visibleSites = searching
        ? sites.where((Site site) => _searchMatches(site).isNotEmpty || _loading[site.id] == true).toList()
        : sites;
    final bool anyLoading = searching && sites.any((Site site) => _loading[site.id] == true);
    return Scaffold(
      appBar: LivePoolAppBar(title: Text(i18nOr('platform_area_visibility', '直播平台分区管理'))),
      body: sites.isEmpty
          ? AppStatusView(
              type: AppStatusType.empty,
              title: i18nOr('platform_area_visibility_empty', '还没有启用的直播平台'),
              subtitle: i18nOr('platform_area_visibility_empty_desc', '在「平台设置」里启用平台后，这里会列出它们的分区'),
            )
          : Column(
              children: [
                _buildSearchField(),
                _buildBulkActions(),
                if (_bulkBusy) const LinearProgressIndicator(minHeight: 2),
                Expanded(
                  child: visibleSites.isEmpty && !anyLoading
                      ? AppStatusView(
                          type: AppStatusType.empty,
                          title: i18nOr('platform_area_visibility_search_empty', '没有找到匹配的分区'),
                          subtitle: i18nOr('platform_area_visibility_search_empty_desc', '换个关键词试试'),
                        )
                      : ListView.builder(
                          physics: const LivePoolScrollPhysics(),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          itemCount: visibleSites.length,
                          itemBuilder: (BuildContext context, int index) => _buildPlatformCard(visibleSites[index]),
                        ),
                ),
              ],
            ),
    );
  }

  Widget _buildSearchField() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: TextField(
        controller: _searchController,
        onChanged: _onQueryChanged,
        textInputAction: TextInputAction.search,
        style: AppTextStyles.t13,
        decoration: InputDecoration(
          isDense: true,
          hintText: i18nOr('platform_area_visibility_search_hint', '搜索分区或平台'),
          hintStyle: AppTextStyles.t13.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
          prefixIcon: const Icon(Remix.search_line, size: 20),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  tooltip: i18nOr('clear', '清空'),
                  icon: const Icon(Remix.close_line, size: 18),
                  onPressed: () {
                    _searchController.clear();
                    _onQueryChanged('');
                  },
                ),
          filled: true,
          fillColor: Theme.of(context).colorScheme.surfaceContainerLow,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        ),
      ),
    );
  }

  Widget _buildBulkActions() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _bulkBusy ? null : _hideAllAreas,
              icon: const Icon(Remix.eye_off_line, size: 18),
              label: Text(i18nOr('platform_area_visibility_close_all', '关闭所有')),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _bulkBusy ? null : _openAllAreas,
              icon: const Icon(Remix.eye_line, size: 18),
              label: Text(i18nOr('platform_area_visibility_open_all', '打开所有')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlatformCard(Site site) {
    final String platformId = site.id;
    final bool searching = _query.isNotEmpty;
    final bool loading = _loading[platformId] == true;
    final List<LiveArea>? areas = _areas[platformId];
    final List<LiveArea> matched = searching ? _searchMatches(site) : (areas ?? const <LiveArea>[]);
    // 搜索时命中的平台自动展开、只列出命中的分区；不搜索时按用户手动展开。
    final bool expanded = searching ? (matched.isNotEmpty || loading) : _expanded.contains(platformId);
    final Set<String> hiddenKeys = AreaVisibilityStore.instance.hiddenFor(platformId);
    final int hiddenCount = hiddenKeys.length;
    final bool allHidden =
        areas != null &&
        areas.isNotEmpty &&
        areas
            .map((LiveArea area) => area.identityKey ?? '')
            .where((String key) => key.isNotEmpty)
            .every(hiddenKeys.contains);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            ListTile(
              leading: PlatformLogoAsset(asset: Sites.logoForId(platformId), size: 28),
              title: Text(
                platformDisplayName(platformId),
                style: AppTextStyles.t14.copyWith(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                searching
                    ? i18nOr(
                        'platform_area_visibility_search_matches',
                        '匹配 {count} 个分区',
                      ).replaceAll('{count}', '${matched.length}')
                    : hiddenCount == 0
                    ? i18nOr('platform_area_visibility_all', '全部分区显示中')
                    : i18nOr(
                        'platform_area_visibility_hidden',
                        '已隐藏 $hiddenCount 个分区',
                      ).replaceAll('{count}', '$hiddenCount'),
                style: AppTextStyles.t12.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
              trailing: searching ? null : Icon(expanded ? Remix.arrow_up_s_line : Remix.arrow_down_s_line),
              onTap: searching
                  ? null
                  : () {
                      setState(() {
                        if (expanded) {
                          _expanded.remove(platformId);
                        } else {
                          _expanded.add(platformId);
                        }
                      });
                      if (!expanded) unawaited(_load(site));
                    },
            ),
            if (expanded) ...[
              const Divider(height: 1),
              if (loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Center(
                    child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                  ),
                )
              else if (areas == null || areas.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 16),
                  child: Text(
                    i18nOr('platform_area_visibility_platform_empty', '该平台暂时没有返回分区'),
                    style: AppTextStyles.t12.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                )
              else ...[
                if (!searching)
                  Padding(
                    padding: const EdgeInsets.only(right: 4, top: 2),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: allHidden
                              ? null
                              : () async {
                                  final Iterable<String> keys = areas
                                      .map((LiveArea area) => area.identityKey ?? '')
                                      .where((String key) => key.isNotEmpty);
                                  await AreaVisibilityStore.instance.hideAll(platformId, keys);
                                  if (mounted) setState(() {});
                                },
                          child: Text(i18nOr('platform_area_visibility_close_all', '关闭所有')),
                        ),
                        TextButton(
                          onPressed: hiddenCount == 0
                              ? null
                              : () async {
                                  await AreaVisibilityStore.instance.showAll(platformId);
                                  if (mounted) setState(() {});
                                },
                          child: Text(i18nOr('platform_area_visibility_open_all', '打开所有')),
                        ),
                      ],
                    ),
                  ),
                for (final LiveArea area in sortAreasVisibleFirst(matched, hiddenKeys))
                  _buildAreaRow(platformId, area, allAreas: areas),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildAreaRow(String platformId, LiveArea area, {required List<LiveArea> allAreas}) {
    final String? key = area.identityKey;
    if (key == null) return const SizedBox.shrink();
    final bool visible = !AreaVisibilityStore.instance.hiddenFor(platformId).contains(key);
    final String name = (area.areaName ?? '').trim();
    final String group = (area.typeName ?? '').trim();
    return SwitchListTile.adaptive(
      dense: true,
      value: visible,
      title: Text(
        name.isEmpty ? i18nOr('unnamed_area', '未命名分区') : name,
        style: AppTextStyles.t13,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: group.isEmpty || group == name
          ? null
          : Text(
              group,
              style: AppTextStyles.t11.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
      onChanged: (bool value) async {
        final AreaVisibilityStore store = AreaVisibilityStore.instance;
        await store.setHidden(platformId, key, hidden: !value);
        // 逐个关到最后一项时也记为「整体关闭」，推荐/热门等入口据此停止露出
        // 该平台房间；否则这些入口拿不到分区 id，没法判断房间属于哪个分区。
        if (!store.hasHideAllMarker(platformId)) {
          final Set<String> hiddenKeys = store.hiddenFor(platformId);
          final Iterable<String> keys = allAreas
              .map((LiveArea area) => area.identityKey ?? '')
              .where((String item) => item.isNotEmpty);
          if (keys.isNotEmpty && keys.every(hiddenKeys.contains)) {
            await store.hideAll(platformId, keys);
          }
        }
        if (mounted) setState(() {});
      },
    );
  }
}
