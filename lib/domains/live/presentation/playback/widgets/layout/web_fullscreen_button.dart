import 'dart:async';

import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/domain/global_player_service.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/live_play_controller.dart';

/// 网页播放房间画面右下角的「网页全屏」按钮（虎牙同款）。
///
/// 网页播放（小心心这类只有内嵌网页的平台）没有原生控制条，画面右下角一直是
/// 空的。这里补一个半透明圆角按钮：点一下把播放页外壳（标题栏、信息块、清晰度
/// 行）全部收掉、让画面撑满整屏，再点一下还原。和系统全屏不同，它不换朝向、
/// 不重载内嵌网页。
/// 按钮离屏幕边缘的留白：全屏时 SafeArea 被关掉，必须自己把系统圆角/刘海
/// 的安全区补回来，否则按钮会贴在圆角上，手指也容易误触系统手势。
EdgeInsets webFullscreenButtonInset(EdgeInsets viewPadding, {required bool webFullscreen}) {
  final EdgeInsets safe = webFullscreen ? viewPadding : EdgeInsets.zero;
  return EdgeInsets.only(right: 16 + safe.right, bottom: 18 + safe.bottom);
}

class WebFullscreenButton extends StatelessWidget {
  const WebFullscreenButton({super.key, required this.controller});

  final LivePlayController controller;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final expanded = GlobalPlayerService.instance.player.isWebFullscreen.value;
      return Material(
        color: Colors.black.withValues(alpha: 0.42),
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: IconButton(
          key: const ValueKey('web-fullscreen-action'),
          tooltip: i18n(expanded ? 'exit_fullscreen' : 'enter_fullscreen'),
          visualDensity: VisualDensity.standard,
          constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
          padding: EdgeInsets.zero,
          iconSize: 24,
          onPressed: () => unawaited(controller.toggleWebFullscreen()),
          icon: Icon(
            expanded ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
            color: Colors.white,
            size: 24,
          ),
        ),
      );
    });
  }
}
