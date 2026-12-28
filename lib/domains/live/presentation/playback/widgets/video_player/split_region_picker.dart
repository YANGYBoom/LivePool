import 'dart:async';

import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/player/presentation/split_layout_detector.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/split_region.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/video_controller.dart';
import 'package:livepool/domains/live/presentation/widgets/pk_badge.dart';

/// 「只看一个主播」的区域选择面板。
///
/// 面板有两个来源，优先级是**认出来的格子 > 通用预设**：
///
/// 1. 进房时 [VideoController.splitCells] 已经从画面里认出了每格的具体矩形
///    （虎牙是队长居中、斗鱼是田字格，每格位置都不一样），这时候直接把这些
///    格子按真实排布列出来。用户点哪格、裁哪块，两边是同一个矩形，不存在
///    「点的是左边，裁出来偏了半个身位」这种问题。
/// 2. 认不出来（单人画面、取帧失败、无边框无缝拼接这个已知盲区），退回九个
///    几何上成立的通用预设，由用户看着画面自己点。
///
/// 第二个分支不该被当成降级 —— 从画面反解布局，遇到无缝拼接就是解不出来，
/// 而用户的眼睛永远解得出来。识别是加速器，不是前提。
class SplitRegionPicker extends StatelessWidget {
  const SplitRegionPicker({
    super.key,
    required this.selected,
    required this.onSelected,
    this.cells,
    this.primary,
    this.aspectRatio = 16 / 9,
  });

  /// 当前选中的区域，null 表示整幅画面（不裁剪）。
  final SplitRegion? selected;

  /// 选中回调。传 null 表示恢复整幅画面。
  final ValueChanged<SplitRegion?> onSelected;

  /// 进房时从画面里认出来的格子。为空时退回通用预设。
  final List<SplitCell>? cells;

  /// 认出格子时面积最大的那格，通常是队长主位。只做视觉提示，不预设选中 ——
  /// 进房就自动裁进单人画面会让用户莫名其妙少看几个人。
  final SplitCell? primary;

  /// 缩略图的宽高比，取自视频流自己的尺寸。
  ///
  /// 缩略图上画出的每一格要和真实画面上的位置、形状都对得上，否则用户按
  /// 「左边那块」去点，裁出来的却是别处。竖屏连麦（9:16）按 16:9 画，格子
  /// 会被压成扁的，点哪都不对。默认 16:9 只是为了不让非播放页的旧调用点
  /// 编译失败。
  final double aspectRatio;

  @override
  Widget build(BuildContext context) {
    final List<SplitCell>? detected = cells;
    final bool hasCells = detected != null && detected.length > 1;
    return _PickerCard(
      panelKey: const ValueKey('split-region-panel'),
      hintKey: hasCells ? 'split_pick_hint_detected' : 'split_pick_hint',
      hintFallback: hasCells ? '已经认出画面里的位置，点一格只看那一个人' : '画面里那个人在哪个位置，就选哪一块',
      body: hasCells
          ? _DetectedCells(
              cells: detected,
              selected: selected,
              primary: primary,
              aspectRatio: aspectRatio,
              onSelected: onSelected,
            )
          : _RegionChips(selected: selected, onSelected: onSelected),
      footer: FilledButton.tonalIcon(
        key: const ValueKey('split-region-reset'),
        // 已经是整幅画面时按钮禁用：没有可恢复的东西，按下去什么都不发生
        // 的控件比没有控件更误导。
        onPressed: selected == null ? null : () => onSelected(null),
        icon: const Icon(Icons.fullscreen_rounded, size: 18),
        label: Text(i18nOr('split_region_full', '恢复整幅画面')),
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
      ),
    );
  }
}

