import 'dart:async';

import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/presentation/playback/states/room_state.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/live_play_controller.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/video_player.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/route_settled_builder.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/agora_xiaoxinxin_playback_view.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/web_playback_view.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/video_loading.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/placeholder/not_living_video_widget.dart';
import 'package:livepool/core/player/core/portrait_stream_support.dart';

class LivePlayVideo extends StatelessWidget {
  const LivePlayVideo({
    super.key,
    required this.controller,
    this.expandToParent = false,
    this.transparentSurface = false,
    this.videoViewportAspectRatio,
    this.portraitFullscreenDisplayMode,
    this.webFullscreen = false,
  });

  final LivePlayController controller;
  final bool expandToParent;
  final bool transparentSurface;
  final double? videoViewportAspectRatio;
  final PortraitFullscreenDisplayMode? portraitFullscreenDisplayMode;
  final bool webFullscreen;

  @override
  Widget build(BuildContext context) {
    return LivePlayVideoFrame(
      expandToParent: expandToParent,
      child: ColoredBox(
        color: transparentSurface ? Colors.transparent : Colors.black,
        child: Obx(() {
          final state = controller.state.value;
          // 只有网页播放器能播的房间：视频区域直接内嵌网页，不跳站点、不弹框。
          if (state.room.webPlaybackUrl.isNotEmpty) {
            // 分屏状态挂在播放页上，控制行（播放器控制条）读同一份源，用户才能
            // 在 PK 房里找到切换入口。ArkWeb 平台视图在推入转场期间创建会把
            // 整段转场冻住，等路由动画结束再挂。
            return RouteSettledBuilder(
              placeholder: const VideoLoading(),
              builder: (BuildContext context) => isLocalAgoraXiaoxinxinUrl(state.room.webPlaybackUrl)
                  ? AgoraXiaoxinxinPlaybackView(configUrl: state.room.webPlaybackUrl)
                  : WebPlaybackView(
                      url: state.room.webPlaybackUrl,
                      split: controller.webSplit,
                      webFullscreen: webFullscreen,
                    ),
            );
          }
          final videoController = state.player.videoController;
          if (videoController == null) {
            return switch (livePlayPlaceholderFor(state.room)) {
              LivePlayPlaceholder.loading => const VideoLoading(),
              LivePlayPlaceholder.loadFailed => RoomLoadFailedWidget(onRetry: controller.onInitPlayerState),
              LivePlayPlaceholder.notLiving => NotLivingVideoWidget(controller: controller),
            };
          }
          return Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(
                color: transparentSurface ? Colors.transparent : Colors.black,
                child: VideoPlayer(
                  controller: videoController,
                  surfaceColor: transparentSurface ? Colors.transparent : Colors.black,
                  videoViewportAspectRatio: videoViewportAspectRatio,
                  portraitFullscreenDisplayMode: portraitFullscreenDisplayMode,
                ),
              ),
            ],
          );
        }),
      ),
    );
  }
}

enum LivePlayPlaceholder { loading, loadFailed, notLiving }

/// What the video area shows before a player exists. A finished load that
/// recorded an error must not keep spinning: `isLiving` defaults to true, so
/// a failed room request previously left an endless spinner with no retry.
@visibleForTesting
LivePlayPlaceholder livePlayPlaceholderFor(RoomState room) {
  if (room.isLoading) return LivePlayPlaceholder.loading;
  if (room.loadError != null) return LivePlayPlaceholder.loadFailed;
  return room.isLiving ? LivePlayPlaceholder.loading : LivePlayPlaceholder.notLiving;
}

/// Leaving a room only floats a player that is actually presenting video.
/// A failed or never-opened room would otherwise leave an empty black window.
bool shouldFloatAfterLivePlayExit(RoomState room, {required bool hasVideo}) => hasVideo && room.loadError == null;

class RoomLoadFailedWidget extends StatelessWidget {
  const RoomLoadFailedWidget({super.key, required this.onRetry});

  final Future<Object?> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded, color: Colors.white70, size: 36),
            const SizedBox(height: 8),
            Text(
              i18n('get_room_info_failed_retry'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white),
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              key: const ValueKey('room-load-retry'),
              onPressed: () => unawaited(onRetry()),
              icon: const Icon(Icons.refresh_rounded),
              label: Text(i18n('retry')),
            ),
          ],
        ),
      ),
    );
  }
}

/// Keeps the legacy 16:9 contract for every ordinary landscape room.
///
/// Only a caller that already owns an explicit adaptive portrait/fullscreen
/// frame may opt into expansion. Making the generic video widget expand by
/// default lets an unrelated parent constraint change every playback mode at
/// once, which caused the v3.0.1 landscape/PiP regression.
@visibleForTesting
class LivePlayVideoFrame extends StatelessWidget {
  const LivePlayVideoFrame({super.key, required this.child, required this.expandToParent});

  final Widget child;
  final bool expandToParent;

  @override
  Widget build(BuildContext context) {
    if (expandToParent) return SizedBox.expand(child: child);
    return AspectRatio(aspectRatio: 16 / 9, child: child);
  }
}
