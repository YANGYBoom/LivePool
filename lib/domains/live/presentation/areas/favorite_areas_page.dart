import 'dart:async';

import 'package:flutter_reorderable_grid_view/widgets/reorderable_builder.dart';
import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:waterfall_flow/waterfall_flow.dart';
import 'package:livepool/domains/live/presentation/areas/area_card.dart';
import 'package:livepool/domains/live/presentation/areas/favorite_areas_controller.dart';
import 'package:livepool/domains/live/presentation/areas/area_liveness_controller.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_dropdown_selector.dart';

class FavoriteAreasPage extends GetView<FavoriteAreasController> {
  const FavoriteAreasPage({super.key});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraint) {
        final width = constraint.maxWidth;
        final crossAxisCount = width > 1280 ? 9 : (width > 960 ? 7 : (width > 640 ? 5 : 3));
        return Scaffold(
          appBar: LivePoolAppBar(
            title: Text(i18n("favorite_areas")),
            actions: [
              Obx(() {
                // Reordering is per platform, so the aggregate tab has nothing
                // stable to write and must not offer the mode at all.
                if (!controller.canReorder(controller.selectedSiteId.value)) {
                  return const SizedBox.shrink();
                }
                return TextButton(
                  key: const ValueKey('favorite-areas-edit'),
                  onPressed: controller.toggleEditing,
                  child: Text(
                    controller.isEditing.v
                        ? i18n('favorite_areas_done')
                        : i18n('favorite_areas_edit'),
                    style: AppTextStyles.t14.copyWith(
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                );
              }),
            ],
          ),
          body: Obx(() {
            final sites = Sites().availableSites(containsAll: true).toList(growable: false);
            return _FavoriteAreaSiteTabs(
              key: ValueKey(sites.map((site) => site.id).join('|')),
              controller: controller,
              sites: sites,
              crossAxisCount: crossAxisCount,
            );
          }),
        );
      },
    );
  }
}

@visibleForTesting
int resolveFavoriteAreaSiteIndex({
  required List<String> siteIds,
  required String selectedSiteId,
  required int fallback,
}) {
  if (siteIds.isEmpty) return 0;
  final selected = siteIds.indexOf(selectedSiteId);
  return selected >= 0 ? selected : fallback.clamp(0, siteIds.length - 1).toInt();
}

class _FavoriteAreaSiteTabs extends StatefulWidget {
  const _FavoriteAreaSiteTabs({super.key, required this.controller, required this.sites, required this.crossAxisCount});

  final FavoriteAreasController controller;
  final List<Site> sites;
  final int crossAxisCount;

  @override
  State<_FavoriteAreaSiteTabs> createState() => _FavoriteAreaSiteTabsState();
}

class _FavoriteAreaSiteTabsState extends State<_FavoriteAreaSiteTabs> with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  /// The last index handed to the controller.
  ///
  /// The dropdown animates through [TabController] and a horizontal swipe drives
  /// the same controller, so both paths settle here. Committing only on a change
  /// keeps intermediate ticks from publishing while a finger is still moving.
  int _lastCommittedIndex = -1;

  @override
  void initState() {
    super.initState();
    final initialIndex = resolveFavoriteAreaSiteIndex(
      siteIds: widget.sites.map((site) => site.id).toList(growable: false),
      selectedSiteId: widget.controller.selectedSiteId.value,
      fallback: widget.controller.tabSiteIndex.value,
    );
    _tabController = TabController(
      length: widget.sites.length,
      initialIndex: initialIndex,
      vsync: this,
      animationDuration: livePoolTabTransitionDuration,
    )..addListener(_handleTabChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _commitSettledIndex(initialIndex);
      }
    });
  }

  void _handleTabChanged() {
    if (_tabController.indexIsChanging) return;
    final animationValue = _tabController.animation?.value ?? _tabController.index.toDouble();
    if ((animationValue - _tabController.index).abs() > 0.001) return;
    _commitSettledIndex(_tabController.index);
  }

  void _commitSettledIndex(int index) {
    if (index == _lastCommittedIndex) return;
    _lastCommittedIndex = index;
    widget.controller.selectSite(index, widget.sites[index].id);
  }

  @override
  void dispose() {
    _tabController.removeListener(_handleTabChanged);
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        PlatformDropdownSelector(sites: widget.sites, controller: _tabController),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            physics: const LivePoolBoundedScrollPhysics(),
            children: widget.sites
                .map((site) => _buildTabView(context, widget.controller, widget.crossAxisCount, site.id))
                .toList(growable: false),
          ),
        ),
      ],
    );
  }

  Widget _buildTabView(BuildContext context, FavoriteAreasController controller, int crossAxisCount, String siteId) {
    return Obx(() {
      // 分区显隐设置变了要重新投影：被隐藏的分区不再作为入口出现。
      controller.visibilityRevision.value;
      // 探测结果变了要把降级样式刷上去；没有这行，卡片会一直停在旧状态。
      controller.liveness.revision.value;
      final List<LiveArea> areas = controller.visibleAreasFor(siteId);
      if (areas.isEmpty) {
        return EmptyView(icon: Remix.apps_2_line, title: i18n("empty_areas_title"), subtitle: '');
      }
      return _FavoriteAreaGrid(
        siteId: siteId,
        areas: areas,
        crossAxisCount: crossAxisCount,
        controller: controller,
        liveness: controller.liveness,
        editing: controller.isEditing.v && controller.canReorder(siteId),
      );
    });
  }
}

