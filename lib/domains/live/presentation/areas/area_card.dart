import 'dart:async';
import 'dart:math' as math;

import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/presentation/areas/category_artwork.dart';
import 'package:livepool/core/network/image_cache_manager.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_artwork_view.dart';
import 'package:livepool/domains/live/presentation/areas/area_pic_mapper.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:livepool/shared/platforms/cc/cc_catalog.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';

/// Keeps the fixed category grid tall enough for both one-line labels when
/// accessibility text scaling is enabled.
///
/// The image remains square. Only the details section grows; otherwise a
/// three-column 320 px layout gives [ListTile] 72 px even when its two text
/// lines need more than 100 px at a 3x scale.
double areaCardGridMainAxisExtent(BuildContext context, double itemWidth) {
  final scaler = MediaQuery.textScalerOf(context);
  final titleStyle = AppTextStyles.t12;
  final subtitleStyle = AppTextStyles.t11;
  final titleHeight = scaler.scale(titleStyle.fontSize ?? 12) * (titleStyle.height ?? 1.25);
  final subtitleHeight = scaler.scale(subtitleStyle.fontSize ?? 11) * (subtitleStyle.height ?? 1.25);
  // Allow for paragraph pixel rounding at fractional device and text scales.
  final detailsHeight = math.max(56.0, titleHeight + subtitleHeight + 26);
  return itemWidth + detailsHeight;
}

class AreaCard extends StatefulWidget {
  const AreaCard({super.key, required this.category, this.degraded = false, this.degradedLabel});
  final LiveArea category;

  /// Whether the area currently has no live rooms.
  ///
  /// The card stays fully actionable: an empty area is still a valid entry
  /// point, it just has nothing to show right now. Defaults to false so the
  /// directory page, which lists areas rather than favourites, is unchanged.
  final bool degraded;

  /// Overrides the subtitle while [degraded] is set.
  final String? degradedLabel;

  @override
  State<AreaCard> createState() => _AreaCardState();
}

class _AreaCardState extends State<AreaCard> {
  bool _coverRequested = false;

  /// 平台给的封面加载失败后置位，改走精选映射/兜底，避免一直显示破图。
  bool _coverFailed = false;

  String _getFinalUrl() {
    // 平台开启「一键替换」时，resolveCover 会优先返回精选合集封面。
    final String resolved = AreaPicMapper.resolveCover(
      platform: widget.category.platform,
      areaName: widget.category.areaName,
      areaPic: _coverFailed ? '' : widget.category.areaPic,
    );
    if (resolved.isNotEmpty) return resolved;
    // 平台和内置图库都没图时，用该分类第一个直播间的封面兜底。
    return AreaPicMapper.getAutoCover(widget.category.platform, widget.category.areaId) ?? '';
  }

  /// 分类没有封面时，异步取该分类第一个直播间的封面，让卡片显示真实内容。
  Future<void> _ensureCoverFromRooms(String platform) async {
    if (_coverRequested) return;
    _coverRequested = true;
    try {
      final rooms = await Sites.of(platform).liveSite.getCategoryRooms(widget.category, page: 1, pageSize: 1);
      if (!mounted) return;
      final cover = rooms.map((room) => room.cover ?? '').firstWhere((url) => url.isNotEmpty, orElse: () => '');
      if (cover.isEmpty) return;
      AreaPicMapper.setAutoCover(widget.category.platform, widget.category.areaId, cover);
      setState(() {});
    } on Object {
      // 取不到就保留首字占位，不打断分类页。
    }
  }

