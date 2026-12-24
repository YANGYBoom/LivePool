import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:livepool/core/models/live_room.dart';

class LocalNotificationPermission {
  const LocalNotificationPermission({required this.enabled, this.error});

  final bool enabled;
  final String? error;
}

class LocalNotificationResult {
  const LocalNotificationResult({required this.ok, this.error});

  final bool ok;
  final String? error;
}

/// 点击本地通知时携带的来源信息。开播提醒会写入平台与房间号，
/// 首页收到后通过正常直播间入口打开。
class LocalNotificationTap {
  const LocalNotificationTap({
    this.type = '',
    this.platform = '',
    this.roomId = '',
    this.nick = '',
    this.title = '',
    this.avatar = '',
    this.userId = '',
  });

  final String type;
  final String platform;
  final String roomId;
  final String nick;
  final String title;
  final String avatar;
  final String userId;

  bool get hasRoom => platform.trim().isNotEmpty && roomId.trim().isNotEmpty;

  LiveRoom? toLiveRoom() {
    if (!hasRoom) return null;
    return LiveRoom(
      platform: platform.trim().toLowerCase(),
      roomId: roomId.trim(),
      userId: userId.trim(),
      nick: nick,
      title: title,
      avatar: avatar,
      status: false,
      liveStatus: LiveStatus.unknown,
    );
  }
}

/// 本地通知桥：HarmonyOS 侧由 `LocalNotificationBridge` 实现，其余平台
/// 返回未授权/不支持，不抛异常，方便设置页在鸿蒙之外复用。
class LocalNotificationService {
  LocalNotificationService._();

  static const MethodChannel channel = MethodChannel('livepool/local_notification');

  static final StreamController<LocalNotificationTap> _tapController =
      StreamController<LocalNotificationTap>.broadcast();
  static Future<void>? _initializeFuture;
  static LocalNotificationTap? _launchTap;

  /// 应用运行期间点击通知的事件流。
  static Stream<LocalNotificationTap> get taps => _tapController.stream;

  /// 注册原生点击回调并取走冷启动暂存的点击 payload。
  ///
  /// 重复调用复用同一个 Future；其他平台缺少通道时静默降级。
  static Future<void> initialize() {
    return _initializeFuture ??= _initialize();
  }

  static Future<void> _initialize() async {
    channel.setMethodCallHandler((call) async {
      if (call.method != 'notificationTapped') return;
      final tap = _decodeTap(call.arguments);
      if (tap != null) _tapController.add(tap);
    });
    try {
      final raw = await channel.invokeMethod<dynamic>('takePendingNotificationPayload');
      final tap = _decodeTap(raw);
      if (tap != null) _launchTap = tap;
    } on MissingPluginException {
      // 非鸿蒙平台没有通知桥。
    } on PlatformException {
      // 原生侧暂不可用时保持冷启动正常。
    }
  }

  static LocalNotificationTap? takeLaunchTap() {
    final tap = _launchTap;
    _launchTap = null;
    return tap;
  }

  static LocalNotificationPermission _decodePermission(dynamic raw) {
    final map = _decodeMap(raw);
    return LocalNotificationPermission(
      enabled: map['enabled'] == true,
      error: map['error'] is String ? map['error'] as String : null,
    );
  }

  static LocalNotificationResult _decodeResult(dynamic raw) {
    final map = _decodeMap(raw);
    return LocalNotificationResult(
      ok: map['ok'] == true,
      error: map['error'] is String ? map['error'] as String : null,
    );
  }

  static LocalNotificationTap? _decodeTap(dynamic raw) {
    final map = _decodeMap(raw);
    if (map.isEmpty) return null;
    String text(String key) => map[key] is String ? (map[key] as String).trim() : '';
    final tap = LocalNotificationTap(
      type: text('type'),
      platform: text('platform'),
      roomId: text('roomId'),
      nick: text('nick'),
      title: text('title'),
      avatar: text('avatar'),
      userId: text('userId'),
    );
    return tap.type.isEmpty && !tap.hasRoom ? null : tap;
  }

  static Map<dynamic, dynamic> _decodeMap(dynamic raw) {
    if (raw is Map) return Map<dynamic, dynamic>.from(raw);
    if (raw is String && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return Map<dynamic, dynamic>.from(decoded);
      } on FormatException {
        // Fall through to empty payload.
      } on TypeError {
        // Fall through to empty payload.
      }
    }
    return const <dynamic, dynamic>{};
  }

  static Future<LocalNotificationPermission> isNotificationEnabled() async {
    try {
      final raw = await channel.invokeMethod<dynamic>('isNotificationEnabled');
      return _decodePermission(raw);
    } on MissingPluginException {
      return const LocalNotificationPermission(enabled: false, error: 'unsupported platform');
    } on PlatformException catch (e) {
      return LocalNotificationPermission(enabled: false, error: e.message ?? e.code);
    }
  }

  static Future<LocalNotificationPermission> requestNotificationPermission() async {
    try {
      final raw = await channel.invokeMethod<dynamic>('requestNotificationPermission');
      return _decodePermission(raw);
    } on MissingPluginException {
      return const LocalNotificationPermission(enabled: false, error: 'unsupported platform');
    } on PlatformException catch (e) {
      return LocalNotificationPermission(enabled: false, error: e.message ?? e.code);
    }
  }

  /// 拉起系统里本应用的通知设置页（HarmonyOS 半模态）。
  ///
  /// 部分真机的 [requestNotificationPermission] 会直接失败且不弹授权框，
  /// 这时只能引导用户手动打开开关，见 `LocalNotificationBridge.openSettingsPayload`。
  static Future<LocalNotificationResult> openNotificationSettings() async {
    try {
      final raw = await channel.invokeMethod<dynamic>('openNotificationSettings');
      return _decodeResult(raw);
    } on MissingPluginException {
      return const LocalNotificationResult(ok: false, error: 'unsupported platform');
    } on PlatformException catch (e) {
      return LocalNotificationResult(ok: false, error: e.message ?? e.code);
    }
  }

  static Future<LocalNotificationResult> show({
    required String title,
    required String text,
    int id = 1001,
    Map<String, dynamic>? payload,
  }) async {
    try {
      final raw = await channel.invokeMethod<dynamic>('showNotification', <String, dynamic>{
        'id': id,
        'title': title,
        'text': text,
        'payload': payload == null ? '' : jsonEncode(payload),
      });
      return _decodeResult(raw);
    } on MissingPluginException {
      return const LocalNotificationResult(ok: false, error: 'unsupported platform');
    } on PlatformException catch (e) {
      return LocalNotificationResult(ok: false, error: e.message ?? e.code);
    }
  }
}
