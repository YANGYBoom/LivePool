import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/domain/global_player_service.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/live_play_controller.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/resolution_selector/playback_choice_button.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/split_region.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/split_region_picker.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/video_controller.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/web_split_controller.dart';

/// PK / 连麦分屏的单人视角切换入口。
///
/// 之前这个入口只活在内嵌网页底部一条浮在画面上的条里 —— 网页自己的控件和
/// 系统沉浸底栏都能把它盖住，等于不存在。现在它和清晰度、线路并排站在播放器
/// 控制条上：位置固定、不跟网页内容抢层级。
///
/// 只在页面确认有两格以上时才出现。单主播房间硬给一个按钮，点下去什么都不会
/// 发生，比没有按钮更糟。
class SplitSelector extends StatelessWidget {
  const SplitSelector({super.key, required this.controller});

  final LivePlayController controller;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller.webSplit,
      builder: (context, _) {
        final split = controller.webSplit;
        if (!split.hasSplit) return const SizedBox.shrink();
        final colors = Theme.of(context).colorScheme;
        final names = split.names;
        // 左侧间距由 PlaybackControlsLayout 在相邻 chip 之间补，这里不再自带：
        // 网页播放时它是这一行的第一个 chip，自带间隔会和上面信息块的 16dp
        // 内缩线错开 8dp。
        return PopupMenuButton<int>(
          key: const ValueKey('room-split-selector'),
          tooltip: i18nOr('web_split_switch_desc', '切换 PK 分屏视角，只看其中一位主播'),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          color: colors.surfaceContainerLow,
          position: PopupMenuPosition.under,
          offset: const Offset(12, 0),
          constraints: anchoredMenuConstraints(context),
          onOpened: () => controller.updateUI(isMenuOpen: true),
          onCanceled: () => controller.updateUI(isMenuOpen: false),
          onSelected: (index) {
            controller.updateUI(isMenuOpen: false);
            if (index == -1) {
              final current = split.focused;
              if (current >= 0) split.toggleSplitFocus(current);
              return;
            }
            if (index >= 0 && index < names.length) split.toggleSplitFocus(index);
          },
          itemBuilder: (_) => <PopupMenuEntry<int>>[
            for (int index = 0; index < names.length; index++)
              PopupMenuItem<int>(
                value: index,
                child: MenuListTile(
                  leading: Icon(
                    split.focused == index ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
                    size: 20,
                  ),
                  text: names[index].trim().isEmpty ? i18nOr('web_split_unnamed', '主播') : names[index].trim(),
                  trailing: split.focused == index
                      ? Icon(Icons.check_rounded, size: 18, color: colors.primary)
                      : null,
                ),
              ),
            if (split.isFocused)
              PopupMenuItem<int>(
                value: -1,
                child: MenuListTile(
                  leading: const Icon(Icons.grid_view_rounded, size: 20),
                  text: i18nOr('web_split_show_all', '显示全部画面'),
                ),
              ),
          ],
          child: IgnorePointer(
            child: PlaybackChoiceButton(
              icon: split.isFocused ? Icons.fullscreen_exit_rounded : Icons.grid_view_rounded,
              label: split.isFocused ? _focusLabel(split) : i18nOr('web_split_switch', 'PK 分屏'),
              tooltip: i18nOr('web_split_switch_desc', '切换 PK 分屏视角，只看其中一位主播'),
              onPressed: () {},
            ),
          ),
        );
      },
    );
  }

  /// 已进单人视角时，chip 直接显示「正在看谁」，不用打开菜单才知道。
  ///
  /// 这里收的是控制器而不是 `SplitSnapshot`：快照类型带 `@visibleForTesting`，
  /// 只允许在定义它的文件和测试里出现，UI 层通过控制器的 getter 读同一份数据。
  String _focusLabel(WebSplitController split) {
    final index = split.focused;
    final names = split.names;
    if (index < 0 || index >= names.length) return i18nOr('web_split_switch', 'PK 分屏');
    final name = names[index].trim();
    return name.isEmpty ? i18nOr('web_split_switch', 'PK 分屏') : name;
  }
}

/// 原生流房间的「PK 分屏」入口，和信息行里的清晰度、线路并排。
///
/// 和 [SplitSelector] 的差别只有一处：状态源不同。网页播放的格子数量由页面
/// 通过 `plSplitState` 上报，原生流没有这个上报，只能靠进房时从画面里认。
///
/// **显隐由调用方决定**：`resolutions_row.dart` 在画面里认出两格以上（或用户
/// 已经手动选区）时才把它挂到信息行上，单人房这一格直接留空。之所以不在这个
/// widget 内部再判一次，是因为「挂不挂」影响的是信息行的布局 —— 先挂上一个
/// 随后收成零宽的 chip，会在「观看 211 |」后面留一根没有下文的竖线。
class NativeSplitSelector extends StatelessWidget {
  const NativeSplitSelector({super.key, required this.controller});

  final VideoController controller;

  Future<void> _choose(BuildContext context) async {
    controller.isMenuOpen.value = true;
    try {
      // 用对话框而不是底部弹层：面板本身是一张尺寸自适应的卡（识别出格子时
      // 是一张缩略图 + 按钮，认不出时是一排分区胶囊），高度差别很大，底部
      // 弹层还要给两者各挑一个固定高度，选小了就溢出。
      // 缩略图的比例取真实视频尺寸：竖屏连麦按 16:9 画，格子会被压扁，用户
      // 按缩略图上的「左边那块」去点，裁出来的是别处。尺寸还没到（0）时交给
      // 面板自己回退到 16:9。
      final geometry = GlobalPlayerService.instance.player.videoGeometry;
      final double videoAspect = (geometry.height > 0) ? geometry.width / geometry.height : 0;
      await showDialog<void>(
        context: context,
        barrierColor: Colors.black.withValues(alpha: 0.6),
        useSafeArea: true,
        builder: (dialogContext) => Dialog(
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
                aspectRatio: videoAspect,
                onSelected: (SplitRegion? region) {
                  // 选一块就关面板：用户对「点了没反应」的容忍度极低，而这里
                  // 真正的反馈发生在面板背后 —— 画面被裁了。留在原地盯着一块
                  // 变色的胶囊，反而错过反馈。region 为 null 是「恢复整幅」，
                  // 同样是立刻生效，一样关。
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
      // 图标在裁剪生效时换成「退出全屏」那一对，用户不用点开菜单就知道自己
      // 正在单人视角里；文案保持「PK 分屏」不变 —— 原生流认不出每一格是谁，
      // 拼不出「正在看某某」这种名字，编一个假的比不显示更糟。
      final SplitRegion? region = controller.splitRegion.value;
      final active = region != null;
      return PlaybackChoiceButton(
        key: const ValueKey('room-native-split-selector'),
        icon: active ? Icons.fullscreen_exit_rounded : Icons.grid_view_rounded,
        label: i18nOr('web_split_switch', 'PK 分屏'),
        tooltip: active
            ? i18nOr('split_region_action', '只看一位')
            : i18nOr('web_split_switch_desc', '切换 PK 分屏视角，只看其中一位主播'),
        onPressed: () => _choose(context),
      );
    });
  }
}