/// 网页播放（小心心）的「只看一个主播」面板。
///
/// 版式与 [SplitRegionPicker]（虎牙等原生流房间用的那张卡）完全一致：同一张
/// 标题/提示/关闭按钮 + 画面缩略图 + 底部恢复按钮。两者的差别只在数据来源：
/// 网页的格子和主播名由页面自己上报，格子直接按上报的归一化矩形画，点哪格
/// 就让页面把画面放大到哪格。页面还没量出位置时退回按名字平铺的格子，不拿
/// 猜出来的排布画缩略图。
class WebSplitPicker extends StatelessWidget {
  const WebSplitPicker({
    super.key,
    required this.names,
    required this.cells,
    required this.focused,
    required this.aspectRatio,
    required this.onSelected,
    required this.onShowAll,
  });

  /// 各格子的主播名，顺序即格子顺序。
  final List<String> names;

  /// 各格子的归一化位置，顺序与 [names] 对应；空表示页面还没量出位置。
  final List<SplitRegion> cells;

  /// 当前单人视角的格子索引，-1 表示未聚焦（完整分屏）。
  final int focused;

  /// 缩略图的宽高比，取自页面播放器的画面比例。
  final double aspectRatio;

  /// 点了某一格。
  final ValueChanged<int> onSelected;

  /// 点了「恢复整幅画面」。
  final VoidCallback onShowAll;

  @override
  Widget build(BuildContext context) {
    final bool hasCells = cells.length > 1 && cells.length == names.length;
    return _PickerCard(
      panelKey: const ValueKey('web-split-panel'),
      hintKey: hasCells ? 'split_pick_hint_detected' : 'split_pick_hint',
      hintFallback: hasCells ? '已经认出画面里的位置，点一格只看那一个人' : '画面里那个人在哪个位置，就选哪一块',
      body: hasCells
          ? _WebDetectedCells(
              names: names,
              cells: cells,
              focused: focused,
              aspectRatio: aspectRatio,
              onSelected: onSelected,
            )
          : _WebNameTiles(names: names, focused: focused, onSelected: onSelected),
      footer: FilledButton.tonalIcon(
        key: const ValueKey('web-split-show-all'),
        onPressed: focused < 0 ? null : onShowAll,
        icon: const Icon(Icons.fullscreen_rounded, size: 18),
        label: Text(i18nOr('split_region_full', '恢复整幅画面')),
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
      ),
    );
  }
}

/// 原生与网页两个分屏面板共用的卡片外壳。
///
/// 抽出来是为了让两边真的长得一样：标题、提示、关闭按钮、内边距、底部按钮
/// 只要有一边改了，另一边自动跟着一致，不会各自漂移。
class _PickerCard extends StatelessWidget {
  const _PickerCard({
    required this.panelKey,
    required this.hintKey,
    required this.hintFallback,
    required this.body,
    required this.footer,
  });

  final Key panelKey;
  final String hintKey;
  final String hintFallback;
  final Widget body;
  final Widget footer;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      key: panelKey,
      color: colors.surface,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 8, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        i18nOr('split_pick_title', '只看一个主播'),
                        style: AppTextStyles.t16SemiBold.copyWith(color: colors.onSurface),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        i18nOr(hintKey, hintFallback),
                        style: AppTextStyles.t12.copyWith(color: colors.onSurfaceVariant, height: 1.35),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: const ValueKey('split-region-close'),
                  onPressed: () => Navigator.of(context).pop(),
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  icon: const Icon(Icons.close_rounded, size: 20),
                  color: colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
          Padding(padding: const EdgeInsets.fromLTRB(20, 16, 20, 4), child: body),
          Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 16), child: footer),
        ],
      ),
    );
  }
}

/// 把缩略图限制在屏幕高度的一个合理份额内。
///
/// 缩略图必须保持真实画面比例（格子位置要能和画面对上），但比例一拿到手就
/// 只能按宽度铺开：竖屏连麦（9:16）、2 格上下排布时算出来的高度会超过面板
/// 可用高度，底部「恢复整幅画面」按钮被顶出屏幕，debug 下是一条黄黑条纹，
/// release 下是按钮直接看不见。所以这里给它一个上限，再由 [AspectRatio]
/// 自己按比例缩到框里 —— 比例不变，只是变小。
double _thumbMaxHeight(BuildContext context) {
  final double screenHeight = MediaQuery.sizeOf(context).height;
  return (screenHeight * 0.42).clamp(160.0, 360.0);
}

