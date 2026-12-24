import 'package:livepool/core/index.dart';
import 'package:livepool/core/source_check/source_check_result_store.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_artwork_view.dart';
import 'package:livepool/domains/live/presentation/areas/category_artwork.dart';
import 'package:livepool/domains/live/presentation/areas/area_pic_mapper.dart';
import 'package:livepool/domains/live/presentation/area_rooms/area_rooms_controller.dart';
import 'package:livepool/core/network/image_cache_manager.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:livepool/core/widgets/keep_alive_wrapper.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/presentation/widgets/room_card.dart';
import 'package:livepool/domains/live/presentation/widgets/room_card_layout.dart';
import 'package:livepool/domains/live/presentation/widgets/source_check_status.dart';

class AreasRoomPage extends StatefulWidget {
  final Site site;
  final LiveArea subCategory;

  const AreasRoomPage({super.key, required this.site, required this.subCategory});

  @override
  State<AreasRoomPage> createState() => _AreasRoomPageState();
}

class _AreasRoomPageState extends State<AreasRoomPage> {
  /// 直播源检测的分类筛选，null 表示「全部」。
  final Rx<SourceCheckCategory?> _checkFilter = Rxn<SourceCheckCategory>();

  BasePageScrollAndStateBone<LiveRoom> get controller =>
      Get.find<BasePageScrollAndStateBone<LiveRoom>>(tag: areaRoomsControllerTag(widget.site, widget.subCategory));

  @override
  void initState() {
    super.initState();
    // 分区直播间列表按滚动位置自动续页；底部再给一条「没有更多」的收尾提示。
    controller.autoLoadMoreOnScroll = true;
    controller.refreshData();
  }

  @override
  void dispose() {
    _checkFilter.close();
    super.dispose();
  }

