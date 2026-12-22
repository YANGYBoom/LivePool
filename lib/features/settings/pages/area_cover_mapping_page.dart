import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/network/image_cache_manager.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/domain/area_cover_pack.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_artwork_view.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_override_store.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_pack_store.dart';
import 'package:remixicon/remixicon.dart';

/// 「映射合集」：展示精选封面库，并按平台一键替换分区板块封面。
///
/// 支持切换封面风格（内置原创图标 / 在线公开清单），切换后所有开启替换的
/// 平台分区卡片立即重绘；在线清单可按需刷新，失败时保留缓存。
class AreaCoverMappingPage extends StatefulWidget {
  const AreaCoverMappingPage({super.key});

  @override
  State<AreaCoverMappingPage> createState() => _AreaCoverMappingPageState();
}

class _AreaCoverMappingPageState extends State<AreaCoverMappingPage> {
  final AreaCoverPackStore _store = AreaCoverPackStore.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_store.bootstrap());
    });
  }

  /// 只列出用户在「平台显示」里开启的平台，和分区页的 Tab 保持一致。
  List<Site> _enabledSites() {
    final Map<String, Site> supported = <String, Site>{
      for (final Site site in Sites.supportSites) site.id.toLowerCase(): site,
    };
    final List<String> enabledIds = Get.isRegistered<FavoriteRoomController>()
        ? List<String>.from(FavoriteRoomController.to.hotAreasList)
        : supported.keys.toList();
    final List<Site> result = <Site>[];
    final Set<String> seen = <String>{};
    for (final String raw in enabledIds) {
      final String id = raw.trim().toLowerCase();
      if (id.isEmpty || id == Sites.allSite || !seen.add(id)) continue;
      final Site? site = supported[id];
      if (site != null) result.add(site);
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final List<Site> sites = _enabledSites();
    return Scaffold(
      appBar: AppBar(title: Text(i18n('area_cover_mapping_title')), centerTitle: true, elevation: 0),
      body: Obx(() {
        final List<AreaCoverPack> packs = _store.packs;
        final AreaCoverPack active = _store.activePack;
        final List<AreaCoverEntry> entries = active.previewEntries;
        return ListView(
          physics: const LivePoolScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          children: <Widget>[
            context.buildGroupTitle(i18n('area_cover_pack_section_title')),
            _buildPackStrip(context, packs),
            const SizedBox(height: 10),
            _buildPackInfo(context, active),
            const SizedBox(height: 10),
            _buildOnlineRow(context),
            const SizedBox(height: 6),
            Text(
              i18n('area_cover_pack_copyright_note'),
              style: AppTextStyles.t11.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 22),
            context.buildGroupTitle(i18n('area_cover_mapping_collection_title')),
            _buildCollectionGrid(context, entries),
            const SizedBox(height: 10),
            Text(
              i18n('area_cover_mapping_collection_hint'),
              style: AppTextStyles.t12.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 24),
            context.buildGroupTitle(i18n('area_cover_mapping_platform_title')),
            // 每个平台条目自带 Obx 订阅开关状态；这里不能再套一层 Obx，
            // 否则外层 builder 没有读取任何可观察变量，GetX 会直接报错。
            _buildPlatformCard(context, sites),
          ],
        );
      }),
    );
  }

  Widget _buildPackStrip(BuildContext context, List<AreaCoverPack> packs) {
    final ThemeData theme = Theme.of(context);
    final String activeId = _store.activePackId;
    return SizedBox(
      height: 156,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        // 风格条是有限选择器：到两端必须立刻停住，不能滑进内容外的空白区。
        physics: const LivePoolBoundedScrollPhysics(),
        itemCount: packs.length,
        separatorBuilder: (BuildContext context, int index) => const SizedBox(width: 10),
        itemBuilder: (BuildContext context, int index) {
          final AreaCoverPack pack = packs[index];
          final bool selected = pack.id == activeId;
          final List<AreaCoverEntry> previews = pack.previewEntries.take(3).toList(growable: false);
          return Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => _selectPack(context, pack),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: 132,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: selected
                        ? theme.colorScheme.primary
                        : theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
                    width: selected ? 1.6 : 1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        for (final AreaCoverEntry entry in previews)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: AspectRatio(
                                aspectRatio: 1,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: _CoverPreview(source: entry.cover),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const Spacer(),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            pack.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.t13.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                        if (selected) Icon(Remix.checkbox_circle_fill, size: 16, color: theme.colorScheme.primary),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      pack.builtin ? i18n('area_cover_pack_builtin') : i18n('area_cover_pack_online'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.t11.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildPackInfo(BuildContext context, AreaCoverPack pack) {
    final ThemeData theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerLow, borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  pack.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.t14.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                i18n('area_cover_pack_license', args: <String, String>{'value': pack.license}),
                style: AppTextStyles.t11.copyWith(color: theme.colorScheme.primary, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          if (pack.description.isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(pack.description, style: AppTextStyles.t12.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ],
          const SizedBox(height: 4),
          Text(
            i18n('area_cover_pack_author', args: <String, String>{'value': pack.author}),
            style: AppTextStyles.t11.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          if (pack.sourceUrl.isNotEmpty) ...<Widget>[
            const SizedBox(height: 2),
            Text(
              i18n('area_cover_pack_source', args: <String, String>{'value': pack.sourceUrl}),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.t11.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildOnlineRow(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool refreshing = _store.refreshing;
    final DateTime? updatedAt = _store.lastUpdated;
    final String status = updatedAt == null
        ? i18n('area_cover_pack_not_updated')
        : i18n('area_cover_pack_updated_at', args: <String, String>{'time': _formatTime(updatedAt)});
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            status,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.t12.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          onPressed: refreshing ? null : () => _refreshOnline(context),
          style: OutlinedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          icon: refreshing
              ? SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: theme.colorScheme.primary),
                )
              : const Icon(Remix.refresh_line, size: 16),
          label: Text(i18n(refreshing ? 'area_cover_pack_refreshing' : 'area_cover_pack_refresh')),
        ),
      ],
    );
  }

  Widget _buildCollectionGrid(BuildContext context, List<AreaCoverEntry> entries) {
    if (entries.isEmpty) {
      return Text(
        i18n('area_cover_mapping_empty'),
        style: AppTextStyles.t12.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      );
    }
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        const double spacing = 10;
        const int columns = 4;
        final double tileWidth = (constraints.maxWidth - spacing * (columns - 1)) / columns;
        final double labelHeight = MediaQuery.textScalerOf(context).scale(12) * 1.3 + 10;
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          itemCount: entries.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: spacing,
            crossAxisSpacing: spacing,
            mainAxisExtent: tileWidth + labelHeight,
          ),
          itemBuilder: (BuildContext context, int index) {
            final AreaCoverEntry entry = entries[index];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                AspectRatio(
                  aspectRatio: 1,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: _CoverPreview(source: entry.cover),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  entry.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.t11.copyWith(fontWeight: FontWeight.w600),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildPlatformCard(BuildContext context, List<Site> sites) {
    if (sites.isEmpty) {
      return Text(
        i18n('area_cover_mapping_empty'),
        style: AppTextStyles.t12.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      );
    }
    return context.buildModernCard(<Widget>[for (final Site site in sites) _buildPlatformTile(context, site)]);
  }

  Widget _buildPlatformTile(BuildContext context, Site site) {
    final ThemeData theme = Theme.of(context);
    final AreaCoverOverrideStore store = AreaCoverOverrideStore.instance;
    return Obx(() {
      final bool enabled = store.prefersCurated(site.id);
      return ListTile(
        horizontalTitleGap: 12,
        minLeadingWidth: 0,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        leading: CircleAvatar(
          radius: 18,
          backgroundColor: theme.colorScheme.primaryContainer,
          child: Text(
            site.name.isEmpty ? '·' : site.name.substring(0, 1),
            style: AppTextStyles.t13.copyWith(fontWeight: FontWeight.w700, color: theme.colorScheme.onPrimaryContainer),
          ),
        ),
        title: Text(
          site.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyles.t15.copyWith(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          i18n(enabled ? 'area_cover_mapping_applied' : 'area_cover_mapping_original'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyles.t12.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        trailing: FilledButton.tonal(
          onPressed: () => _toggle(context, site, !enabled),
          style: FilledButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 14),
          ),
          child: Text(i18n(enabled ? 'area_cover_mapping_restore' : 'area_cover_mapping_replace')),
        ),
      );
    });
  }

  Future<void> _selectPack(BuildContext context, AreaCoverPack pack) async {
    final bool ok = await _store.selectPack(pack.id);
    if (!context.mounted || !ok) return;
    SnackBarUtil.success(i18n('area_cover_pack_switched'));
  }

  Future<void> _refreshOnline(BuildContext context) async {
    final bool ok = await _store.refreshOnline(silent: true);
    if (!context.mounted) return;
    if (ok) {
      SnackBarUtil.success(i18n('area_cover_pack_refresh_success'));
    } else {
      SnackBarUtil.error(i18n('area_cover_pack_refresh_failed'));
    }
  }

  Future<void> _toggle(BuildContext context, Site site, bool enabled) async {
    await AreaCoverOverrideStore.instance.setPreferred(site.id, enabled);
    if (!context.mounted) return;
    SnackBarUtil.success(i18n(enabled ? 'area_cover_mapping_applied' : 'area_cover_mapping_restored'));
  }

  static String _formatTime(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}';
  }
}

class _CoverPreview extends StatelessWidget {
  const _CoverPreview({required this.source});

  final String source;

  @override
  Widget build(BuildContext context) {
    if (isBuiltinAreaCover(source)) return BuiltinAreaCoverTile(source: source);
    final String normalized = normalizeNetworkImageUrl(source);
    final Color placeholderColor = Theme.of(context).colorScheme.surfaceContainerLow;
    if (normalized.isEmpty) {
      return ColoredBox(
        color: placeholderColor,
        child: Icon(Remix.image_line, color: Theme.of(context).hintColor),
      );
    }
    return CachedNetworkImage(
      imageUrl: normalized,
      httpHeaders: networkImageHeaders(normalized),
      cacheManager: AppImageCacheManager.instance,
      fit: BoxFit.cover,
      fadeInDuration: Duration.zero,
      fadeOutDuration: Duration.zero,
      memCacheWidth: 240,
      placeholder: (BuildContext context, String url) => ColoredBox(color: placeholderColor),
      errorWidget: (BuildContext context, String url, Object error) => ColoredBox(
        color: placeholderColor,
        child: Icon(Remix.image_line, color: Theme.of(context).hintColor),
      ),
    );
  }
}
