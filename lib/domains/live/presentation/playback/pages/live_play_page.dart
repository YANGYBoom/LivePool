import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/platform_utils.dart';
import 'package:livepool/domains/live/domain/global_player_service.dart';
import 'package:livepool/core/player/presentation/player_back_scope.dart';
import 'package:livepool/domains/live/presentation/playback/states/ui_state.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/keyboard/video_keyboard.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/route_settled_builder.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/layout/live_play_content.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/live_play_controller.dart';

class LivePlayPage extends GetView<LivePlayController> {
  const LivePlayPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final manager = GlobalPlayerService.instance.player;
      // 「进小窗就换布局」只对「系统把应用窗口本身缩成小窗」的平台成立（Android）。
      // 鸿蒙的小窗是另开的系统窗口，应用页并没有变小：这时还按 isInPip 切成小窗版，
      // 前台会整页变成一块黑底加一个小窗画面（真机实测，从播放页小窗按钮触发时
      // 直接看到这画面）。鸿蒙只把 isInPip 当作「系统小窗在出画」的状态标记。
      final bool pipShrinksApp = pipShrinksAppWindow(isOhos: PlatformUtils.isOhos);
      final isInPip = pipShrinksApp && (manager.isInPip.value || manager.isPipPreparing.value);

      final state = controller.state.value;
      final mode = state.ui.screenMode;
      final videoController = state.player.videoController;
      final player = GlobalPlayerService.instance.player;
      final presentationActive =
          !isInPip &&
          (mode != VideoMode.normal ||
              player.isSystemFullscreen.value ||
              player.isWindowFullscreen.value ||
              player.isWebFullscreen.value);

      final child = LivePlayContent(controller: controller, isInPip: isInPip, mode: mode);

      final content = _withLocalGiftEffect(child);

      // The room is black by design - but a wallpaper is meant to run through
      // the whole app, so the windowed canvas steps aside while one is showing.
      // Presentation modes (fullscreen, PiP, portrait placement) keep their own
      // opaque backdrop: there the video is the only subject on screen.
      final bool wallpaperOwnsCanvas = AppCanvasScope.ownedByBackgroundOf(context);
      final Color canvasColor = wallpaperOwnsCanvas && !isInPip && !presentationActive
          ? Colors.transparent
          : Colors.black;

      // Keep desktop route shortcuts mounted even when metadata loading ends
      // in an offline/error placeholder before a VideoController exists.
      // Otherwise the visible back button works while Escape silently does
      // nothing on exactly those failure states.
      final page = VideoKeyboardShortcuts(
        controller: videoController,
        onExitWebFullscreen: controller.exitWebFullscreen,
        child: Container(color: canvasColor, width: double.infinity, height: double.infinity, child: content),
      );

      return RouteSettledCallback(
        onSettled: controller.startInitialLoad,
        child: PlayerBackScope(
          presentationActive: presentationActive,
          onExitPresentation: controller.exitPresentationForSystemBack,
          child: page,
        ),
      );
    });
  }

  Widget _withLocalGiftEffect(Widget child) {
    final message = controller.localGiftEffect.value;

    if (message == null) {
      return child;
    }

    final color = Color.fromARGB(255, message.color.r, message.color.g, message.color.b);

    final fullEffect = message.data is Map && message.data['effect'] == 'full';

    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        IgnorePointer(
          child: Center(
            child: TweenAnimationBuilder<double>(
              key: ValueKey(message),
              tween: Tween(begin: .72, end: 1),
              duration: const Duration(milliseconds: 420),
              curve: Curves.easeOutBack,
              builder: (context, scale, effectChild) {
                return Transform.scale(scale: scale, child: effectChild);
              },
              child: Container(
                constraints: BoxConstraints(maxWidth: fullEffect ? 440 : 320),
                padding: EdgeInsets.symmetric(horizontal: fullEffect ? 28 : 20, vertical: fullEffect ? 24 : 14),
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [color.withValues(alpha: .94), Colors.black.withValues(alpha: .78)]),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: Colors.white.withValues(alpha: .45)),
                  boxShadow: [BoxShadow(color: color.withValues(alpha: .55), blurRadius: fullEffect ? 42 : 24)],
                ),
                child: Text(
                  message.message,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white, fontSize: fullEffect ? 20 : 16, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 系统画中画是否会把「应用窗口本身」缩成小窗。
///
/// Android 走系统 PiP，应用窗口被缩小，页面要跟着切成小窗版布局；
/// 鸿蒙的 PiP 是另开的系统窗口，应用页尺寸不变，只能把 isInPip 当状态标记，
/// 否则前台会出现「整页黑底 + 小窗画面」的错误布局。
bool pipShrinksAppWindow({required bool isOhos}) => !isOhos;