  /// 列表末尾提示：还有下一页时转圈，续到源末尾后给一行收尾文字。
  ///
  /// 底部留白和原来的网格 padding 一致，避免「回到顶部」按钮和这行字重叠。
  Widget _buildListTail(BuildContext context, {required bool hasRooms}) {
    return Obx(() {
      // 空列表由空态/筛选空态承接，这里只负责有房间时的收尾。
      if (!hasRooms) return const SizedBox(height: 80);
      final bool loading = controller.loadding.value;
      final bool hasMore = controller.canLoadMore.value;
      final theme = Theme.of(context);
      if (!hasMore && !loading) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 80),
          child: Center(
            child: Text(i18n('areas_rooms_no_more'), style: AppTextStyles.t12.copyWith(color: theme.hintColor)),
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 80),
        child: Center(
          child: loading
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: theme.colorScheme.primary),
                )
              : const SizedBox(height: 18),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final rawAreaName = widget.subCategory.areaName?.trim() ?? '';
    final areaName = rawAreaName.isEmpty ? i18n('unnamed_area') : rawAreaName;
    return KeepAliveWrapper(
      child: Scaffold(
        appBar: LivePoolAppBar(title: Text(areaName)),
        body: BasePageView<BasePageScrollAndStateBone<LiveRoom>, LiveRoom>(
          controller: controller,
          enableRefresh: true,
          enableLoadMore: true,
          customMobileBottomPadding: 85,
          customDesktopBottomPadding: 135,
          showScrollToTopBtn: SettingsService.to.page.showScrollToTopBtn.v,
          showPageSizeSelector: SettingsService.to.page.showPageSizeSelector.v,
          pageSizeOptions: SettingsService.to.page.pageSizeOptions,
          emptyBuilder: (context) => EmptyView(icon: Icons.live_tv_rounded, title: i18n('no_data'), subtitle: ''),
          contentBuilder: (context, list, scrollController) {
            return Obx(() {
              final SourceCheckResultStore checkStore = SourceCheckResultStore.instance;
              // 订阅检测结果与筛选值：检测结束或切换分类时列表立即重排。
              checkStore.revision.value;
              final SourceCheckCategory? category = checkStore.hasAnyResult ? _checkFilter.value : null;
              final List<LiveRoom> rooms = checkStore.arrange(list, category: category);
              final roomCardAppearance = SettingsService.to.roomCard.resolve();
              return Column(
                children: [
                  if (checkStore.hasAnyResult) SourceCheckCategoryFilterBar(selection: _checkFilter, rooms: list),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraint) {
                        if (rooms.isEmpty) {
                          return Center(
                            child: Text(
                              i18n('source_check_filter_empty'),
                              style: AppTextStyles.t12.copyWith(color: Theme.of(context).hintColor),
                            ),
                          );
                        }
                        final width = constraint.maxWidth;
                        final crossAxisCount = width > 1280 ? 5 : (width > 960 ? 4 : (width > 640 ? 3 : 2));
                        final spacing = SettingsService.to.theme.liveGridCrossAxisSpacing;
                        final mainAxisSpacing = SettingsService.to.theme.liveGridMainAxisSpacing;
                        final itemWidth = (width - 24 - spacing * (crossAxisCount - 1)) / crossAxisCount;
                        return CustomScrollView(
                          scrollCacheExtent: ScrollCacheExtent.pixels(width > 680 ? 480 : 320),
                          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                          controller: scrollController,
                          slivers: [
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                              sliver: SliverGrid.builder(
                                addAutomaticKeepAlives: false,
                                addRepaintBoundaries: true,
                                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: crossAxisCount,
                                  crossAxisSpacing: spacing,
                                  mainAxisSpacing: mainAxisSpacing,
                                  mainAxisExtent: RoomCardLayoutMetrics.gridMainAxisExtent(
                                    itemWidth: itemWidth,
                                    appearance: roomCardAppearance,
                                    dense: true,
                                    textScaler: MediaQuery.textScalerOf(context),
                                  ),
                                ),
                                itemCount: rooms.length,
                                itemBuilder: (context, index) {
                                  final room = rooms[index];
                                  return RoomCard(
                                    key: ValueKey('${room.platform}:${room.roomId}'),
                                    room: room,
                                    dense: true,
                                  );
                                },
                              ),
                            ),
                            SliverToBoxAdapter(child: _buildListTail(context, hasRooms: rooms.isNotEmpty)),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              );
            });
          },
        ),
        floatingActionButton: FavoriteAreaFloatingButton(area: widget.subCategory),
      ),
    );
  }
}

class FavoriteAreaFloatingButton extends StatefulWidget {
  const FavoriteAreaFloatingButton({super.key, required this.area});

  final LiveArea area;

  @override
  State<FavoriteAreaFloatingButton> createState() => _FavoriteAreaFloatingButtonState();
}

class _FavoriteAreaFloatingButtonState extends State<FavoriteAreaFloatingButton> {
  bool _busy = false;

  LiveArea get area => widget.area;

