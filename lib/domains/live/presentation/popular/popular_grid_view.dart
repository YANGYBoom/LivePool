import 'package:remixicon/remixicon.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/glass_nav_bar.dart';
import 'package:livepool/core/source_check/source_check_result_store.dart';
import 'package:livepool/domains/live/presentation/widgets/room_card.dart';
import 'package:livepool/domains/live/presentation/widgets/night_hall_room_card.dart';
import 'package:livepool/domains/live/presentation/widgets/source_check_status.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/presentation/favorite/favorite_controller.dart';
import 'package:livepool/core/consts/app_consts.dart';
import 'package:livepool/domains/live/presentation/popular/favorite_room_rail.dart';

@visibleForTesting
double resolvePopularEmptyStateBottomInset({required bool nativeOverlayVisible, required double contentInset}) =>
    nativeOverlayVisible ? contentInset : 0;

class PopularGridView extends StatefulWidget {
  final String tag;
  const PopularGridView(this.tag, {super.key});

  @override
  State<PopularGridView> createState() => _PopularGridViewState();
}

class _PopularGridViewState extends State<PopularGridView> {
  /// 直播源检测的分类筛选，null 表示「全部」。
  final Rx<SourceCheckCategory?> _checkFilter = Rxn<SourceCheckCategory>();

  BasePageScrollAndStateBone<LiveRoom> get controller =>
      Get.find<BasePageScrollAndStateBone<LiveRoom>>(tag: widget.tag);

  @override
  void dispose() {
    _checkFilter.close();
    super.dispose();
  }

