import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/presentation/hot_areas/hot_areas_controller.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_tab.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';

class HotAreasPage extends GetView<HotAreasController> {
  const HotAreasPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(i18n('platform_display'))),
      body: ListView(
        physics: const LivePoolScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          _buildTipBanner(theme),
          const SizedBox(height: 16),
          // 已隐藏的平台单独成块，放在可见列表上面。
          //
          // 这两个分区共用同一个 [controller.sites]：关掉一个平台，它会从下面
          // 移到上面；打开则反向移动。位置变了但控件身份不变，用户不会因为
          // 点了开关就丢掉滚到的位置。
          Obx(() {
            final hidden = controller.hiddenSites;
            if (hidden.isEmpty) return const SizedBox.shrink();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                context.buildGroupTitle(i18n('platform_hidden_section')),
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 10),
                  child: Text(
                    i18n('platform_hidden_section_desc'),
                    style: AppTextStyles.t13.copyWith(
                      color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.75),
                    ),
                  ),
                ),
                _buildSiteList(context, theme, hidden, reorderable: false),
                const SizedBox(height: 16),
              ],
            );
          }),
          context.buildGroupTitle(i18n('platform_display')),
          Obx(() {
            if (controller.sites.isEmpty) return const SizedBox.shrink();
            return _buildSiteList(context, theme, controller.visibleSites, reorderable: true);
          }),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  /// 一个平台列表块。
  ///
  /// [reorderable] 为 false 时（已隐藏的平台）不建 ReorderableListView：它们
  /// 不参与首页顺序，给拖拽把手只会暗示一个不存在的操作。开关本身仍然保留，
  /// 打开的那一下就会把它们送回上面的可见列表。
  Widget _buildSiteList(BuildContext context, ThemeData theme, List<Site> list, {required bool reorderable}) {
    if (list.isEmpty) return const SizedBox.shrink();
    final Widget listView = reorderable
        ? ReorderableListView.builder(
            buildDefaultDragHandles: false,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: list.length,
            onReorderItem: (oldIndex, newIndex) => controller.onReorder(oldIndex, newIndex),
            itemBuilder: (context, index) => _buildSiteTile(context, theme, list[index], index, reorderable: true),
          )
        : Column(
            key: const ValueKey('platform-hidden-list'),
            children: [
              for (var index = 0; index < list.length; index++)
                _buildSiteTile(context, theme, list[index], index, reorderable: false),
            ],
          );
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.05), width: 0.5),
      ),
      child: listView,
    );
  }

  Widget _buildSiteTile(BuildContext context, ThemeData theme, Site item, int index, {required bool reorderable}) {
    final List<String> visibleHotAreas = FavoriteRoomController.to.visibleHotAreasList;
    final bool isShow = controller.isSiteVisible(item.id);
    final int visibleCount = visibleHotAreas.length;
    final bool canReorder = reorderable && isShow && visibleCount > 1;
    final bool isTop = visibleHotAreas.firstOrNull == item.id;

    Widget buildControls() => Row(
      key: ValueKey('platform-controls-${item.id}'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Switch(
          key: ValueKey('platform-switch-${item.id}'),
          value: isShow,
          activeThumbColor: theme.colorScheme.primary,
          onChanged: (bool value) => controller.onChanged(item.id, value),
        ),
        if (canReorder && !isTop) ...[
          const SizedBox(width: 8),
          Tooltip(
            message: i18n('move_to_top'),
            child: InkResponse(
              key: ValueKey('platform-top-${item.id}'),
              onTap: () => controller.moveToTop(item.id),
              radius: 22,
              child: const SizedBox.square(
                dimension: kMinInteractiveDimension,
                child: Center(child: Icon(Remix.arrow_up_double_line, size: 20)),
              ),
            ),
          ),
        ],
        if (canReorder) ...[
          const SizedBox(width: 8),
          Tooltip(
            message: i18n('drag_to_sort_tip'),
            child: ReorderableDragStartListener(
              key: ValueKey('platform-drag-${item.id}'),
              index: index,
              child: const SizedBox.square(
                dimension: kMinInteractiveDimension,
                child: Center(child: Icon(RemixIcons.sort_asc, size: 20)),
              ),
            ),
          ),
        ],
      ],
    );

    // 整行也可以长按拖拽：单独的拖拽把手很难点中。
    final Widget tile = Material(
      color: Colors.transparent,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final title = Text(
            item.name,
            key: ValueKey('platform-title-${item.id}'),
            style: AppTextStyles.t15.copyWith(fontWeight: FontWeight.w600),
          );
          final controls = buildControls();
          final stackControls = constraints.maxWidth < 360 || MediaQuery.textScalerOf(context).scale(1) > 1.5;
          return ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            title: stackControls
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [title, const SizedBox(height: 6), controls],
                  )
                : title,
            leading: PlatformLogo(site: item, size: 24),
            trailing: stackControls ? null : controls,
          );
        },
      ),
    );
    if (!reorderable) {
      return KeyedSubtree(key: ValueKey(item.id), child: tile);
    }
    return ReorderableDelayedDragStartListener(key: ValueKey(item.id), index: index, enabled: canReorder, child: tile);
  }

  Widget _buildTipBanner(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Remix.information_line, size: 18, color: theme.colorScheme.primary.withValues(alpha: 0.8)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '${i18n('drag_to_sort_tip')}\n${i18n('at_least_one_platform_required')}',
              style: AppTextStyles.t13.copyWith(
                color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.8),
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
