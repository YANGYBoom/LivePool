import 'plugin_proxy_url.dart';

/// Normalizes image links returned by the supported live platforms.
///
/// Several APIs still return protocol-relative CDN links (`//...`) while some
/// IPTV lists contain a host without a scheme. Flutter's network image loader
/// requires an absolute HTTP(S) URI.
String normalizeNetworkImageUrl(String? source) {
  var value = source?.trim() ?? '';
  if (value.isEmpty || value.toLowerCase() == 'null') return '';

  if (value.length >= 2 &&
      ((value.startsWith('"') && value.endsWith('"')) || (value.startsWith("'") && value.endsWith("'")))) {
    value = value.substring(1, value.length - 1).trim();
  }
  if (value.isEmpty) return '';
  if (value.startsWith('//')) return 'https:$value';

  final uri = Uri.tryParse(value);
  if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty) return value;
  if (!value.contains(' ') && RegExp(r'^[\w.-]+\.[a-zA-Z]{2,}([/:?#]|$)').hasMatch(value)) {
    return 'https://$value';
  }
  return '';
}

/// Headers required by image CDNs that validate the request origin.
///
/// Keep this host-scoped: forwarding a platform referer to unrelated image
/// hosts would be both unnecessary and harmful to cache sharing.
Map<String, String>? networkImageHeaders(String source) {
  final uri = Uri.tryParse(source);
  final host = uri?.host.toLowerCase() ?? '';
  if (host == 'hdslb.com' || host.endsWith('.hdslb.com')) {
    return const {
      'Referer': 'https://live.bilibili.com/',
      'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36',
    };
  }
  return {
    'User-Agent': "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/151.0.0.0 Safari/537.36",
  };
}

/// 图片代理地址里包着的原始图片地址。
///
/// 社区 Angel 插件常把封面/头像塞进自建图片代理，形如
/// `https://<worker>/?url=<encodeURIComponent(原图)>`；这些 Worker 域名一旦
/// 下线（小雅插件的 `xiaoye...workers.dev` 就是这样），整批封面会全部变成
/// 占位图。宿主没有办法修插件，但可以把包装拆开、直接回源。同样的包装也套在
/// 播放地址上（`/hls?url=…`），那条路径由 [PluginProxyUrl.playable] 处理。
String? unwrapImageProxyUrl(String? source) {
  final String? inner = PluginProxyUrl.unwrapImage(source);
  if (inner == null) return null;
  final String unwrapped = normalizeNetworkImageUrl(inner);
  if (unwrapped.isEmpty || unwrapped == normalizeNetworkImageUrl(source)) return null;
  return unwrapped;
}

/// 包装地址是否已知不可用（测试与诊断用）。
///
/// 只对「图片代理包装」成立：普通 CDN 地址没有可回退的内层地址。
bool isDeadImageProxyUrl(String? source) {
  final String primary = normalizeNetworkImageUrl(source);
  if (primary.isEmpty || unwrapImageProxyUrl(primary) == null) return false;
  return PluginProxyUrl.isDead(primary);
}

/// 记录一次图片代理加载失败。
///
/// 只要能拆出内层地址就是「包装地址」，失败两次就把这个 host 记成死代理，
/// 后续同一代理的图片不再先试它。只影响本次运行，重启后重新评估。
void markImageProxyFailure(String? source) {
  final String primary = normalizeNetworkImageUrl(source);
  if (primary.isEmpty || unwrapImageProxyUrl(primary) == null) return;
  PluginProxyUrl.markFailure(primary);
}


/// 一张图片可以尝试的地址列表。
///
/// 顺序默认为「原始地址优先，代理拆包后的原图兜底」：仍可用的代理可能带着
/// 必要的防盗链头或转码能力，先试它更稳。但代理一旦确认下线（内置黑名单或
/// 运行期连续失败），就只给原图，避免每张封面都先等一轮超时。
List<String> networkImageCandidates(String? source) {
  final String primary = normalizeNetworkImageUrl(source);
  if (primary.isEmpty) return const <String>[];
  final String? unwrapped = unwrapImageProxyUrl(primary);
  if (unwrapped == null || unwrapped == primary) return <String>[primary];
  if (PluginProxyUrl.isDead(primary)) return <String>[unwrapped];
  return <String>[primary, unwrapped];
}
