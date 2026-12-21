import 'package:livepool/core/utils/live_quality_label.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/presentation/playback/states/player_state.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/live_play_controller.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/resolution_selector/playback_choice_button.dart';

/// 清晰度入口。按钮本身画的就是下拉箭头，配的必须是紧贴按钮的弹出菜单，
/// 不能是占 65% 屏高的底部弹窗——很多房间只有一档「原画」，弹出来是一大片
/// 空白，手指还要从画面底部抬起来找那一行。
class ResolutionSelector extends StatelessWidget {
  const ResolutionSelector({super.key, required this.controller});

  final LivePlayController controller;

  @override
  Widget build(BuildContext context) => Obx(() {
    final state = controller.state.value;
    if (!state.room.success || state.player.qualites.isEmpty) return const SizedBox.shrink();
    final switching = controller.playerController.isStreamSwitching.value;
    final colors = Theme.of(context).colorScheme;
    final current = state.player.currentQuality;

    return PopupMenuButton<int>(
      key: const ValueKey('room-quality-selector'),
      tooltip: i18n('toolbox_select_quality'),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      color: colors.surfaceContainerLow,
      position: PopupMenuPosition.under,
      offset: const Offset(12, 0),
      constraints: anchoredMenuConstraints(context),
      enabled: !switching,
      onOpened: () => controller.updateUI(isMenuOpen: true),
      onCanceled: () => controller.updateUI(isMenuOpen: false),
      onSelected: (index) async {
        controller.updateUI(isMenuOpen: false);
        final latest = controller.state.value;
        if (!latest.room.success || index >= latest.player.qualites.length) return;
        // 在选中这一刻重新核对房间状态，绝不拿弹窗打开时缓存的地址去换清晰度。
        await controller.setResolution(ReloadDataType.changeQuality, index, latest.player.currentLineIndex);
      },
      itemBuilder: (_) => <PopupMenuEntry<int>>[
        for (int index = 0; index < state.player.qualites.length; index++)
          PopupMenuItem<int>(
            value: index,
            child: MenuListTile(
              leading: index == current
                  ? Icon(Icons.check_rounded, size: 20, color: colors.primary)
                  : const SizedBox(width: 20),
              text: state.player.qualites[index].playbackLabel,
            ),
          ),
      ],
      // PlaybackChoiceButton 自己有 InkWell。不套 IgnorePointer 的话，内层
      // InkWell 会把点击吃掉，外层 PopupMenuButton 永远收不到手势。
      child: IgnorePointer(
        child: PlaybackChoiceButton(
          icon: Icons.high_quality_rounded,
          label: state.player.qualitySafe.playbackLabel,
          tooltip: i18n('toolbox_select_quality'),
          onPressed: switching ? null : () {},
          showProgress: switching,
        ),
      ),
    );
  });
}
