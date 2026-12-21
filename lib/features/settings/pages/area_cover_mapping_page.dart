import 'package:cached_network_image/cached_network_image.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/network/image_cache_manager.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_override_store.dart';
import 'package:livepool/domains/live/presentation/areas/area_pic_mapper.dart';
import 'package:remixicon/remixicon.dart';

/// 「映射合集」：展示精选封面库，并按平台一键替换分区板块封面。
///
/// 开启某个平台的替换后，该平台的分区板块统一使用同语义的精选封面；
/// 关闭即恢复平台自带封面，分区卡片会随开关即时重绘。
class AreaCoverMappingPage extends StatelessWidget {
  const AreaCoverMappingPage({super.key});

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
      body: ListView(
        physics: const LivePoolScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: <Widget>[
          context.buildGroupTitle(i18n('area_cover_mapping_collection_title')),
          _buildCollectionStrip(context),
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
      ),
    );
  }

  Widget _buildCollectionStrip(BuildContext context) {
    final List<({String label, String url})> collections = AreaPicMapper.curatedCollections;
    return SizedBox(
      height: 128,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        // 合集条是有限选择器：到两端必须立刻停住，不能滑进内容外的空白区。
        physics: const LivePoolBoundedScrollPhysics(),
        itemCount: collections.length,
        separatorBuilder: (BuildContext context, int index) => const SizedBox(width: 10),
        itemBuilder: (BuildContext context, int index) {
          final ({String label, String url}) item = collections[index];
          return SizedBox(
            width: 92,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox(width: 92, height: 92, child: _CollectionCover(url: item.url)),
                ),
                const SizedBox(height: 6),
                Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.t11.copyWith(fontWeight: FontWeight.w600),
                ),
              ],
            ),
          );
        },
      ),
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

  Future<void> _toggle(BuildContext context, Site site, bool enabled) async {
    await AreaCoverOverrideStore.instance.setPreferred(site.id, enabled);
    if (!context.mounted) return;
    SnackBarUtil.success(i18n(enabled ? 'area_cover_mapping_applied' : 'area_cover_mapping_restored'));
  }
}

class _CollectionCover extends StatelessWidget {
  const _CollectionCover({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    final String normalized = normalizeNetworkImageUrl(url);
    final Color placeholderColor = Theme.of(context).colorScheme.surfaceContainerLow;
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
