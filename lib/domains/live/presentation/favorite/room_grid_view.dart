import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/glass_nav_bar.dart';
import 'package:livepool/core/platform/platform_utils.dart';
import 'package:livepool/core/source_check/source_check_result_store.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/presentation/favorite/favorite_controller.dart';
import 'package:livepool/domains/live/presentation/widgets/room_card.dart';
import 'package:livepool/domains/live/presentation/widgets/room_card_layout.dart';
import 'package:livepool/domains/live/presentation/widgets/source_check_status.dart';
import 'package:livepool/domains/live/presentation/favorite/favorite_room_list_row.dart';
import 'package:livepool/domains/live/presentation/popular/favorite_room_rail.dart';

/// 关注页分组标题：左侧状态点 + 标题 + 数量，右侧展开/收起箭头；整行可点击。
@visibleForTesting
class FavoriteSectionHeader extends StatelessWidget {
  const FavoriteSectionHeader({
    super.key,
    required this.label,
    required this.count,
    required this.liveNow,
    required this.expanded,
    required this.onToggle,
  });

  final String label;
  final int count;
  final bool liveNow;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = liveNow ? colors.primary : colors.onSurfaceVariant;
    return Padding(
      // 分组之间只靠这条上边距分家，16 px 叠加网格自身留白后
      // 一整屏几乎全是空白，压到 12 px 仍能分出层级。
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onToggle,
          child: Semantics(
            button: true,
            expanded: expanded,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.t15.copyWith(fontWeight: FontWeight.w700, color: colors.onSurface),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 24),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '$count',
                      style: AppTextStyles.t11.copyWith(color: accent, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 6),
                  AnimatedRotation(
                    turns: expanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    child: Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: colors.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

@visibleForTesting
bool shouldWrapFavoritePullToRefresh({required double viewportWidth, required bool isMobilePlatform}) {
  // A wide Android/iOS tablet still uses the touch-first home shell and must
  // keep pull-to-refresh. Width alone only selects the responsive grid; it is
  // not a reliable desktop-platform signal.
  return isMobilePlatform || viewportWidth <= 680;
}

@visibleForTesting
({List<LiveRoom> playable, List<LiveRoom> notPlayable}) groupFavoriteRoomsByPlayableStatus(Iterable<LiveRoom> rooms) {
  final playable = <LiveRoom>[];
  final notPlayable = <LiveRoom>[];
  for (final room in rooms) {
    (room.isPlayableNow ? playable : notPlayable).add(room);
  }
  return (playable: playable, notPlayable: notPlayable);
}

class RoomGridView extends StatefulWidget {
  const RoomGridView({
    super.key,
    required this.siteId,
    required this.scrollController,
    required this.displayList,
    this.emptyBuilder,
    this.groupByLiveStatus = false,
  });

  final String siteId;
  final ScrollController scrollController;
  final List<LiveRoom> displayList;
  final WidgetBuilder? emptyBuilder;

  /// 关注页要求把已开播（含录播）和未开播分成两组显示。
  final bool groupByLiveStatus;

  @override
  State<RoomGridView> createState() => _RoomGridViewState();
}

class _RoomGridViewState extends State<RoomGridView> {
  /// 直播源检测的分类筛选，null 表示「全部」。
  final Rx<SourceCheckCategory?> _checkFilter = Rxn<SourceCheckCategory>();

  FavoriteController get controller => Get.find<FavoriteController>();

  @override
  void dispose() {
    _checkFilter.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraint) {
        final width = constraint.maxWidth;
        return Obx(() {
          final SourceCheckResultStore checkStore = SourceCheckResultStore.instance;
          // 订阅检测结果与筛选值：检测结束或切换分类时列表立即重排。
          checkStore.revision.value;
          final SourceCheckCategory? category = checkStore.hasAnyResult ? _checkFilter.value : null;
          final List<LiveRoom> rooms = checkStore.arrange(widget.displayList, category: category);
          final dense = SettingsService.to.app.enableDenseFavorites.v;
          // 在 Obx 顶层订阅视图模式，切换列表/网格时整棵子树重建。
          final viewMode = SettingsService.to.app.favoriteRoomViewMode.v;
          final spacing = SettingsService.to.theme.liveGridCrossAxisSpacing;
          final mainAxisSpacing = SettingsService.to.theme.liveGridMainAxisSpacing;
          final roomCardAppearance = SettingsService.to.roomCard.resolve();
          final isVerifyingFavorites = controller.isVerifyingFavorites.value;
          final liveSectionExpanded = controller.liveSectionExpanded.value;
          final offlineSectionExpanded = controller.offlineSectionExpanded.value;
          // 手机上保持双列（与热门 / 分区一致）；旧实现在窄屏退化成单列，
          // 卡片被拉成一整屏，标题和主播名之间的留白显得特别空。
          var crossAxisCount = width > 1280 ? 4 : (width > 960 ? 3 : 2);
          if (dense) {
            crossAxisCount = width > 1280 ? 5 : (width > 960 ? 4 : (width > 640 ? 3 : 2));
          }

          Widget buildEmptyScrollable(ScrollPhysics physics) {
            return CustomScrollView(
              controller: widget.scrollController,
              physics: physics,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: widget.displayList.isEmpty
                      ? widget.emptyBuilder?.call(context) ??
                            AppStatusView(
                              type: AppStatusType.empty,
                              icon: Icons.favorite_rounded,
                              title: i18n('empty_favorite_online_title'),
                              subtitle: i18n('empty_favorite_online_subtitle'),
                            )
                      : Center(
                          child: Text(
                            i18n('source_check_filter_empty'),
                            style: AppTextStyles.t12.copyWith(color: Theme.of(context).hintColor),
                          ),
                        ),
                ),
              ],
            );
          }

          Widget buildScrollable(ScrollPhysics physics) {
            if (rooms.isEmpty) return buildEmptyScrollable(physics);

            final itemWidth = (width - 32 - spacing * (crossAxisCount - 1)) / crossAxisCount;
            final gridDelegate = SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              crossAxisSpacing: spacing,
              mainAxisSpacing: mainAxisSpacing,
              mainAxisExtent: RoomCardLayoutMetrics.gridMainAxisExtent(
                itemWidth: itemWidth,
                appearance: roomCardAppearance,
                dense: dense,
                textScaler: MediaQuery.textScalerOf(context),
              ),
            );
            RoomCard cardFor(LiveRoom room) => RoomCard(
              key: ValueKey('${room.platform}:${room.roomId}'),
              room: room,
              dense: dense,
              statusPending: isVerifyingFavorites || room.isLiveStatusPending,
              statusPendingLabel: isVerifyingFavorites
                  ? i18n('favorite_status_verifying')
                  : i18n('favorite_status_unknown'),
              // 关注页每个封面的左上角都要能看出来自哪个平台。
              forceCoverPlatformBadge: true,
            );

            // 关注页：已开播（含录播）在上，未开播在下，各带分组标题。
            //
            // 顶部头像横排只画用户手动标了「重点关注」的主播，没标就整条不出现。
            // 以前它直接把 live 全量画一遍，下面「已开播」网格再画一次，同一批
            // 主播重复两遍，页面自然显得又长又重。
            if (widget.groupByLiveStatus) {
              final statusGroups = groupFavoriteRoomsByPlayableStatus(rooms);
              final live = statusGroups.playable;
              final offline = statusGroups.notPlayable;

              Widget sectionGrid(List<LiveRoom> sectionRooms) {
                return SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverGrid.builder(
                    gridDelegate: gridDelegate,
                    itemCount: sectionRooms.length,
                    itemBuilder: (context, index) => cardFor(sectionRooms[index]),
                  ),
                );
              }

              Widget sectionList(List<LiveRoom> sectionRooms) {
                return SliverList.builder(
                  itemCount: sectionRooms.length,
                  itemBuilder: (context, index) => FavoriteRoomListRow(room: sectionRooms[index]),
                );
              }

              // 列表/网格由用户在关注页顶部切换；窄屏默认列表、宽屏默认网格，
              // 但用户显式选择后一律尊重其选择。
              final useList = viewMode == 'list';
              Widget sectionFor(List<LiveRoom> sectionRooms) => useList ? sectionList(sectionRooms) : sectionGrid(sectionRooms);

              final grouped = CustomScrollView(
                controller: widget.scrollController,
                physics: physics,
                scrollCacheExtent: ScrollCacheExtent.pixels(width > 680 ? 480 : 320),
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  // 重点关注横排：只有用户挑过主播才有，且只画挑过的那几个。
                  // 放在分组标题之前、与网格同宽，读到的是同一份已过滤列表，
                  // 切换平台/标签/搜索时不会漏出别的平台的房间。
                  Obx(() {
                    final important = selectImportantRailRooms(
                      rooms,
                      FavoriteRoomController.to.importantRoomKeys,
                    );
                    if (important.isEmpty) return const SliverToBoxAdapter(child: SizedBox.shrink());
                    return SliverToBoxAdapter(
                      child: FavoriteRoomRail(
                        rooms: important,
                        title: i18n('favorite_important_title'),
                        markImportant: true,
                        onRoomTap: (room) => AppNavigator.toLiveRoomDetail(liveRoom: room),
                      ),
                    );
                  }),
                  if (live.isNotEmpty)
                    SliverToBoxAdapter(
                      child: FavoriteSectionHeader(
                        label: i18n('online_room_title'),
                        count: live.length,
                        liveNow: true,
                        expanded: liveSectionExpanded,
                        onToggle: controller.toggleLiveSectionExpanded,
                      ),
                    ),
                  if (live.isNotEmpty && liveSectionExpanded) sectionFor(live),
                  if (offline.isNotEmpty)
                    SliverToBoxAdapter(
                      child: FavoriteSectionHeader(
                        label: i18n('favorite_offline_hosts'),
                        count: offline.length,
                        liveNow: false,
                        expanded: offlineSectionExpanded,
                        onToggle: controller.toggleOfflineSectionExpanded,
                      ),
                    ),
                  if (offline.isNotEmpty && offlineSectionExpanded) sectionFor(offline),
                  SliverToBoxAdapter(child: SizedBox(height: 12 + GlassNavBar.contentInset)),
                ],
              );
              if (!checkStore.hasAnyResult) return grouped;
              return Column(
                children: [
                  SourceCheckCategoryFilterBar(selection: _checkFilter, rooms: widget.displayList),
                  Expanded(child: grouped),
                ],
              );
            }

            final Widget grid = GridView.builder(
              padding: EdgeInsets.only(left: 16, right: 16, top: 12, bottom: 12 + GlassNavBar.contentInset),
              controller: widget.scrollController,
              physics: physics,
              scrollCacheExtent: ScrollCacheExtent.pixels(width > 680 ? 480 : 320),
              addAutomaticKeepAlives: false,
              addRepaintBoundaries: true,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              gridDelegate: gridDelegate,
              itemCount: rooms.length,
              itemBuilder: (context, index) => cardFor(rooms[index]),
            );

            if (!checkStore.hasAnyResult) return grid;
            return Column(
              children: [
                SourceCheckCategoryFilterBar(selection: _checkFilter, rooms: widget.displayList),
                Expanded(child: grid),
              ],
            );
          }

          if (!shouldWrapFavoritePullToRefresh(viewportWidth: width, isMobilePlatform: PlatformUtils.isMobile)) {
            return buildScrollable(const LivePoolScrollPhysics(parent: AlwaysScrollableScrollPhysics()));
          }

          // EasyRefresh must own the exact physics installed on the vertical
          // child. Supplying LivePoolScrollPhysics directly made Android's
          // outer ClampingScrollPhysics consume boundary movement before the
          // refresh header could observe it, so the callback existed while the
          // pull animation never armed.
          return buildFavoritePullToRefresh(
            siteId: widget.siteId,
            // 视图模式变化时换 key，避免 EasyRefresh 复用旧的列表/网格子树。
            cacheKey: viewMode,
            onRefresh: controller.refreshData,
            childBuilder: (_, physics) => buildScrollable(physics),
          );
        });
      },
    );
  }
}

@visibleForTesting
Widget buildFavoritePullToRefresh({
  required String siteId,
  required Future<void> Function() onRefresh,
  required ERChildBuilder childBuilder,
  String? cacheKey,
}) {
  return EasyRefresh.builder(
    key: ValueKey('favorite_pull_to_refresh_$siteId${cacheKey == null ? '' : '_$cacheKey'}'),
    header: MaterialHeader(
      key: ValueKey('favorite_pull_to_refresh_indicator_$siteId'),
      triggerOffset: 72,
      triggerWhenRelease: true,
      clamping: true,
    ),
    triggerAxis: Axis.vertical,
    onRefresh: onRefresh,
    childBuilder: childBuilder,
  );
}
