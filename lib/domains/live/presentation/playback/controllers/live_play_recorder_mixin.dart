import 'package:livepool/core/index.dart';
import 'package:livepool/domains/recorder/presentation/pages/recorder/recorder_controller.dart';

/// Keeps the recorder dependency and record-center entry point separate from
/// the live playback controller's room, danmaku and presentation concerns.
mixin LivePlayRecorderMixin on GetxController {
  final RecorderController recorderController = Get.find<RecorderController>();

  /// Hides media_kit's native surface before opening the recorder route.
  ///
  /// Keeping the live route mounted preserves playback and room state.  The
  /// video layer policy decides whether the native texture is retained
  /// (Android) or detached (Windows). Restoration belongs to the route
  /// observer, which waits for the recorder route's reverse
  /// transition to finish before attaching a Windows texture again.
  Future<void> openRecordCenter() async {
    await Get.toNamed(RoutePath.kRecordPage);
  }
}
