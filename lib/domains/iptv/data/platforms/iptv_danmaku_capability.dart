import 'package:livepool/shared/platforms/live_danmaku_capability.dart';

mixin IptvDanmakuCapability on LiveDanmakuCapabilityDefaults {
  @override
  bool get connectsDanmakuOnRoomEntry => false;
}
