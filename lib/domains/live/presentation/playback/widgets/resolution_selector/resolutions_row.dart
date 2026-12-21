import 'audience_info.dart';
import 'line_selector.dart';
import 'resolution_selector.dart';
import 'split_selector.dart';
import 'playback_choice_button.dart';

import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/live_play_controller.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/video_controller.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/widgets/pk_badge.dart' show shouldShowSplitRegionEntry;

/// Whether the meta row has to give up its single line.
///
/// At the default text size the metric and both chips measure roughly 285dp
/// including their gaps, so the row keeps one line from about 340dp of width
/// and up. Narrower rows, and anything past 1.5x text, move the metric above
/// the chips instead of clipping every label.
@visibleForTesting
bool shouldStackPlaybackControls({required double width, required double textScale}) {
  return width < 340 || textScale >= 1.5;
}

/// 这一行要不要真的走「热度在上、chip 在下」的堆叠排版。
///
/// [shouldStackPlaybackControls] 只看宽度和字号，它回答的是「一行排不排得下」。
/// 排不下并不代表应该拆两行 —— 一个 chip 都没有时（网页播放），下面那半行
/// 根本没有东西可画，拆两行只会把 `selectorHeight`（chip 的 48dp 触控槽）
/// 白算进高度，把 [playbackControlsRowHeight] 刚收窄的行高顶回去。
///
/// 所以真正决定排版的是这层与：有 chip 才堆叠。
@visibleForTesting
bool resolvePlaybackControlsStacked({
  required double width,
  required double textScale,
  required bool showAudience,
  required bool hasChips,
}) {
  if (!showAudience || !hasChips) return false;
  return shouldStackPlaybackControls(width: width, textScale: textScale);
}