/// One platform's favourite areas, with an optional drag-to-reorder mode.
class _FavoriteAreaGrid extends StatelessWidget {
  const _FavoriteAreaGrid({
    required this.siteId,
    required this.areas,
    required this.crossAxisCount,
    required this.controller,
    required this.liveness,
    required this.editing,
  });

  final String siteId;
  final List<LiveArea> areas;
  final int crossAxisCount;
  final FavoriteAreasController controller;
  final AreaLivenessController liveness;
  final bool editing;

  @override
  Widget build(BuildContext context) {
    final spacing = SettingsService.to.theme.crossAxisSpacing.v;
    final mainAxisSpacing = SettingsService.to.theme.mainAxisSpacing.v;

    // Probing is skipped while editing: the grid rebuilds on every drag
    // frame, and a reorder is not a reason to re-ask the platform anything.
    if (!editing) liveness.probeAll(areas);

    final cards = <Widget>[
      for (final area in areas)
        _EditableAreaCard(
          // The identity key is stable across refreshes; the list index is not.
          key: ValueKey(area.identityKey ?? '$siteId:${area.areaId}'),
          area: area,
          degraded: liveness.stateOf(area) == AreaLiveness.noLive,
          editing: editing,
          onRemove: (host) => unawaited(_remove(host, area)),
        ),
    ];

    if (!editing) {
      return WaterfallFlow.builder(
        key: PageStorageKey('favorite_areas_$siteId'),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        physics: const LivePoolScrollPhysics(),
        gridDelegate: SliverWaterfallFlowDelegateWithFixedCrossAxisCount(
          lastChildLayoutTypeBuilder: (index) => LastChildLayoutType.none,
          crossAxisCount: crossAxisCount,
          crossAxisSpacing: spacing,
          mainAxisSpacing: mainAxisSpacing,
        ),
        itemCount: areas.length,
        itemBuilder: (context, index) => cards[index],
      );
    }

    // Reorder mode needs a uniform extent: the waterfall delegates lay out at
    // intrinsic heights, and a mid-drag insert against an unknown extent jumps.
    return LayoutBuilder(
      builder: (context, constraints) {
        // Resolved once per build so a card unmounted mid-gesture still has a
        // stable host to report failures to.
        final messenger = ScaffoldMessenger.maybeOf(context);
        final itemWidth = (constraints.maxWidth - 12 - spacing * (crossAxisCount - 1)) / crossAxisCount;
        final extent = areaCardGridMainAxisExtent(context, itemWidth);
        return ReorderableBuilder<LiveArea>(
          dragChildBoxDecoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(15),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.12),
                blurRadius: 16,
                spreadRadius: 2,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          onReorder: (ReorderedListFunction<LiveArea> reorder) {
            unawaited(_commitOrder(messenger, reorder(areas)));
          },
          builder: (generatedChildren) {
            return GridView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              physics: const LivePoolScrollPhysics(),
              itemCount: generatedChildren.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: crossAxisCount,
                crossAxisSpacing: spacing,
                mainAxisSpacing: mainAxisSpacing,
                mainAxisExtent: extent,
              ),
              itemBuilder: (context, index) => generatedChildren[index],
            );
          },
          children: cards,
        );
      },
    );
  }

  Future<void> _commitOrder(ScaffoldMessengerState? messenger, List<LiveArea> next) async {
    try {
      await controller.reorder(siteId, next);
    } catch (error) {
      debugPrint('Reordering favorite areas failed: $error');
      messenger?.showSnackBar(SnackBar(content: Text(i18n('favorite_areas_reorder_failed'))));
    }
  }

  Future<void> _remove(ScaffoldMessengerState? messenger, LiveArea area) async {
    try {
      await controller.remove(area);
    } catch (error) {
      debugPrint('Removing a favorite area failed: $error');
      messenger?.showSnackBar(SnackBar(content: Text(i18n('favorite_changes_save_failed'))));
    }
  }
}

/// An [AreaCard] that grows a remove affordance in reorder mode.
///
/// The tap target for opening the area is deliberately kept active while
/// editing: a user who entered the mode by mistake should still be able to
/// leave the screen the same way.
class _EditableAreaCard extends StatelessWidget {
  const _EditableAreaCard({
    super.key,
    required this.area,
    required this.degraded,
    required this.editing,
    required this.onRemove,
  });

  final LiveArea area;
  final bool degraded;
  final bool editing;

  /// Receives the messenger resolved at build time instead of reading the
  /// widget's own context, which may be gone by the time a removal settles.
  final void Function(ScaffoldMessengerState? host) onRemove;

  @override
  Widget build(BuildContext context) {
    if (!editing) return AreaCard(category: area, degraded: degraded);
    final theme = Theme.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final name = area.areaName?.trim().isNotEmpty == true ? area.areaName! : i18n('unnamed_area');
    final removeLabel = i18n('favorite_areas_remove_named', args: {'name': name});
    void handleRemove() => onRemove(messenger);
    return Stack(
      children: [
        AreaCard(category: area, degraded: degraded),
        Positioned(
          top: 4,
          right: 4,
          child: Semantics(
            container: true,
            button: true,
            label: removeLabel,
            excludeSemantics: true,
            onTap: handleRemove,
            child: Tooltip(
              message: removeLabel,
              child: Material(
                color: theme.colorScheme.surface.withValues(alpha: 0.92),
                shape: const CircleBorder(),
                child: InkWell(
                  key: ValueKey('favorite-area-remove-${area.identityKey}'),
                  customBorder: const CircleBorder(),
                  onTap: handleRemove,
                  child: SizedBox(
                    width: 32,
                    height: 32,
                    child: Icon(
                      Remix.close_circle_fill,
                      size: 22,
                      color: theme.colorScheme.error.withValues(alpha: 0.85),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}