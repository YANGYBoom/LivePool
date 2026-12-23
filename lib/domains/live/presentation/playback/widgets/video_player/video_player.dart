import 'package:livepool/core/index.dart';
import 'package:livepool/core/player/core/portrait_stream_support.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/split_region.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/split_region_view.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/video_controller.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/picture_cover.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/video_controller_panel.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/playback_failure_overlay.dart';
import 'package:livepool/domains/live/domain/global_player_service.dart';

class VideoPlayer extends StatefulWidget {
  final VideoController controller;
  final Color surfaceColor;
  final double? videoViewportAspectRatio;
  final PortraitFullscreenDisplayMode? portraitFullscreenDisplayMode;
  const VideoPlayer({
    super.key,
    required this.controller,
    this.surfaceColor = Colors.black,
    this.videoViewportAspectRatio,
    this.portraitFullscreenDisplayMode,
  });

  @override
  State<VideoPlayer> createState() => _VideoPlayerState();
}

class _VideoPlayerState extends State<VideoPlayer> {
  VideoController get controller => widget.controller;

  Widget _buildVideo() {
    return Obx(() {
      final player = GlobalPlayerService.instance.player;
      final hasError = controller.hasPlaybackError;
      final recovery = player.recoveryState.value;
      final failureReason = hasError && player.lastFailureReason != null
          ? playbackFailureReasonMessage(player.lastFailureReason!, attempts: recovery.attempt)
          : null;
      final recoveringMessage = !hasError && recovery.isRecovering ? playbackRecoveryProgressMessage(recovery) : null;

      return PlaybackFailureOverlay(
        hasError: hasError,
        failureReason: failureReason,
        recoveringMessage: recoveringMessage,
        onRetry: controller.refresh,
        child: player.getVideoWidgetCompat(
          SettingsService.to.player.videoFitIndex.v,
          fitList: SettingsService.to.player.videoFitArray,
          trackPipSource: true,
          pictureCover: pictureCoverFor(
            audioOnly: controller.audioOnlyState.value,
            dummyVideo: player.isDummyVideo.value,
            room: controller.room,
          ),
          controls: VideoControllerPanel(controller: controller),
          surfaceColor: widget.surfaceColor,
          videoViewportAspectRatio: widget.videoViewportAspectRatio,
          portraitFullscreenDisplayMode: widget.portraitFullscreenDisplayMode,
          // 只包视频层：弹幕、封面、控制条都是它的兄弟节点，不参与裁剪。
          videoWrapper: _wrapWithSplitRegion,
        ),
      );
    });
  }

  /// 把视频层包进裁剪层。没选区域 / 尺寸未到时原样返回。
  Widget _wrapWithSplitRegion(Widget video) {
    return Obx(() {
      // 视频原始像素尺寸来自播放器句柄，尺寸事件到达前是 0，此时不裁。
      final geometry = GlobalPlayerService.instance.player.videoGeometry;
      // 必须在这个 Obx 里读一次适配档位的响应式值：`resolvedVideoFitIndex`
      // 读的是普通 getter，Obx 追踪不到它，用户切档位时裁剪层不会重算，
      // 画面会停在按旧档位算出来的偏移上。读 `.value` 才建立订阅，值本身
      // 不用（下面直接用 resolved getter），所以显式丢弃结果。
      // ignore: unnecessary_statements
      SettingsService.to.player.videoFitIndex.value;
      final double width = geometry.width.toDouble();
      final double height = geometry.height.toDouble();
      final SplitRegion? region = splitRegionFor(
        requested: controller.splitRegion.value,
        isPlaying: !controller.hasPlaybackError,
        videoWidth: width,
        videoHeight: height,
      );
      if (region == null) return video;
      return SplitRegionView(
        region: region,
        videoWidget: video,
        videoWidth: width,
        videoHeight: height,
        // 适配档位要传到裁剪层：`cover` 已经铺满视口，再按 `contain` 减黑边
        // 会把位移算偏。索引和 fit 一一对应；用控制器现成的 resolved getter
        // 而不是在这里调 static 归一化，越界处理只留一处。
        fit: SettingsService.to.player.videoFitArray[SettingsService.to.player.resolvedVideoFitIndex],
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return _buildVideo();
  }
}