  Future<void> _toggleFavorite({required LiveArea target, required bool isFavorite}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final favorites = FavoriteRoomController.to;
    try {
      if (!isFavorite) {
        // The store caps growth per platform and answers false; without this
        // check the button would look inert at the limit.
        if (!favorites.canAddAreaOnPlatform(target.platform ?? '')) {
          ToastUtil.show(
            i18n(
              'favorite_areas_limit_reached',
              args: {'count': '${FavoriteRoomController.maxFavoriteAreasPerPlatform}'},
            ),
          );
          return;
        }
        await favorites.addAreaDurably(target);
        return;
      }

      final displayName = target.areaName?.trim().isNotEmpty == true ? target.areaName!.trim() : i18n('unnamed_area');
      final confirmed = await showDialog<bool>(
        context: context,
        useRootNavigator: false,
        builder: (dialogContext) => AlertDialog(
          scrollable: true,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          title: Text(i18n('unfollow')),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Text(i18n('unfollow_message', args: {'name': displayName})),
          ),
          actionsOverflowDirection: VerticalDirection.down,
          actionsOverflowButtonSpacing: 8,
          actions: [
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(i18n('cancel')),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(i18n('confirm')),
            ),
          ],
        ),
      );
      if (confirmed == true) await favorites.removeAreaDurably(target);
    } catch (error) {
      debugPrint('Favorite area change failed: $error');
      ToastUtil.show(i18n('favorite_changes_save_failed'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _buildAvatar(BuildContext context) {
    final theme = Theme.of(context);
    final rawAreaName = area.areaName?.trim() ?? '';
    final displayName = rawAreaName.isEmpty ? i18n('unnamed_area') : rawAreaName;
    final firstChar = String.fromCharCode(displayName.runes.first);
    final String rawPicture = AreaPicMapper.resolveCover(
      platform: area.platform,
      areaName: area.areaName,
      areaPic: area.areaPic,
    );
    final bool builtinPicture = isBuiltinAreaCover(rawPicture);
    final pictureUrl = builtinPicture ? rawPicture : normalizeNetworkImageUrl(rawPicture);
    final bool hasPic = pictureUrl.isNotEmpty;

    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(shape: BoxShape.circle, color: theme.colorScheme.primaryContainer),
      child: ClipOval(
        child: hasPic
            ? (builtinPicture
                  ? BuiltinAreaCoverTile(source: pictureUrl)
                  : CachedNetworkImage(
                      imageUrl: pictureUrl,
                      cacheKey: pictureUrl,
                      cacheManager: AppImageCacheManager.instance,
                      httpHeaders: networkImageHeaders(pictureUrl),
                      width: 32,
                      height: 32,
                      fit: BoxFit.cover,
                      alignment: categoryArtworkAlignment(pictureUrl),
                      memCacheWidth: 64,
                      // maxWidthDiskCache: 128,
                      fadeInDuration: Duration.zero,
                      fadeOutDuration: Duration.zero,
                      errorWidget: (context, _, _) {
                        return Center(
                          child: Text(
                            firstChar,
                            style: AppTextStyles.t12Bold.copyWith(color: theme.colorScheme.onPrimaryContainer),
                          ),
                        );
                      },
                    ))
            : Center(
                child: Text(
                  firstChar,
                  style: AppTextStyles.t12Bold.copyWith(color: theme.colorScheme.onPrimaryContainer),
                ),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final isFavorite = FavoriteRoomController.to.isFavoriteArea(area);
      final rawAreaName = area.areaName?.trim() ?? '';
      final displayName = rawAreaName.isEmpty ? i18n('unnamed_area') : rawAreaName;

      return Padding(
        padding: EdgeInsets.only(
          bottom: Get.width > 680
              ? 24
              : (MediaQuery.paddingOf(context).bottom > 0 ? MediaQuery.paddingOf(context).bottom : 12),
          right: 0,
        ),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeInOutCubic,
          constraints: const BoxConstraints(minHeight: 48),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.95),
            borderRadius: BorderRadius.circular(isFavorite ? 24 : 16),
            border: Border.all(
              color: isFavorite
                  ? Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.5)
                  : Theme.of(context).colorScheme.primary.withValues(alpha: 0.15),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 12, offset: const Offset(0, 4)),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(isFavorite ? 24 : 16),
            child: ColoredBox(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(isFavorite ? 24 : 16),
                onTap: _busy ? null : () => _toggleFavorite(target: area, isFavorite: isFavorite),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildAvatar(context),
                      AnimatedSize(
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeInOutCubic,
                        child: isFavorite
                            ? const SizedBox.shrink()
                            : Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const SizedBox(width: 8),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        i18n("follow"),
                                        style: Theme.of(context).textTheme.bodySmall
                                            ?.copyWith(color: Theme.of(context).hintColor, height: 1.1),
                                      ),
                                      const SizedBox(height: 1),
                                      ConstrainedBox(
                                        constraints: BoxConstraints(maxWidth: Get.width > 680 ? 120 : 80),
                                        child: Text(
                                          displayName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppTextStyles.t12Bold.copyWith(
                                            color: Theme.of(context).colorScheme.primary,
                                            height: 1.2,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    });
  }
}
