import 'dart:io';
import 'dart:async';
import 'dart:developer' as developer;

import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/share_command_handler.dart';
import 'package:livepool/core/platform/windows_multi_instance_launcher.dart';
import 'package:livepool/domains/live/presentation/playback/dialogs/play_other.dart';
import 'package:livepool/domains/live/presentation/playback/dialogs/room_timer_dialog.dart';
import 'package:livepool/domains/live/presentation/playback/dialogs/room_volume_dialog.dart';
import 'package:livepool/domains/live/presentation/playback/dialogs/known_room_link_dialog.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/live_play_controller.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/local_interaction/local_interaction_sheet.dart';

class LivePlayMenuButton extends StatelessWidget {
  const LivePlayMenuButton({super.key, required this.controller});

  final LivePlayController controller;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<int>(
      tooltip: i18n('menu'),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      offset: const Offset(12, 0),
      position: PopupMenuPosition.under,
      constraints: anchoredMenuConstraints(context),
      onOpened: () {
        controller.updateUI(isMenuOpen: true);
      },
      onCanceled: () {
        controller.updateUI(isMenuOpen: false);
      },
      onSelected: (index) {
        _handleSelected(context, index);
      },
      itemBuilder: _buildItems,
      // 更多以前是个没有底的裸「四个圆点」，夹在两颗带底色的圆按钮之间，
      // 视觉上既不像按钮也不成一组。现在套上同一颗圆、同一档底色，
      // 三个按钮才读成一套；图标也留在**线稿**这一档（实心方块比左边两个
      // 线稿图标重得多，凑一起就抢戏了）。
      child: AppHeaderActionButton(
        icon: Remix.apps_2_line,
        backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
        foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }

  void _handleSelected(BuildContext context, int index) {
    switch (index) {
      case 0:
        _openLiveRoom();
        break;

      case 1:
        _switchLiveRoom(context);
        break;

      case 2:
        _castScreen(context);
        break;

      case 3:
        _showTimer(context);
        break;

      case 4:
        _showVolume(context);
        break;

      case 5:
        _getDirectLink(context);
        break;

      case 6:
        _shareRoom();
        break;

      case 7:
        _showLocalInteraction(context);
        break;

      case 8:
        _openNewWindow();
        break;
    }

    controller.updateUI(isMenuOpen: false);
  }

  void _openLiveRoom() {
    controller.openNaviteAPP();
  }

  void _switchLiveRoom(BuildContext context) {
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => PlayOther(controller: controller),
      ),
    );
  }

  void _castScreen(BuildContext context) {
    final detail = controller.state.value.room.detail;

    KnownRoomLinkDialog.castPlayUrlByRoomId(
      context: context,
      liveroom: detail ?? LiveRoom(roomId: '', platform: ''),
      isCurrentRoom: () =>
          !controller.isClosed &&
          detail != null &&
          (controller.state.value.room.detail?.hasSameIdentity(detail) ?? false),
    );
  }

  void _showTimer(BuildContext context) {
    RoomTimerDialog.show(context: context, controller: controller);
  }

  void _showVolume(BuildContext context) {
    RoomVolumeDialog.show(context: context, controller: controller);
  }

  void _getDirectLink(BuildContext context) {
    final detail = controller.state.value.room.detail;

    if (detail == null) {
      return;
    }

    KnownRoomLinkDialog.getPlayUrlByRoomId(
      context: context,
      liveroom: detail,
      isCurrentRoom: () =>
          !controller.isClosed && (controller.state.value.room.detail?.hasSameIdentity(detail) ?? false),
    );
  }

  void _shareRoom() {
    final detail = controller.state.value.room.detail;

    if (detail == null) {
      return;
    }

    ShareCommandHandler.instance.onShareRoomPressed(detail);
  }

  void _showLocalInteraction(BuildContext context) {
    if (!controller.localInteractionController.enabled.v) {
      return;
    }

    final detail = controller.state.value.room.detail;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) {
        return LocalInteractionSheet(
          controller: controller.localInteractionController,
          platform: detail?.platform ?? controller.site,
          onMessage: (message, showAsDanmaku) {
            controller.emitLocalMessage(message, showAsDanmaku: showAsDanmaku);
          },
        );
      },
    );
  }

  void _openNewWindow() {
    final detail = controller.state.value.room.detail;

    if (detail == null) {
      return;
    }

    WindowsMultiInstanceLauncher.launch(liveroom: detail).catchError((Object error, StackTrace stackTrace) {
      developer.log(
        'Open live room in a new Windows instance failed',
        name: 'LivePlayPage',
        error: error,
        stackTrace: stackTrace,
      );

      ToastUtil.show(i18n('open_new_window_failed'));
    });
  }

  List<PopupMenuEntry<int>> _buildItems(BuildContext context) {
    return [
      _item(value: 0, icon: Icons.open_in_new_rounded, text: i18n('open_live_room')),

      _item(value: 1, icon: Icons.swap_horiz_outlined, text: i18n('switch_live_room')),

      _item(value: 2, icon: Remix.tv_2_line, text: i18n('cast_screen')),

      _item(value: 3, icon: Remix.time_line, text: i18n('sleep_timer')),

      _item(value: 4, icon: Remix.volume_up_line, text: i18n('room_volume')),

      _fixedMuteItem(context),

      _item(value: 5, icon: Remix.link_m, text: i18n('toolbox_get_direct_link')),

      _item(value: 6, icon: RemixIcons.share_forward_line, text: i18n('share')),

      if (controller.localInteractionController.enabled.v)
        _item(value: 7, icon: Icons.auto_awesome_rounded, text: i18n('local_interaction_title')),

      if (Platform.isWindows) _item(value: 8, icon: Icons.open_in_new_rounded, text: i18n('open_room_in_new_window')),
    ];
  }

  /// 固定静音开关就放在菜单里。
  ///
  /// 「只看画面不出声」是播放页最常见的临时动作，专门跑一趟设置页太重。
  /// 这一项 `enabled: false`，所以不参与 `onSelected`：拨开关时菜单不会关，
  /// 用户可以接着点别的入口（关掉菜单再回来重开一次才是真的别扭）。
  PopupMenuEntry<int> _fixedMuteItem(BuildContext context) {
    return PopupMenuItem<int>(
      key: const ValueKey('play-fixed-mute-item'),
      enabled: false,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Obx(
        () => FixedMuteMenuTile(
          muted: SettingsService.to.vol.globalVolumeMute.v,
          onChanged: (bool value) => SettingsService.to.vol.globalVolumeMute.v = value,
        ),
      ),
    );
  }

  PopupMenuItem<int> _item({required int value, required IconData icon, required String text}) {
    return PopupMenuItem<int>(
      value: value,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: MenuListTile(leading: Icon(icon, size: 20), text: text),
    );
  }
}

/// 菜单里的「固定静音」一行。
///
/// 单独抽出来是为了能直接测「拨开关就回调、菜单不参与选中」这条交互：
/// 外面那层 `PopupMenuItem` 是 disabled 的，菜单不会因为拨开关而关掉，
/// 行本身的样式与其它菜单项对齐（20dp 图标 + labelMedium 文字）。
@visibleForTesting
class FixedMuteMenuTile extends StatelessWidget {
  const FixedMuteMenuTile({super.key, required this.muted, required this.onChanged});

  final bool muted;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(
          muted ? Remix.volume_mute_line : Remix.volume_up_line,
          size: 20,
          color: muted ? colors.error : colors.onSurfaceVariant,
        ),
        const SizedBox(width: 12),
        Text(i18n('global_mute'), style: Theme.of(context).textTheme.labelMedium?.copyWith(color: colors.onSurface)),
        const Spacer(),
        // 菜单行高只有 48dp，默认 48dp 的开关会把它顶出去。
        SizedBox(
          height: 36,
          child: FittedBox(
            child: Switch.adaptive(
              key: const ValueKey('play-fixed-mute-switch'),
              value: muted,
              onChanged: onChanged,
            ),
          ),
        ),
      ],
    );
  }
}
