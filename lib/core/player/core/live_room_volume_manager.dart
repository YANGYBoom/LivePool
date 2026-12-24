import 'dart:io';

import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/core/config/volume_settings_controller.dart';
import 'package:livepool/core/storage/hive_rx.dart';
import 'package:livepool/core/config/settings_service.dart';

class LiveRoomVolumeManager {
  static String _getVolumeKey(LiveRoom liveroom) {
    final roomId = liveroom.roomId ?? '';
    final platform = liveroom.platform ?? '';
    return "room_vol_${platform.toLowerCase().trim()}_${roomId.trim()}";
  }

  /// 房间的记忆音量。
  ///
  /// 固定静音不在这里返回 0：它由播放器输出自己压住，记忆音量必须保持
  /// 原值，否则解除固定静音后所有直播间都会变成 0 且再也调不回来。
  static double getRoomVolume(LiveRoom liveroom) {
    final key = _getVolumeKey(liveroom);
    final volume = SettingsService.to.vol.roomVolumes[key];

    if (volume != null && volume.isFinite) return volume.clamp(0.0, 1.0).toDouble();

    return Platform.isAndroid || Platform.isIOS
        ? VolumeSettingsController.normalizeVolume(SettingsService.to.vol.defaultMobileVolume.v, fallback: 0.5)
        : VolumeSettingsController.normalizeVolume(SettingsService.to.vol.defaultDesktopVolume.v, fallback: 1.0);
  }

  static Future<void> saveRoomVolume(LiveRoom liveroom, double volume) async {
    if (!volume.isFinite) return;
    final key = _getVolumeKey(liveroom);
    final newMap = Map<String, double>.from(SettingsService.to.vol.roomVolumes);
    newMap[key] = volume.clamp(0.0, 1.0).toDouble();
    SettingsService.to.vol.roomVolumes = newMap;
  }
}
