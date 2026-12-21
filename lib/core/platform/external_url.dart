import 'package:flutter/services.dart';
import 'package:livepool/core/platform/platform_utils.dart';
import 'package:url_launcher/url_launcher.dart';

/// 打开外部链接（浏览器 / 对应 App）。
///
/// url_launcher 没有鸿蒙实现：`GeneratedPluginRegistrant.ets` 里没有它的条目，
/// 调用只会抛 MissingPluginException，表现为「点了没反应」。鸿蒙上改走原生通道
/// `livepool/url_open`（[UrlOpenBridge.ets]，内部用 openLink / startAbility）。
/// 其他平台保持原样。
class ExternalUrl {
  ExternalUrl._();

  static const MethodChannel _channel = MethodChannel('livepool/url_open');

  static Future<bool> open(String url) async {
    final String target = url.trim();
    if (target.isEmpty) return false;

    final Uri? uri = Uri.tryParse(target);
    if (uri == null) return false;

    if (PlatformUtils.isOhos) {
      try {
        final bool? ok = await _channel.invokeMethod<bool>('open', target);
        if (ok == true) return true;
      } catch (_) {
        // 通道没挂上时继续尝试通用实现，避免完全静默失败。
      }
    }

    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }
}
