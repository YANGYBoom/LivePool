import 'dart:convert';

import 'package:flutter/services.dart';

/// 鸿蒙文件系统桥：目录选择、向目录写入文本、打开目录。
///
/// file_picker / open_filex 没有鸿蒙实现，统一走原生 `livepool/file_system`
/// 通道（见 ohos/entry/src/main/ets/common/FileSystemBridge.ets）。
class FileSystemBridge {
  FileSystemBridge._();

  static const MethodChannel _channel = MethodChannel('livepool/file_system');

  static Future<String?> pickDirectory() async {
    try {
      final String? uri = await _channel.invokeMethod<String>('pickDirectory');
      if (uri == null || uri.isEmpty) return null;
      return uri;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> writeTextFile({
    required String directory,
    required String fileName,
    required String content,
  }) async {
    try {
      final bool? ok = await _channel.invokeMethod<bool>(
        'writeText',
        jsonEncode({'directory': directory, 'fileName': fileName, 'content': content}),
      );
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openDirectory(String path) async {
    try {
      final bool? ok = await _channel.invokeMethod<bool>('openDirectory', path);
      return ok == true;
    } catch (_) {
      return false;
    }
  }
}