  Widget _buildFavoriteRail() {
    return Obx(() {
      final favorites = FavoriteRoomController.to;
      final visibleMenuIds = HomeMenu.mobileIds(List<String>.from(SettingsService.to.app.savedMenuIds.v));
      final FavoriteController? favoriteController = Get.isRegistered<FavoriteController>()
          ? Get.find<FavoriteController>()
          : null;
      final canOpenFavorites = visibleMenuIds.contains(HomeMenu.favorites.id) && favoriteController != null;
      // 横排跟着关注校验的增量进度走：已确认开播的房间先出来，不等最慢的一间。
      final List<LiveRoom> railSource = favoriteController?.favoriteRoomsForHomeRail ?? favorites.favoriteRooms.v;
      return FavoriteRoomRail(
        rooms: selectHomeFavoriteRailRooms(railSource, favorites.visibleHotAreasList, widget.tag),
        title: i18n('popular_following_hosts'),
        seeAllLabel: canOpenFavorites ? i18n('all') : null,
        onSeeAll: canOpenFavorites
            ? () {
                final favoriteController = Get.find<FavoriteController>();
                favoriteController.openFavoriteSiteForPlatform(widget.tag);
                favoriteController.tabBottomIndex.value = HomeMenu.favorites.index;
              }
            : null,
        onRoomTap: (room) => AppNavigator.toLiveRoomDetail(liveRoom: room),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraint) {
        final width = constraint.maxWidth;
        final crossAxisCount = width > 1280 ? 5 : (width > 960 ? 4 : (width > 640 ? 3 : 2));
        return Column(
          children: [
            // 计数只统计当前平台列表，切换平台后随列表一起变化。
            Obx(() {
              final SourceCheckResultStore store = SourceCheckResultStore.instance;
              store.revision.value;
              return SourceCheckCategoryFilterBar(
                selection: _checkFilter,
                rooms: controller.list,
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              );
            }),
            Expanded(
              child: BasePageView<BasePageScrollAndStateBone<LiveRoom>, LiveRoom>(
                controller: controller,
                showScrollToTopBtn: SettingsService.to.page.showScrollToTopBtn.v,
                pageSizeOptions: SettingsService.to.page.pageSizeOptions,
                showPageSizeSelector: SettingsService.to.page.showPageSizeSelector.v,
                emptyBuilder: (c) => Padding(
                  padding: EdgeInsets.only(
                    bottom: resolvePopularEmptyStateBottomInset(
                      nativeOverlayVisible: GlassNavBar.isSupported,
                      contentInset: GlassNavBar.contentInset,
                    ),
                  ),
                  child: FavoriteRailEmptyState(
                    rail: _buildFavoriteRail(),
                    status: AppStatusView(
                      type: AppStatusType.empty,
                      icon: RemixIcons.fire_fill,
                      title: i18n("empty_live_title"),
                      subtitle: i18n("empty_live_subtitle"),
                      buttonText: i18n('refresh'),
                      onButtonPressed: () => controller.refreshData(),
                    ),
                  ),
                ),
                contentBuilder: (context, list, scrollController) {
                  // contentBuilder 在 LayoutBuilder 中执行，不属于 BasePageView 的 Obx
                  // 依赖收集范围，这里自带 Obx 才能响应筛选与检测结果变化。
                  return Obx(() {
                    final SourceCheckResultStore checkStore = SourceCheckResultStore.instance;
                    // 订阅检测结果与筛选值：检测结束或切换分类时列表立即重排。
                    checkStore.revision.value;
                    SettingsService.to.theme.pageDesign.v;
                    final SourceCheckCategory? category = checkStore.hasAnyResult ? _checkFilter.value : null;
                    final List<LiveRoom> rooms = checkStore.arrange(list, category: category);
                    final spacing = SettingsService.to.theme.liveGridCrossAxisSpacing;
                    final mainAxisSpacing = SettingsService.to.theme.liveGridMainAxisSpacing;
                    final int featuredCount = rooms.isEmpty ? 0 : 1;
                    final int gridRoomCount = rooms.length - featuredCount;
                    final int rows = (gridRoomCount + crossAxisCount - 1) ~/ crossAxisCount;
                    // The first current-platform result gets a larger editorial card.
                    // Remaining rooms keep the existing responsive grid and card settings.
                    return CustomScrollView(
                      controller: scrollController,
                      scrollCacheExtent: ScrollCacheExtent.pixels(width > 680 ? 480 : 320),
                      semanticChildCount: rooms.length,
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      slivers: [
                        if (rooms.isEmpty && list.isNotEmpty)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
                              child: Text(
                                i18n('source_check_filter_empty'),
                                style: AppTextStyles.t12.copyWith(color: Theme.of(context).hintColor),
                              ),
                            ),
                          ),
                        SliverToBoxAdapter(child: _buildFavoriteRail()),
                        if (featuredCount > 0)
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
                            sliver: SliverToBoxAdapter(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  RepaintBoundary(
                                    child: IndexedSemantics(
                                      index: 0,
                                      child: SettingsService.to.theme.isNightHall
                                          ? NightHallRoomCard(
                                              key: ValueKey('${rooms.first.platform}:${rooms.first.roomId}'),
                                              room: rooms.first,
                                              large: true,
                                            )
                                          : RoomCard(
                                              key: ValueKey('${rooms.first.platform}:${rooms.first.roomId}'),
                                              room: rooms.first,
                                              dense: false,
                                            ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (rows > 0)
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                            sliver: SliverToBoxAdapter(
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      i18n('popular_live_streams'),
                                      style: AppTextStyles.t16Bold.copyWith(
                                        color: Theme.of(context).colorScheme.onSurface,
                                      ),
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: () => Get.toNamed(RoutePath.kSearch),
                                    style: TextButton.styleFrom(
                                      padding: EdgeInsets.zero,
                                      minimumSize: const Size(44, 36),
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          i18n('more'),
                                          style: AppTextStyles.t12.copyWith(
                                            color: Theme.of(context).colorScheme.primary,
                                          ),
                                        ),
                                        Icon(
                                          Icons.chevron_right,
                                          size: 16,
                                          color: Theme.of(context).colorScheme.primary,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (rows > 0)
                          SliverPadding(
                            padding: EdgeInsets.only(
                              left: 16,
                              right: 16,
                              top: 0,
                              bottom: 12 + GlassNavBar.contentInset,
                            ),
                            sliver: SliverList(
                              delegate: SliverChildBuilderDelegate(
                                (context, row) => Padding(
                                  padding: EdgeInsets.only(bottom: row + 1 < rows ? mainAxisSpacing : 0),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      for (var column = 0; column < crossAxisCount; column++) ...[
                                        if (column > 0) SizedBox(width: spacing),
                                        Expanded(
                                          child: row * crossAxisCount + column < gridRoomCount
                                              ? RepaintBoundary(
                                                  child: IndexedSemantics(
                                                    index: row * crossAxisCount + column + featuredCount,
                                                    child: SettingsService.to.theme.isNightHall
                                                        ? NightHallRoomCard(
                                                            key: ValueKey(
                                                              '${rooms[row * crossAxisCount + column + featuredCount].platform}:${rooms[row * crossAxisCount + column + featuredCount].roomId}',
                                                            ),
                                                            room: rooms[row * crossAxisCount + column + featuredCount],
                                                          )
                                                        : RoomCard(
                                                            key: ValueKey(
                                                              '${rooms[row * crossAxisCount + column + featuredCount].platform}:${rooms[row * crossAxisCount + column + featuredCount].roomId}',
                                                            ),
                                                            room: rooms[row * crossAxisCount + column + featuredCount],
                                                            dense: true,
                                                          ),
                                                  ),
                                                )
                                              : const SizedBox.shrink(),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                childCount: rows,
                                addAutomaticKeepAlives: false,
                                addRepaintBoundaries: false,
                                addSemanticIndexes: false,
                              ),
                            ),
                          ),
                        if (featuredCount > 0 && rows == 0)
                          SliverToBoxAdapter(child: SizedBox(height: 12 + GlassNavBar.contentInset)),
                      ],
                    );
                  });
                },
              ),
            ),
          ],
        );
      },
    );
  }
}
