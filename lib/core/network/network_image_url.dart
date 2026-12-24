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
/// 占位图。宿主没有办法修插件，但可以把包装拆开、直接回源。
///
/// 只认结构明确的包装：路径为空或 `/`（可选的 `/hls` 交给视频侧，不当图片），
/// 且唯一可变部分是 `url` 查询参数；其它带参数的 CDN 图片（签名、缩放参数）
/// 一律不动，避免把本来能用的地址改成不能用的。
String? unwrapImageProxyUrl(String? source) {
  final String value = source?.trim() ?? '';
  if (value.isEmpty) return null;
  final Uri? uri = Uri.tryParse(value);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
    return null;
  }
  final String path = uri.path;
  if (path.isNotEmpty && path != '/') return null;
  if (uri.fragment.isNotEmpty) return null;

  String? inner;
  for (final MapEntry<String, List<String>> entry in uri.queryParametersAll.entries) {
    if (entry.key.toLowerCase() != 'url' || entry.value.isEmpty) {
      return null;
    }
    inner = entry.value.first.trim();
  }
  if (inner == null || inner.isEmpty) return null;
  if (!inner.startsWith('http://') && !inner.startsWith('https://')) return null;
  final String unwrapped = normalizeNetworkImageUrl(inner);
  if (unwrapped.isEmpty || unwrapped == value) return null;
  return unwrapped;
}

/// 一张图片可以尝试的地址列表：原始地址优先，代理拆包后的原图兜底。
///
/// 顺序不能反过来：仍可用的代理可能带着必要的防盗链头或转码能力，先试试它
/// 更稳；只有它加载失败时才回源。
List<String> networkImageCandidates(String? source) {
  final String primary = normalizeNetworkImageUrl(source);
  if (primary.isEmpty) return const <String>[];
  final String? unwrapped = unwrapImageProxyUrl(primary);
  if (unwrapped == null || unwrapped == primary) return <String>[primary];
  return <String>[primary, unwrapped];
}
