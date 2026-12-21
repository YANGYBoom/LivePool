import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:livepool/core/platform/platform_utils.dart';

/// 导入书签/密码时选择文件并读取文本内容。
///
/// 鸿蒙走原生 DocumentViewPicker 桥（见 FileImportBridge.ets），
/// 其他平台用 file_picker，取消或读取失败统一返回 null。
class ImportFilePicker {
  ImportFilePicker._();

  static const MethodChannel _channel = MethodChannel('livepool/file_import');

  /// 选一个文件并把**路径**交给调用方（用于 ZIP 之类的二进制文件）。
  ///
  /// 鸿蒙没有 file_picker 实现，走原生桥：选择器返回 URI，原生侧先复制到应用
  /// 缓存目录，再把可读的沙箱路径回传。
  static Future<String?> pickFilePath({required List<String> extensions}) async {
    if (PlatformUtils.isOhos) {
      try {
        final path = await _channel.invokeMethod<String>('pickFile', jsonEncode({'extensions': extensions}));
        return (path == null || path.isEmpty) ? null : path;
      } catch (_) {
        return null;
      }
    }
    try {
      final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: extensions);
      if (picked.isEmpty) return null;
      return picked.first.path;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> pickText({required List<String> extensions}) async {
    if (PlatformUtils.isOhos) {
      try {
        final content = await _channel.invokeMethod<String>('pickText', jsonEncode({'extensions': extensions}));
        return (content == null || content.isEmpty) ? null : content;
      } catch (_) {
        return null;
      }
    }
    try {
      final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: extensions);
      if (picked.isEmpty) return null;
      final bytes = await picked.first.readAsBytes();
      if (bytes.isEmpty) return null;
      return utf8.decode(bytes, allowMalformed: true);
    } catch (_) {
      return null;
    }
  }
}
