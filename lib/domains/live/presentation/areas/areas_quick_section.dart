import 'dart:math' as math;

import 'package:livepool/core/index.dart';
import 'package:livepool/core/models/live_category.dart';

/// Background and foreground for one area entry in the quick section.
///
/// These entries used to rotate the theme hue by 18 degrees per index, which on
/// a teal-blue seed ran the row through 青 → 蓝紫 → 紫 → 深紫: four different
/// accent colours competing with the cover grid below. The design baseline says
/// brand colour is for emphasis only, so every entry sits on one tinted surface
/// and only the selected one takes `primaryContainer`.
Color commonAreaTileBackground(ColorScheme colors, {required bool selected}) {
  if (selected) return colors.primaryContainer;
  // A barely-there tint over the neutral surface keeps the entries
  // distinguishable from the page background without reintroducing a colour
  // wall.
  return Color.alphaBlend(colors.primary.withValues(alpha: 0.07), colors.surfaceContainerLow);
}

Color commonAreaTileForeground(ColorScheme colors, {required bool selected}) {
  return selected ? colors.onPrimaryContainer : colors.onSurface;
}

/// 分区页顶部的分类入口。
///
/// 所有条目来自当前平台真实返回的分区目录；点击后切换现有分类 tab，
/// 不引入示意数据或空壳页面。
///
/// 这里曾经是「常用分区」四块大磁贴 + 「发现更多」两排胶囊两个小节：同一批
/// 分类被摆成两套版式、各带一个标题，纵向吃掉近一屏，下面的直播网格几乎
/// 看不见。现在合并成一个入口区 —— 一个标题、一种版式，选中态统一用
/// `primaryContainer` 表达。
class AreasQuickSection extends StatefulWidget {
  const AreasQuickSection({
    super.key,
    required this.categories,
    required this.selectedIndex,
    required this.onSelected,
    this.compact = false,
  });

  final List<LiveCategory> categories;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  /// 矮屏：改成单行横向滚动，避免入口区把内容挤到屏幕外。
  final bool compact;

  @override
  State<AreasQuickSection> createState() => _AreasQuickSectionState();
}

class _AreasQuickSectionState extends State<AreasQuickSection> {
  bool _showAll = false;

  /// 合并后每行三枚，默认只露三行；平台目录再长也不把直播列表顶出去。
  static const int _columns = 3;
  static const int _collapsedRows = 3;
  static const int _collapsedCount = _columns * _collapsedRows;

  static const double _chipHeight = 36;

  /// 行间距。三行胶囊之间的留白只负责分组，不需要 8vp 那么松。
  static const double _rowSpacing = 6;

  @override
  Widget build(BuildContext context) {
    final categories = widget.categories;
    if (categories.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;

    final int collapsed = math.min(categories.length, _collapsedCount);
    final bool canExpand = !widget.compact && categories.length > _collapsedCount;
    final int visibleCount = widget.compact ? math.min(categories.length, 4) : (_showAll ? categories.length : collapsed);

    Widget entry(int index) {
      final selected = widget.selectedIndex == index;
      final background = commonAreaTileBackground(colors, selected: selected);
      final foreground = commonAreaTileForeground(colors, selected: selected);
      return Semantics(
        button: true,
        selected: selected,
        child: InkWell(
          key: ValueKey('common-area-tile-${categories[index].id}'),
          borderRadius: BorderRadius.circular(12),
          onTap: () => widget.onSelected(index),
          child: Container(
            height: widget.compact ? null : _chipHeight,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(12),
              border: selected ? Border.all(color: colors.primary, width: 1.5) : null,
            ),
            child: Center(
              child: Text(
                categories[index].name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: foreground,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      );
    }

    // 矮屏用单行横滑：竖向高度只占一枚胶囊，其余分类点标题右侧「全部」展开。
    if (widget.compact) {
      return SizedBox(
        height: _chipHeight + 4,
        child: ListView.separated(
          key: const ValueKey('areas-quick-strip'),
          scrollDirection: Axis.horizontal,
          // Same reason as the favourite rail: keep the vertical refresh
          // physics of the surrounding list page out of a horizontal strip.
          physics: const LivePoolBoundedScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: visibleCount,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (context, index) => entry(index),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  i18n('areas_all'),
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colors.onSurface,
                  ),
                ),
              ),
              if (canExpand)
                TextButton(
                  key: const ValueKey('areas-quick-expand'),
                  onPressed: () => setState(() => _showAll = !_showAll),
                  // 默认 TextButton 的 48vp 点击区会把整行撑到 48vp：24vp 的标题
                  // 上下各多出 12vp 空气，标题到胶囊之间就凭空多出一道空白。
                  // 压到和胶囊同高（36vp），行高只跟着标题走，仍满足 WCAG 2.5.8
                  // 的 24vp 最小目标。
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, _chipHeight),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(_showAll ? i18n('collapse') : i18n('all')),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
          child: GridView.builder(
            key: const ValueKey('areas-quick-grid'),
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            // 不设置的话，GridView 会把 MediaQuery.padding 的垂直部分垫在自己
            // 上下（ScrollView 的默认行为）。这里的 shrinkWrap 网格不是滚动
            // 主体，底部 28vp 手势条安全区被它整段加到了胶囊网格下面，于是
            // 胶囊和封面网格之间凭空多出一道和底部安全区一样高的空白。
            padding: EdgeInsets.zero,
            itemCount: visibleCount,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: _columns,
              crossAxisSpacing: 8,
              mainAxisSpacing: _rowSpacing,
              mainAxisExtent: _chipHeight,
            ),
            itemBuilder: (context, index) => entry(index),
          ),
        ),
      ],
    );
  }
}