@visibleForTesting
double playbackControlTextHeight(BuildContext context) {
  final bodyText = TextPainter(
    text: TextSpan(text: 'Ag', style: Theme.of(context).textTheme.labelMedium),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final height = bodyText.height + 8;
  bodyText.dispose();
  return height;
}

@visibleForTesting
double playbackControlsRowHeight({
  required double contentHeight,
  required bool stacked,
  required bool showAudience,
  double textScale = 1,
  bool hasChips = true,
}) {
  final audienceHeight = contentHeight < 20 ? 20.0 : contentHeight;
  // 一个 chip 都没有时，48dp 的触控下限失去意义。
  //
  // 这一行的高度本来是给「清晰度 / 线路 / 分屏」三颗按钮留可点区域：
  // `chipSlot = contentHeight + 16` 常常量出 44dp，再被
  // `PlaybackChoiceButton.touchHeight`（kMinInteractiveDimension = 48）抬到 48。
  // 但网页播放（小心心这类）里清晰度和线路恒为 null，分屏也只在 PK 时才建，
  // 于是整行只剩「观看 139」一串**不可点**的文字，却仍占 48dp ——
  // 上下各多出十几 dp 的死白，叠上信息块与底部安全区，页脚就成了一张
  // 只写了两行字的大白卡（用户截图红框）。
  //
  // 没有可点的东西就没有可点的下限：只按文字自身高度 + 8 的呼吸空间排。
  // 有 chip 时一律走下面原路径，触控下限照旧。
  if (!hasChips) {
    if (!showAudience) return 0;
    return audienceHeight + 8;
  }
  // The painted chip is shorter than the slot it sits in. The slot keeps the
  // platform's minimum target and still grows past it once grown text needs
  // more room than that; 16dp is the chip's vertical breathing space.
  final chipSlot = contentHeight + 16;
  final selectorHeight = chipSlot < PlaybackChoiceButton.touchHeight ? PlaybackChoiceButton.touchHeight : chipSlot;
  if (!stacked || !showAudience) return selectorHeight;
  return audienceHeight + 2 + selectorHeight;
}

double playbackControlsReserveForWidth(BuildContext context, double width, {required bool showAudience}) {
  final textScaler = MediaQuery.textScalerOf(context);
  final contentHeight = playbackControlTextHeight(context);
  final textScale = textScaler.scale(14) / 14;
  final stacked = showAudience && shouldStackPlaybackControls(width: width, textScale: textScale);
  return playbackControlsRowHeight(
    contentHeight: contentHeight,
    stacked: stacked,
    showAudience: showAudience,
    textScale: textScale,
  );
}

/// One meta line: audience metric on the left, quality and line chips after it.
///
/// This used to be a rounded grey card holding a metric row above a row of two
/// card-white buttons. Three surfaces with radii within 2dp of each other is
/// what made the block read as detached from the page, so the card is gone: the
/// metric and both chips now sit directly on the page surface as one line,
/// aligned to the same 16dp inset as the room info above and the tabs below.
class PlaybackControlsLayout extends StatelessWidget {
  const PlaybackControlsLayout({
    super.key,
    required this.audience,
    required this.showAudience,
    required this.stacked,
    required this.audienceHeight,
    required this.selectorHeight,
    this.quality,
    this.line,
    this.split,
  });

  final Widget audience;

  /// 清晰度。为空表示这个平台没有原生流（网页内嵌播放），这一格整个不参与
  /// 布局 —— 用零宽的占位符代替会把两侧的 8dp 间隔一起留在行里。
  final Widget? quality;

  /// 线路。同上。
  final Widget? line;

  /// PK 分屏入口。和清晰度/线路并排，但只在页面确认有分屏时才占位；没有分屏
  /// 时它自己收成零宽，这一行不会留下一个空洞。
  final Widget? split;
  final bool showAudience;
  final bool stacked;
  final double audienceHeight;
  final double selectorHeight;

  /// 只有实际存在的 chip 才进列表，间隔由 [_withGaps] 补在相邻两个之间。
  ///
  /// 这解决了三种排布：普通房间里分屏为空 → 行里只剩清晰度/线路，没有遗留
  /// 空洞；网页播放里清晰度/线路为空 → 分屏排第一个，左侧不带间隔，能和上面
  /// 的信息块对齐在同一根 16dp 内缩线上；PK 进行中两者都在 → 之间正好 8dp。
  List<Widget> _chips({
    required double budget,
    required double qualityShare,
    required double lineShare,
    required double splitShare,
  }) {
    return <Widget>[
      if (quality != null)
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: budget * qualityShare),
          child: quality!,
        ),
      if (line != null)
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: budget * lineShare),
          child: line!,
        ),
      if (split != null)
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: budget * splitShare),
          child: split!,
        ),
    ];
  }

  static List<Widget> _withGaps(List<Widget> chips) {
    final List<Widget> spaced = <Widget>[];
    for (var i = 0; i < chips.length; i++) {
      if (i > 0) spaced.add(const SizedBox(width: 8));
      spaced.add(chips[i]);
    }
    return spaced;
  }

  @override
  Widget build(BuildContext context) {
    if (stacked) {
      return LayoutBuilder(
        builder: (context, constraints) {
          // Same natural-width rule as the single line: each chip caps itself
          // instead of all of them splitting the row evenly.
          final chips = _chips(
            budget: constraints.maxWidth.isFinite ? constraints.maxWidth : 0.0,
            qualityShare: 0.55,
            lineShare: 0.40,
            splitShare: 0.40,
          );
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showAudience)
                SizedBox(
                  height: audienceHeight,
                  child: Align(alignment: Alignment.centerLeft, child: audience),
                ),
              if (showAudience) const SizedBox(height: 2),
              SizedBox(
                height: selectorHeight,
                child: Row(children: _withGaps(chips)),
              ),
            ],
          );
        },
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        // The chips cap themselves instead of sharing flex evenly. Sharing it
        // was what squeezed both labels into equal halves; capping keeps each
        // at its natural width and lets only an unusually long label ellipsize.
        final chips = _chips(
          budget: constraints.maxWidth.isFinite ? constraints.maxWidth : 0.0,
          qualityShare: 0.40,
          lineShare: 0.28,
          splitShare: 0.32,
        );
        return Row(
          // 排版意图一句话：热度贴左、chips 整组贴右、中间吃掉剩余。
          //
          // 不用 Spacer，也不用 flex 比例。三个理由，都是实测踩出来的：
          // - `Flexible` + `Spacer`（都是 flex 1）会**平分**剩余宽度，热度只
          //   拿到一半，真机上显示成「热度 599....」，数字被省略号吃掉；
          // - 把热度 flex 调到 10000 反向错得更狠：热度吃掉几乎全部空间，把
          //   chips 顶到行中间（实测 `quality.left - audience.right ≈ 0.03`）；
          // - 单靠 `spaceBetween` 也不行：它会把**每一个**孩子都散开，两个
          //   chip 之间的间隔从 8dp 变成 93dp，chip 组自己散了架。
          //
          // 所以把 chips 收进一个不可散开的 Row（内部只留 8dp），整体作为
          // 「一个孩子」参与 spaceBetween。这样热度 = 自然宽度，chips = 自然
          // 宽度 + 内部 8dp，两者之间的剩余空间全部由 spaceBetween 变空白。
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // 热度缺失时整个不建，此时行里只剩 chip 组一个孩子，spaceBetween
            // 对单个孩子无效，它会被推到最左 —— 所以补一个 Spacer 占位，
            // 保证「清晰度/线路固定右对齐」这条要求在热度缺失时同样成立。
            if (showAudience) Flexible(fit: FlexFit.loose, child: audience) else const Spacer(),
            Row(mainAxisSize: MainAxisSize.min, children: _withGaps(chips)),
          ],
        );
      },
    );
  }
}

class ResolutionsRow extends StatelessWidget {
  const ResolutionsRow({super.key, required this.controller});