Widget _boundedThumbnail(BuildContext context, Widget thumbnail) {
  return Align(
    alignment: Alignment.center,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: _thumbMaxHeight(context)),
      child: thumbnail,
    ),
  );
}

/// 把识别出的格子按真实排布画成一块小图，用户直接点。
///
/// 用缩略图而不是一排文字胶囊：三格队长布局里「中间」这个词说不清是哪一块
/// （左边那块也算居中偏左），而缩略图上的位置和画面上的位置一模一样，点哪里
/// 裁哪里，没有任何需要翻译的地方。
class _DetectedCells extends StatelessWidget {
  const _DetectedCells({
    required this.cells,
    required this.selected,
    required this.primary,
    required this.aspectRatio,
    required this.onSelected,
  });

  final List<SplitCell> cells;
  final SplitRegion? selected;
  final SplitCell? primary;
  final double aspectRatio;
  final ValueChanged<SplitRegion?> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // 缩略图跟着真实画面走：格子整体铺满画幅，外框比例一旦和画面不一致，
    // 每一格都会被拉扁或拉长，用户按缩略图上的位置去点就会点错。
    final safeAspect = (aspectRatio.isFinite && aspectRatio >= 0.2 && aspectRatio <= 5) ? aspectRatio : 16 / 9;
    return _boundedThumbnail(
      context,
      AspectRatio(
        aspectRatio: safeAspect,
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            return Stack(
              children: <Widget>[
                for (final SplitCell cell in cells)
                  Positioned(
                    left: cell.left * constraints.maxWidth,
                    top: cell.top * constraints.maxHeight,
                    width: cell.width * constraints.maxWidth,
                    height: cell.height * constraints.maxHeight,
                    child: _CellTile(
                      cell: cell,
                      selected: _regionOf(cell) == selected,
                      primary: cell.index == primary?.index,
                      colors: colors,
                      onTap: () {
                        final SplitRegion region = _regionOf(cell);
                        onSelected(selected == region ? null : region);
                      },
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 格子 → 裁剪区域。两者是同一个矩形，不经任何换算，这是「不会错位」的落点：
/// 面板上用缩略图画出的每一格，和点下去以后真正裁的那块，是同一组归一化数值。
SplitRegion _regionOf(SplitCell cell) =>
    SplitRegion(left: cell.left, top: cell.top, width: cell.width, height: cell.height);

class _CellTile extends StatelessWidget {
  const _CellTile({
    required this.cell,
    required this.selected,
    required this.primary,
    required this.colors,
    required this.onTap,
  });

  final SplitCell cell;
  final bool selected;
  final bool primary;
  final ColorScheme colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      // 留一条缝，让相邻格子看得出是两块而不是一整块。
      padding: const EdgeInsets.all(2),
      child: Material(
        color: selected ? colors.primary : colors.surfaceContainerHighest,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          // 主位（面积最大那格）描一圈边：用户一眼能看出这块是主要画面，
          // 但不会被当成「已选中」—— 选中态是实心主题色，两者差得很远。
          side: primary && !selected ? BorderSide(color: colors.primary, width: 1.5) : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey<String>('split-cell-${cell.index}'),
          onTap: onTap,
          child: Center(
            child: Text(
              '${cell.index + 1}',
              style: AppTextStyles.t16SemiBold.copyWith(color: selected ? colors.onPrimary : colors.onSurfaceVariant),
            ),
          ),
        ),
      ),
    );
  }
}

/// 网页端按页面上报的归一化矩形画格子缩略图。
///
/// 位置与真实画面一一对应（和原生 [SplitRegionPicker] 的 [_DetectedCells]
/// 同一套画法），区别只是格子里显示主播名而不是序号——网页给得出名字，显示
/// 名字比让用户去数第几格更直接。
class _WebDetectedCells extends StatelessWidget {
  const _WebDetectedCells({
    required this.names,
    required this.cells,
    required this.focused,
    required this.aspectRatio,
    required this.onSelected,
  });

  final List<String> names;
  final List<SplitRegion> cells;
  final int focused;
  final double aspectRatio;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final double safeAspect = (aspectRatio.isFinite && aspectRatio >= 0.2 && aspectRatio <= 5) ? aspectRatio : 16 / 9;
    return _boundedThumbnail(
      context,
      AspectRatio(
        aspectRatio: safeAspect,
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            return Stack(
              children: <Widget>[
                for (int index = 0; index < cells.length; index++)
                  Positioned(
                    left: cells[index].left * constraints.maxWidth,
                    top: cells[index].top * constraints.maxHeight,
                    width: cells[index].width * constraints.maxWidth,
                    height: cells[index].height * constraints.maxHeight,
                    child: _WebCellTile(
                      index: index,
                      label: _cellLabel(index),
                      selected: focused == index,
                      colors: colors,
                      onTap: () => onSelected(index),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  String _cellLabel(int index) {
    final String name = index < names.length ? names[index].trim() : '';
    return name.isEmpty ? i18nOr('web_split_unnamed', '主播') : name;
  }
}

/// 网页页面还没量出格子位置时的兜底：按主播名平铺一排可点的格子。
class _WebNameTiles extends StatelessWidget {
  const _WebNameTiles({required this.names, required this.focused, required this.onSelected});

  final List<String> names;
  final int focused;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        for (int index = 0; index < names.length; index++)
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44, minWidth: 88, maxWidth: 140),
            child: _WebCellTile(
              index: index,
              label: names[index].trim().isEmpty ? i18nOr('web_split_unnamed', '主播') : names[index].trim(),
              selected: focused == index,
              colors: colors,
              onTap: () => onSelected(index),
            ),
          ),
      ],
    );
  }
}

class _WebCellTile extends StatelessWidget {
  const _WebCellTile({
    required this.index,
    required this.label,
    required this.selected,
    required this.colors,
    required this.onTap,
  });

  final int index;
  final String label;
  final bool selected;
  final ColorScheme colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Material(
        color: selected ? colors.primary : colors.surfaceContainerHighest,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey<String>('web-split-cell-$index'),
          onTap: onTap,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: AppTextStyles.t13.copyWith(
                  color: selected ? colors.onPrimary : colors.onSurfaceVariant,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 分区胶囊：两行，先「整幅 / 左右 / 上下」，再「四角 / 中间」。
///
/// 按行分组而不是平铺一排，是因为这九个选项有明确的两种用途：一半人只面对
/// 「左右两个画面」这种简单布局，另一半人才需要四角。分两行让前者一眼就能
/// 找到自己要的两个词，不必在九个里逐个看。
class _RegionChips extends StatelessWidget {
  const _RegionChips({required this.selected, required this.onSelected});

  final SplitRegion? selected;
  final ValueChanged<SplitRegion?> onSelected;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final SplitRegionPreset preset in splitRegionPresets)
              _RegionChip(
                label: i18nOr(preset.labelKey, fallbackSplitRegionLabel(preset.labelKey)),
                selected: selected == preset.region,
                onTap: () => onSelected(selected == preset.region ? null : preset.region),
              ),
          ],
        ),
      ],
    );
  }
}

class _RegionChip extends StatelessWidget {
  const _RegionChip({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: selected ? colors.primary : colors.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey<String>('split-region-chip-$label'),
        onTap: onTap,
        child: ConstrainedBox(
          // 至少 44dp 高，手指点得准；宽度随文字，不铺满整行。
          constraints: const BoxConstraints(minHeight: 44, minWidth: 64),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                maxLines: 1,
                style: AppTextStyles.t13.copyWith(
                  color: selected ? colors.onPrimary : colors.onSurfaceVariant,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 翻译缺失时的兜底文案。宁可显示中文，也不要显示 `split_region_left`
/// 这种内部键——用户看到键名只会困惑。
String fallbackSplitRegionLabel(String key) => switch (key) {
  'split_region_left' => '左边',
  'split_region_right' => '右边',
  'split_region_top' => '上半',
  'split_region_bottom' => '下半',
  'split_region_top_left' => '左上',
  'split_region_top_right' => '右上',
  'split_region_bottom_left' => '左下',
  'split_region_bottom_right' => '右下',
  'split_region_center' => '中间',
  _ => key,
};

/// 播放控制栏里的「只看一位」按钮。
///
/// 显隐取决于两路信号取「或」：**画面里真的认出两格以上**，或**平台明确
/// 下发正在 PK**（目前只有 B 站会填 `isPk`），外加「用户已经选过区域」这个
/// 例外，否则裁进单人画面后没有退出的地方。
///
/// 不能只按平台的 `isPk` 判断：虎牙、斗鱼、抖音、快手的详情响应里连一个
/// PK 相关字段都没有，按字段判断会让这些平台最典型的多人 PK 房彻底没有
/// 入口。也不按「能播就给」判断：单人房挂一个点了只能放大局部的按钮，会被
/// 误解成房间在 PK。两路信号取「或」的完整理由见
/// [shouldShowSplitRegionEntry]。
///
/// 这条规则能立住的前提是识别器认得出无缝拼接、平台叠层与颜色差异。
/// `SplitLayoutDetector` 的硬切判据补上之后，最常见的双人连麦形态才不会被
/// 漏掉。
class SplitRegionButton extends StatelessWidget {
  const SplitRegionButton({
    super.key,
    required this.controller,
    this.iconColor = Colors.white,
    this.density = VisualDensity.standard,
  });

  final VideoController controller;
  final Color iconColor;

  /// 竖屏全屏的控制栏横排空间最紧，那边传 `compact` 把点击区压到刚好合规。
  final VisualDensity density;

  /// 打开区域选择。包成对话框而不是内联面板，是因为内联面板要挤进已经很紧的
  /// 控制栏，横屏手机上会把其它按钮顶出去。
  Future<void> _open(BuildContext context) async {
    // 面板打开期间把控制栏钉住，否则 8 秒自动隐藏会把按钮连同面板一起收走。
    controller.isMenuOpen.value = true;
    try {
      await showDialog<void>(
        context: context,
        barrierColor: Colors.black.withValues(alpha: 0.6),
        useSafeArea: true,
        builder: (BuildContext dialogContext) => Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Obx(
              () => SplitRegionPicker(
                selected: controller.splitRegion.value,
                cells: controller.splitCells,
                primary: controller.detectedPrimaryCell,
                onSelected: (SplitRegion? region) {
                  controller.setSplitRegion(region);
                  Navigator.of(dialogContext).pop();
                },
              ),
            ),
          ),
        ),
      );
    } finally {
      controller.isMenuOpen.value = false;
      controller.enableController();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      // 裁剪生效时必须显示：用户可能正处在单人视角里，得留一个能退出的入口。
      // 其余情况看画面里到底认出了几格 —— 单人房不给按钮。
      final bool active = controller.splitRegion.value != null;
      if (!shouldShowSplitRegionEntry(
        hasDetectedSplit: controller.hasDetectedSplit,
        hasManualRegion: active,
        platformSaysPk: controller.room.isPk == true,
      )) {
        return const SizedBox.shrink();
      }
      return IconButton(
        key: const ValueKey('split-region-action'),
        tooltip: i18nOr('split_region_action', '只看一位'),
        visualDensity: density,
        constraints: const BoxConstraints(minWidth: kMinInteractiveDimension, minHeight: kMinInteractiveDimension),
        onPressed: () => unawaited(_open(context)),
        icon: Icon(
          // 这个按钮的动作是「从几个人里挑一个看」，所以用人物当主语：
          // 未裁剪 = 一群人，裁剪后 = 一个人。视觉上就是「少了几个人」，
          // 和按钮真正干的事一致。以前挂的是 fullscreen_line，正好挨着全屏
          // 按钮，两个图标都是一对全屏角标，用户根本分不出哪个是哪个。
          active ? Remix.user_line : Remix.group_line,
          color: active ? Theme.of(context).colorScheme.primary : iconColor,
          // 跟这一排的邻居对齐：全屏 26、刷新/音画 24。22 在这里显得缩了一圈。
          size: 24,
        ),
      );
    });
  }
}
