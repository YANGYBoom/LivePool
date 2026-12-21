import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/split_region.dart';

/// 把视频画面裁成 [splitRegion] 那一块，铺满外层给的空间。
///
/// **只裁画面，不碰弹幕和控制条**。它们在播放器的 Stack 里是 [VideoPlayer] 的
/// 兄弟节点，这个 widget 包在视频 widget 外面而不是包整个 Stack，所以拖动进度、
/// 弹幕滚动、手势区都保持原样。把裁剪套在整个 Stack 外面会把弹幕一起放大裁掉，
/// 那是另一个功能，不是这里要的。
///
/// 三层结构对应一次 cover 变换：
/// - [ClipRect]：切掉放大后溢出的部分，这是「只留一个人」真正生效的地方；
/// - [Transform]：等比放大 + 平移，把目标区域挪到视口正中；
/// - 原视频 widget：尺寸、比例、解码全部交给播放器，这里不干预。
class SplitRegionView extends StatelessWidget {
  const SplitRegionView({
    super.key,
    required this.region,
    required this.videoWidget,
    required this.videoWidth,
    required this.videoHeight,
    this.fit = BoxFit.contain,
  });

  /// 要保留的区域，归一化坐标。null 表示不裁剪，直接铺满。
  final SplitRegion? region;

  final Widget videoWidget;

  /// 视频原始像素尺寸，用来算适配之后的真实显示区域。
  /// 为 0 表示尺寸事件还没到，此时不裁剪——先按 16:9 猜一个会让画面在
  /// 尺寸到达的瞬间跳一下。
  final double videoWidth;
  final double videoHeight;

  /// 播放器当前的画面适配档位。
  ///
  /// 裁剪几何跟着它走：`cover` 已经把画面铺满视口了，这时候再减黑边就会偏。
  /// 默认 `contain` 是为了让不关心这件事的调用点保持原有行为。
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final SplitRegion? target = region;
    if (target == null || !target.isValid) return videoWidget;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double viewportWidth = constraints.maxWidth;
        final double viewportHeight = constraints.maxHeight;
        if (!viewportWidth.isFinite ||
            !viewportHeight.isFinite ||
            viewportWidth <= 0 ||
            viewportHeight <= 0) {
          return videoWidget;
        }

        final Rect displayRect = videoDisplayRectForFit(
          fit: fit,
          viewportWidth: viewportWidth,
          viewportHeight: viewportHeight,
          videoWidth: videoWidth,
          videoHeight: videoHeight,
        );
        final SplitTransform? transform = computeSplitTransform(
          displayRect: displayRect,
          region: target,
          viewportWidth: viewportWidth,
          viewportHeight: viewportHeight,
        );
        // 尺寸没到 / 区域非法：保持原样，不裁。宁可短暂看到完整画面，
        // 也不要先裁一刀再跳回来。
        if (transform == null) return videoWidget;

        return ClipRect(
          child: Transform(
            // 缩放原点放在显示区域左上角，位移才有确定含义。
            alignment: Alignment.topLeft,
            transform: Matrix4.identity()
              ..translateByDouble(transform.dx, transform.dy, 0, 1)
              ..scaleByDouble(transform.scale, transform.scale, 1, 1),
            child: videoWidget,
          ),
        );
      },
    );
  }
}

/// 当前播放计划生效的裁剪区域。null 表示整幅画面。
///
/// 抽成顶层函数是为了让「什么时候该裁」这条规则能被单测盯住：裁剪一旦在
/// 不支持的场景（单主播房、竖屏流）里生效，用户会看到一个被放大到失真的画面。
SplitRegion? splitRegionFor({
  required SplitRegion? requested,
  required bool isPlaying,
  required double videoWidth,
  required double videoHeight,
}) {
  if (requested == null || !requested.isValid) return null;
  // 没在播的时候裁剪只会放大封面图/失败遮罩，没有意义。
  if (!isPlaying) return null;
  if (videoWidth <= 0 || videoHeight <= 0) return null;
  return requested;
}