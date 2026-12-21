import 'package:flutter/foundation.dart';
import 'package:livepool/core/models/live_room.dart';

@immutable
class RoomState {
  static const Object _notProvided = Object();
  final LiveRoom? detail;
  final bool isLiving;
  final bool success;
  final bool isLoading;
  final String? loadError;

  /// 只能用网页播放器播的房间（例如声网 RTC 直播间）的网页地址。
  /// 非空时播放页把视频区域换成内嵌 WebView，不再走内置播放器。
  final String webPlaybackUrl;

  const RoomState({
    this.detail,
    this.isLiving = true,
    this.success = false,
    this.isLoading = false,
    this.loadError,
    this.webPlaybackUrl = '',
  });

  bool get hasRoom => detail != null;

  RoomState copyWith({
    LiveRoom? detail,
    bool? isLiving,
    bool? success,
    bool? isLoading,
    Object? loadError = _notProvided,
    Object? webPlaybackUrl = _notProvided,
  }) {
    return RoomState(
      detail: detail ?? this.detail,
      isLiving: isLiving ?? this.isLiving,
      success: success ?? this.success,
      isLoading: isLoading ?? this.isLoading,
      loadError: identical(loadError, _notProvided) ? this.loadError : loadError as String?,
      webPlaybackUrl: identical(webPlaybackUrl, _notProvided) ? this.webPlaybackUrl : webPlaybackUrl as String,
    );
  }

  RoomState clearError() {
    return RoomState(
      detail: detail,
      isLiving: isLiving,
      success: success,
      isLoading: isLoading,
      loadError: null,
      webPlaybackUrl: webPlaybackUrl,
    );
  }
}
