import 'dart:convert';

import 'package:flutter/services.dart';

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

/// 本地通知桥：HarmonyOS 侧由 `LocalNotificationBridge` 实现，其余平台
/// 返回未授权/不支持，不抛异常，方便设置页在鸿蒙之外复用。
class LocalNotificationService {
  LocalNotificationService._();

  static const MethodChannel channel = MethodChannel('livepool/local_notification');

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