  final LivePlayController controller;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      // 分屏入口是否占位取决于网页上报的状态，那是一份 ChangeNotifier，Obx
      // 追踪不到它；必须用 AnimatedBuilder 挂上去，PK 开始/结束时这一行才会
      // 重新排布。
      builder: (context, constraints) => AnimatedBuilder(
        animation: controller.webSplit,
        builder: (context, _) => Obx(() {
          final state = controller.state.value;
          if (!state.room.success) return const SizedBox(height: PlaybackChoiceButton.touchHeight);

          final textScaler = MediaQuery.textScalerOf(context);
          final contentHeight = playbackControlTextHeight(context);

          // 网页播放没有原生流：清晰度和线路都无从切换，留着两个点开是空列表的
          // chip 只会骗人。分屏入口相反 —— 它正是网页播放（小心心 PK）才需要，
          // 但必须**真的有声分屏**才给：单主播房间或 PK 已结束时传 null，
          // 让布局层整格跳过。传一个收成零宽的 widget 会让 chips 非空，
          // 「观看 211 |」后面就挂出一根没有下文的竖线（用户截图里那根）。
          final webPlayback = controller.hasWebPlayback;
          // 原生流房间的分屏入口。**按画面里认出的格数决定要不要占位** ——
          // 单人房不给按钮，否则点下去只是把画面放大成一块局部，挂着只会让人
          // 以为房间在 PK。
          //
          // 这条规则以前因为识别器认不出无缝拼接而不可用（那种布局必然被认成
          // 单人房），`SplitLayoutDetector` 补上硬切边判据之后才立得住。
          // 另外两个条件：有画面控制器（房间起来了才会被建），以及排除 IPTV
          // （单路电视流，不存在分屏）。
          //
          // 第三路信号：平台明确说正在 PK（目前只有 B 站下发 `pk_status`）。
          // 它比画面判断更稳 —— B 站连麦房里识别器三帧可能有两帧失手
          // （亮色动漫画面 + 礼物横幅），平台字段能把入口救回来。两种信号
          // 是「或」的关系，理由写在 `shouldShowSplitRegionEntry` 的文档里。
          final VideoController? videoController = state.player.videoController;
          final bool platformSaysPk = state.room.detail?.isPk == true;
          final bool nativeSplit =
              !webPlayback &&
              videoController != null &&
              controller.site != Sites.iptvSite &&
              shouldShowSplitRegionEntry(
                hasDetectedSplit: videoController.hasDetectedSplit,
                hasManualRegion: videoController.splitRegion.value != null,
                platformSaysPk: platformSaysPk,
              );
          final showAudience = controller.site != Sites.iptvSite;
          final textScale = textScaler.scale(14) / 14;
          final audienceHeight = contentHeight < 20 ? 20.0 : contentHeight;
          final chipSlot = contentHeight + 16;
          final selectorHeight = chipSlot < PlaybackChoiceButton.touchHeight
              ? PlaybackChoiceButton.touchHeight
              : chipSlot;

          // 和下面传给 [PlaybackControlsLayout] 的四个参数一一对应：这一行到底
          // 有没有可点的东西，得按同一份判据算，否则「高度按无 chip 收窄」和
          // 「布局按有 chip 排」会打架，直接溢出条纹。
          final quality = webPlayback ? null : ResolutionSelector(controller: controller);
          final line = webPlayback ? null : LineSelector(controller: controller);
          final split = webPlayback
              ? (controller.webSplit.hasSplit ? SplitSelector(controller: controller) : null)
              // `nativeSplit` 本身已经蕴含 `videoController != null`，
              // Dart 的流分析能把这条推出来，所以这里不再判空。
              : (nativeSplit ? NativeSplitSelector(controller: videoController) : null);
          final hasChips = quality != null || line != null || split != null;

          // 没有 chip 时这一行只剩文字：收窄高度的同时也不能再走「热度在上、
          // chip 在下」的堆叠分支 —— 那个分支里的 `selectorHeight` 会把收窄
          // 后的行高再撑回 48dp。
          final effectiveStacked = resolvePlaybackControlsStacked(
            width: constraints.maxWidth,
            textScale: textScale,
            showAudience: showAudience,
            hasChips: hasChips,
          );
          final rowHeight = playbackControlsRowHeight(
            contentHeight: contentHeight,
            stacked: effectiveStacked,
            showAudience: showAudience,
            textScale: textScale,
            hasChips: hasChips,
          );

          // 收窄到 0（既没有 chip 也没有热度）时连 Padding 都不建：一个零高的
          // SizedBox 里塞 Row 只会多一层无意义约束。
          if (rowHeight <= 0) return const SizedBox.shrink();

          return SizedBox(
            height: rowHeight,
            child: Padding(
              // Same 16dp inset as the room info; the chips keep a little room on
              // the right so a focused chip never touches the window edge.
              padding: const EdgeInsets.fromLTRB(16, 0, 12, 0),
              child: PlaybackControlsLayout(
                showAudience: showAudience,
                stacked: effectiveStacked,
                audienceHeight: audienceHeight,
                selectorHeight: selectorHeight,
                audience: AudienceInfo(controller: controller),
                // 空值而不是 SizedBox.shrink()：布局层会整格跳过，不留间隔。
                quality: quality,
                line: line,
                split: split,
              ),
            ),
          );
        }),
      ),
    );
  }
}
