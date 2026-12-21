import 'package:livepool/shared/platforms/live_danmaku_capability.dart';

mixin CcDanmakuCapability on LiveDanmakuCapabilityDefaults {
  @override
  bool get connectsDanmakuOnRoomEntry => false;
}
