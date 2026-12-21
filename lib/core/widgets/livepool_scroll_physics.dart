import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:livepool/core/platform/platform_utils.dart';

/// Uses the native touch model instead of forcing the iOS spring model on
/// Android and desktop lists.
///
/// 鸿蒙上列表越界拖动会停在内容外的空白区（左滑右滑、上拉下拉都没有边界），
/// 松手也不回位。这里把鸿蒙改成 [LivePoolBoundedScrollPhysics]：内容到边界
/// 就停住，既不会出现越界空白，也不会出现滚不到头的错觉。
class LivePoolScrollPhysics extends ScrollPhysics {
  const LivePoolScrollPhysics({super.parent});

  @override
  ScrollPhysics applyTo(ScrollPhysics? ancestor) {
    final resolvedParent = buildParent(ancestor);
    if (PlatformUtils.isOhos) return LivePoolBoundedScrollPhysics(parent: resolvedParent);
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS => BouncingScrollPhysics(parent: resolvedParent),
      _ => ClampingScrollPhysics(parent: resolvedParent),
    };
  }
}

/// A platform-independent hard boundary for navigation strips and paged views.
///
/// Content lists keep [LivePoolScrollPhysics] so iOS/macOS retain their native
/// spring. Navigation, filters and other finite selectors must never expose an
/// offset before their first item or after their last item, even when their
/// contents shrink while the route stays mounted.
class LivePoolBoundedScrollPhysics extends ClampingScrollPhysics {
  const LivePoolBoundedScrollPhysics({super.parent});

  @override
  LivePoolBoundedScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return LivePoolBoundedScrollPhysics(parent: buildParent(ancestor));
  }

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    final adjusted = super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
    return adjusted.clamp(newPosition.minScrollExtent, newPosition.maxScrollExtent).toDouble();
  }
}

/// Short enough to feel immediate on high-refresh displays while leaving the
/// tab indicator and page transition enough frames to remain visually linear.
const Duration livePoolTabTransitionDuration = Duration(milliseconds: 220);
