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
      appBar: LivePoolAppBar(title: Text(i18n('platform_display'))),
      body: ListView(
        key: const ValueKey('platform-display-list'),
        physics: const LivePoolScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          _buildTipBanner(theme),
          const SizedBox(height: 16),
          // 两个分区共用同一个 [controller.sites]：关掉一个平台，它会从上面的
          // 可见列表移到下面的已隐藏区块；打开则反向移动。分区标题可点击
          // 展开/收起，状态由控制器落盘保存，下次进入 App 按上次状态展示。
          Obx(() {
            final visible = controller.visibleSites;
            final expanded = controller.visibleSectionExpanded.value;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildSectionHeader(
                  context,
                  theme,
                  key: const ValueKey('platform-visible-section-header'),
                  title: i18n('platform_display'),
                  count: visible.length,
                  expanded: expanded,
                  onToggle: controller.toggleVisibleSectionExpanded,
                ),
                if (expanded && visible.isNotEmpty) _buildSiteList(context, theme, visible, reorderable: true),
              ],
            );
          }),
          const SizedBox(height: 16),
          Obx(() {
            final hidden = controller.hiddenSites;
            if (hidden.isEmpty) return const SizedBox.shrink();
            final expanded = controller.hiddenSectionExpanded.value;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildSectionHeader(
                  context,
                  theme,
                  key: const ValueKey('platform-hidden-section-header'),
                  title: i18n('platform_hidden_section'),
                  count: hidden.length,
                  expanded: expanded,
                  onToggle: controller.toggleHiddenSectionExpanded,
                ),
                if (expanded) ...[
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
                ],
              ],
            );
          }),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  /// 分区标题：点击整行切换展开/收起，右侧显示数量与箭头。
  Widget _buildSectionHeader(
    BuildContext context,
    ThemeData theme, {
    required Key key,
    required String title,
    required int count,
    required bool expanded,
    required VoidCallback onToggle,
  }) {
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 6),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(10),
          onTap: onToggle,
          child: Semantics(
            button: true,
            expanded: expanded,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.t13.copyWith(fontWeight: FontWeight.w600, color: colors.onSurfaceVariant),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    constraints: const BoxConstraints(minWidth: 24, minHeight: 20),
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: colors.onSurfaceVariant.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '$count',
                      style: AppTextStyles.t11.copyWith(color: colors.onSurfaceVariant, fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(width: 4),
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
          // 同一句提示已常驻页面顶部说明条；这里若再包 Tooltip，列表重建
          // （展开/收起、开关切换导致条目换位）时会重新触发悬停/长按提示，
          // 没做拖拽也会弹出。仅保留读屏语义标签。
          Semantics(
            label: i18n('drag_to_sort_tip'),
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
