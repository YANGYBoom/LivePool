import 'package:livepool/core/index.dart';
import 'package:livepool/core/source_check/source_check_feature.dart';
import 'package:livepool/core/source_check/source_check_result_store.dart';

/// 直播源检测分类的展示文案，与 [SourceCheckResultStore] 的分类一一对应。
String sourceCheckCategoryLabel(SourceCheckCategory category) {
  return switch (category) {
    SourceCheckCategory.playable => i18n('source_check_category_playable'),
    SourceCheckCategory.unplayable => i18n('source_check_category_unplayable'),
    SourceCheckCategory.offline => i18n('source_check_category_offline'),
    SourceCheckCategory.error => i18n('source_check_category_error'),
    SourceCheckCategory.unknown => i18n('source_check_category_unknown'),
  };
}

@visibleForTesting
({Color background, Color foreground}) sourceCheckCategoryColors(ColorScheme colors, SourceCheckCategory category) {
  return switch (category) {
    SourceCheckCategory.playable => (background: colors.primary, foreground: colors.onPrimary),
    SourceCheckCategory.unplayable => (background: colors.tertiary, foreground: colors.onTertiary),
    SourceCheckCategory.offline => (background: colors.surfaceContainerHigh, foreground: colors.onSurface),
    SourceCheckCategory.error => (background: colors.error, foreground: colors.onError),
    SourceCheckCategory.unknown => (background: colors.secondaryContainer, foreground: colors.onSecondaryContainer),
  };
}

IconData _categoryIcon(SourceCheckCategory category) {
  return switch (category) {
    SourceCheckCategory.playable => Icons.play_circle_fill,
    SourceCheckCategory.unplayable => Icons.play_disabled,
    SourceCheckCategory.offline => Icons.tv_off,
    SourceCheckCategory.error => Icons.error_outline,
    SourceCheckCategory.unknown => Icons.help_outline,
  };
}

/// 房间卡片上的检测结果角标。没有检测结果的房间不显示任何内容。
class SourceCheckStatusBadge extends StatelessWidget {
  const SourceCheckStatusBadge({super.key, required this.room, this.dense = false});

  final LiveRoom room;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    if (!SourceCheckFeature.enabled) return const SizedBox.shrink();
    return Obx(() {
      final SourceCheckResultStore store = SourceCheckResultStore.instance;
      // 订阅结果版本号，检测结束后角标立即刷新。
      store.revision.value;
      if (!store.hasResult(room)) return const SizedBox.shrink();
      final SourceCheckCategory category = store.categoryFor(room);
      final categoryColors = sourceCheckCategoryColors(Theme.of(context).colorScheme, category);
      return Semantics(
        label: '${i18n('source_check_title')}: ${sourceCheckCategoryLabel(category)}',
        container: true,
        child: Container(
          key: ValueKey('source-check-badge-${room.identityKey}'),
          padding: EdgeInsets.symmetric(horizontal: dense ? 5 : 7, vertical: dense ? 2 : 3),
          decoration: BoxDecoration(
            color: categoryColors.background,
            borderRadius: BorderRadius.circular(dense ? 7 : 8),
            border: Border.all(color: Colors.white.withValues(alpha: 0.35), width: 0.6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_categoryIcon(category), size: dense ? 11 : 12, color: categoryColors.foreground),
              SizedBox(width: dense ? 3 : 4),
              Text(
                sourceCheckCategoryLabel(category),
                maxLines: 1,
                overflow: TextOverflow.fade,
                softWrap: false,
                style: TextStyle(
                  fontSize: dense ? 10 : 11,
                  height: 1.15,
                  color: categoryColors.foreground,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      );
    });
  }
}

/// 列表顶部的检测分类筛选条：全部 / 可播放 / 不可播放 / 未开播 / 错误 / 未知。
///
/// 传入 [rooms] 时只统计这批房间（当前平台 / 当前关注分组）的结果；
/// 不传则退化为全局统计。没有任何检测结果时整体隐藏，避免影响列表布局。
class SourceCheckCategoryFilterBar extends StatelessWidget {
  const SourceCheckCategoryFilterBar({
    super.key,
    required this.selection,
    this.rooms,
    this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 4),
  });

  final Rx<SourceCheckCategory?> selection;

  /// 当前列表里的房间；筛选计数只在它们中间统计。
  final List<LiveRoom>? rooms;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    if (!SourceCheckFeature.enabled) return const SizedBox.shrink();
    return Obx(() {
      final SourceCheckResultStore store = SourceCheckResultStore.instance;
      store.revision.value;
      final List<LiveRoom>? scope = rooms;
      final bool hasAnyResult = scope == null ? store.hasAnyResult : store.hasAnyResultIn(scope);
      if (!hasAnyResult) return const SizedBox.shrink();
      final SourceCheckCategory? current = selection.value;
      return Padding(
        padding: padding,
        child: SizedBox(
          height: 38,
          child: ListView(
            scrollDirection: Axis.horizontal,
            physics: const LivePoolBoundedScrollPhysics(),
            children: <Widget>[
              _CategoryChip(
                label: i18n('source_check_filter_all'),
                selected: current == null,
                onTap: () => selection.value = null,
              ),
              for (final SourceCheckCategory category in SourceCheckCategory.values)
                _CategoryChip(
                  label: '${sourceCheckCategoryLabel(category)} ${_countOf(store, scope, category)}',
                  selected: current == category,
                  onTap: () => selection.value = category,
                ),
            ],
          ),
        ),
      );
    });
  }

  static int _countOf(SourceCheckResultStore store, List<LiveRoom>? scope, SourceCheckCategory category) =>
      scope == null ? store.countOf(category) : store.countIn(scope, category);
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Material(
        color: selected ? theme.colorScheme.primary : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected ? Colors.transparent : theme.dividerColor.withValues(alpha: 0.06),
                width: 0.6,
              ),
            ),
            child: Text(
              label,
              maxLines: 1,
              style: AppTextStyles.t12.copyWith(
                fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                color: selected ? theme.colorScheme.onPrimary : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
