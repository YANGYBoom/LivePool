import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/presentation/playback/states/player_state.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/live_play_controller.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/resolution_selector/playback_choice_button.dart';

/// 线路入口，和清晰度一样用紧贴按钮的弹出菜单。线路通常只有两三条，
/// 底部弹窗那种 55% 屏高的空壳没有意义。
class LineSelector extends StatelessWidget {
  const LineSelector({super.key, required this.controller});
  final LivePlayController controller;

  String _name(int index) => i18n('toolbox_line', args: {'index': (index + 1).toString()});

  @override
  Widget build(BuildContext context) => Obx(() {
    final state = controller.state.value;
    if (!state.room.success || !state.player.hasPlaybackSource || state.player.lineCount <= 0) {
      return const SizedBox.shrink();
    }
    final switching = controller.playerController.isStreamSwitching.value;
    final colors = Theme.of(context).colorScheme;
    final currentIndex = state.player.currentLineIndex.clamp(0, state.player.lineCount - 1);

    return PopupMenuButton<int>(
      key: const ValueKey('room-line-selector'),
      tooltip: i18n('select_play_line'),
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
        if (!latest.room.success ||
            !latest.player.hasPlaybackSource ||
            index >= latest.player.lineCount) {
          return;
        }
        await controller.setResolution(ReloadDataType.changeLine, latest.player.currentQuality, index);
      },
      itemBuilder: (_) => <PopupMenuEntry<int>>[
        for (int index = 0; index < state.player.lineCount; index++)
          PopupMenuItem<int>(
            value: index,
            child: MenuListTile(
              leading: index == currentIndex
                  ? Icon(Icons.check_rounded, size: 20, color: colors.primary)
                  : const SizedBox(width: 20),
              text: _name(index),
            ),
          ),
      ],
      // 内层 InkWell 必须屏蔽，否则点击到不了外层 PopupMenuButton。
      child: IgnorePointer(
        child: PlaybackChoiceButton(
          icon: Icons.route_rounded,
          label: _name(currentIndex),
          tooltip: i18n('select_play_line'),
          onPressed: switching ? null : () {},
        ),
      ),
    );
  });
}