  Widget _buildNetworkImage(String imageUrl) {
    return Obx(() {
      final epoch = SettingsService.to.cache.imageCacheEpoch.value;
      return LayoutBuilder(
        builder: (context, constraints) {
          final logicalWidth = constraints.maxWidth.isFinite ? constraints.maxWidth : 160.0;
          final cacheWidth = (logicalWidth * MediaQuery.devicePixelRatioOf(context)).round().clamp(160, 512).toInt();
          return CachedNetworkImage(
            cacheKey: epoch == 0 ? imageUrl : '$imageUrl#$epoch',
            imageUrl: imageUrl,
            httpHeaders: networkImageHeaders(imageUrl),
            cacheManager: AppImageCacheManager.instance,
            fit: BoxFit.cover,
            alignment: categoryArtworkAlignment(imageUrl),
            filterQuality: FilterQuality.low,
            memCacheWidth: cacheWidth,
            memCacheHeight: cacheWidth,
            // maxWidthDiskCache: 512,
            fadeInDuration: Duration.zero,
            fadeOutDuration: Duration.zero,
            useOldImageOnUrlChange: true,
            placeholder: (context, url) => ColoredBox(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              child: Center(
                child: Icon(
                  Icons.live_tv_rounded,
                  color: Theme.of(context).colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
                ),
              ),
            ),
            errorWidget: (context, url, error) {
              // 平台封面失效：先切到精选映射重试，仍失败则显示首字占位。
              if (!_coverFailed) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) setState(() => _coverFailed = true);
                });
              }
              return _buildInitialArtwork(context, widget.category.areaName ?? '');
            },
          );
        },
      );
    });
  }

  /// 平台没给分类封面时的占位：用分类名首字，避免整块只剩一个通用图标。
  Widget _buildInitialArtwork(BuildContext context, String name) {
    final scheme = Theme.of(context).colorScheme;
    final initial = name.isEmpty ? '·' : name.substring(0, 1);
    return ColoredBox(
      color: scheme.primaryContainer.withValues(alpha: 0.35),
      child: Center(
        child: Text(
          initial,
          style: AppTextStyles.t20.copyWith(fontWeight: FontWeight.w700, color: scheme.primary),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 「映射合集」开关切换后要立即换图，所以整张卡片订阅平台偏好。
    return Obx(() => _buildCard(context));
  }

  Widget _buildCard(BuildContext context) {
    final String rawCover = _getFinalUrl();
    final displayImageUrl = isBuiltinAreaCover(rawCover) ? rawCover : normalizeNetworkImageUrl(rawCover);
    final platform = widget.category.platform;
    if (displayImageUrl.isEmpty && platform != null && platform.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_ensureCoverFromRooms(platform));
      });
    }
    final officialEntry = CCCatalog.isOfficialEntry(widget.category);
    final rawName = widget.category.areaName?.trim() ?? '';
    final displayName = rawName.isEmpty ? i18n('unnamed_area') : rawName;
    final rawTypeName = widget.category.typeName?.trim() ?? '';
    final displayTypeName = rawTypeName.isEmpty ? i18n('no_data') : rawTypeName;
    final scheme = Theme.of(context).colorScheme;
    // A degraded card keeps its title and cover: the area still exists, only
    // its room list is empty. Dimming the whole card would wrongly imply the
    // entry is gone.
    final subtitle = widget.degraded
        ? widget.degradedLabel ?? i18n('area_no_live_now')
        : (officialEntry ? i18n('open_in_system_browser') : displayTypeName);

    final card = Card(
      margin: EdgeInsets.zero,
      color: scheme.surfaceContainerLow,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17.0)),
      child: InkWell(
        borderRadius: BorderRadius.circular(17.0),
        onTap: () {
          if (widget.category.platform == Sites.iptvSite) {
            var roomItem = LiveRoom(
              roomId: widget.category.areaId,
              title: widget.category.typeName,
              cover: '',
              nick: widget.category.areaName,
              watching: '',
              avatar: 'https://img95.699pic.com/xsj/0q/x6/7p.jpg%21/fw/700/watermark/url/L3hzai93YXRlcl9kZXRhaWwyLnBuZw/align/southeast',
              area: '',
              liveStatus: LiveStatus.live,
              status: true,
              platform: 'iptv',
            );
            AppNavigator.toLiveRoomDetail(liveRoom: roomItem);
          } else {
            AppNavigator.toCategoryDetail(site: Sites.of(widget.category.platform!), category: widget.category);
          }
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AspectRatio(
              aspectRatio: 1.0,
              child: ClipRRect(
                // Round only the top edge so the cover and the title area read
                // as one card surface, as in the 07 design reference.
                borderRadius: const BorderRadius.vertical(top: Radius.circular(17)),
                child: ColoredBox(
                  color: Theme.of(context).colorScheme.surfaceContainerHigh,
                  child: displayImageUrl.isNotEmpty
                      ? (isBuiltinAreaCover(displayImageUrl)
                            ? BuiltinAreaCoverTile(source: displayImageUrl)
                            : _buildNetworkImage(displayImageUrl))
                      : _buildInitialArtwork(context, displayName),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.left,
                          style: AppTextStyles.t12.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (officialEntry) const Icon(Icons.open_in_new_rounded, size: 14),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: AppTextStyles.t11.copyWith(
                      color: widget.degraded ? scheme.onSurfaceVariant.withValues(alpha: 0.7) : scheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    if (!widget.degraded) return card;

    // The dashed outline needs to sit above the Card's own fill, so it is
    // painted as a foreground decoration rather than a border.
    return Stack(
      children: [
        card,
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(painter: DashedRoundedBorderPainter(color: scheme.outline.withValues(alpha: 0.55))),
          ),
        ),
      ],
    );
  }
}
