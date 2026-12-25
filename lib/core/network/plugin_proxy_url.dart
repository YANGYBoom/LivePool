import 'package:flutter/foundation.dart' show visibleForTesting;

/// 社区 Angel 插件习惯把自己搭的代理包在封面和播放地址外面，拆包是宿主的事。
///
/// 见过的两种包装形态：
/// - 图片：`https://<worker>/?url=<encodeURIComponent(原图)>`
/// - HLS：`https://<worker>/hls?url=<encodeURIComponent(真播放地址)>`
///
/// 代理一停服（小雅直播 2.1.9 的 `xiaoye.6h8jr4dgcb.workers.dev` 就是这种），
/// 封面会整批退化成占位图，播放则直接弹「播放已中断 / 当前播放器解码失败」——
/// 播放器拿到的是一条根本打不开的地址，而不是流有问题。宿主管不了插件，只能
/// 把包装拆回真地址：封面回源、播放直连。
///
/// 只认结构明确的包装：路径固定（图片为空或 `/`，HLS 为 `/hls`），唯一的可变
/// 部分是 `url` 查询参数。带其它参数的 CDN 链接（签名、缩放、切片序号）一律
/// 不动，避免把本来能用的地址改成不能用的。
class PluginProxyUrl {
  PluginProxyUrl._();

  /// 已知下线或被墙的插件代理域名。
  ///
  /// 小雅直播把分区图标、房间封面、TW 频道的 HLS 全部塞进自己的 Worker。
  /// 实测原图直连 200~600ms 就回来了，而这个 Worker 连 25 秒都不回；因此
  /// 内置进来，不让每张封面、每次播放都先白等一轮超时。
  static const Set<String> builtinDeadHosts = <String>{'xiaoye.6h8jr4dgcb.workers.dev'};

  /// 运行期识别出来的死代理：同一个代理连续失败两次就当作下线，本次运行不再试。
  static const int _failuresBeforeDead = 2;

  static final Set<String> _deadHosts = <String>{...builtinDeadHosts};
  static final Map<String, int> _failures = <String, int>{};

  /// 拆掉图片代理，返回里面包着的原图地址；不是这种包装就返回 null。
  static String? unwrapImage(String? source) => _unwrap(source, const <String>{'', '/'});

  /// 拆掉 HLS 代理，返回里面包着的真播放地址；不是这种包装就返回 null。
  static String? unwrapStream(String? source) => _unwrap(source, const <String>{'/hls', '/hls/'});

  static String? _unwrap(String? source, Set<String> allowedPaths) {
    final String value = source?.trim() ?? '';
    if (value.isEmpty) return null;
    final Uri? uri = Uri.tryParse(value);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      return null;
    }
    if (!allowedPaths.contains(uri.path)) return null;
    if (uri.fragment.isNotEmpty) return null;

    String? inner;
    for (final MapEntry<String, List<String>> entry in uri.queryParametersAll.entries) {
      if (entry.key.toLowerCase() != 'url' || entry.value.isEmpty) return null;
      inner = entry.value.first.trim();
    }
    if (inner == null || inner.isEmpty) return null;
    if (!inner.startsWith('http://') && !inner.startsWith('https://')) return null;
    final Uri? innerUri = Uri.tryParse(inner);
    if (innerUri == null || innerUri.host.isEmpty || inner == value) return null;
    return inner;
  }

  /// 这个 host 是否已判定下线（内置黑名单或运行期连续失败）。
  static bool isDeadHost(String? host) {
    final String value = host?.trim().toLowerCase() ?? '';
    return value.isNotEmpty && _deadHosts.contains(value);
  }

  /// 包装地址（图片或 HLS）的 host 是否已判定下线。
  ///
  /// 不是包装形态的普通地址一律返回 false：那类地址没有可回退的内层地址。
  static bool isDead(String? source) {
    final String value = source?.trim() ?? '';
    if (value.isEmpty) return false;
    if (unwrapImage(value) == null && unwrapStream(value) == null) return false;
    return isDeadHost(Uri.tryParse(value)?.host);
  }

  /// 记录一次代理加载失败；同一个 host 失败两次即判死。
  ///
  /// 只影响本次运行，重启后重新评估 —— 代理可能是临时抖动，也可能是彻底下线。
  static void markFailure(String? source) {
    final String value = source?.trim() ?? '';
    if (value.isEmpty) return;
    if (unwrapImage(value) == null && unwrapStream(value) == null) return;
    final Uri? uri = Uri.tryParse(value);
    if (uri == null || uri.host.isEmpty) return;
    final String host = uri.host.toLowerCase();
    final int count = (_failures[host] ?? 0) + 1;
    _failures[host] = count;
    if (count >= _failuresBeforeDead) _deadHosts.add(host);
  }

  /// 播放该用哪条地址：包装的 host 已下线就直接用内层真地址，否则保持原样。
  ///
  /// 还在工作的代理可能带着必需的请求头或转码能力，先试它有价值；已下线的代理
  /// 只会让播放器拿着一条打不开的地址报「解码失败」。
  static String playable(String? source) {
    final String value = source?.trim() ?? '';
    if (value.isEmpty) return value;
    // 同一个小代理既转发图片也转发流的插件不少，两种包装都拆。
    final String? inner = unwrapStream(value) ?? unwrapImage(value);
    if (inner == null) return value;
    return isDeadHost(Uri.tryParse(value)?.host) ? inner : value;
  }

  /// 测试用：清掉运行期识别结果。
  @visibleForTesting
  static void resetForTesting() {
    _deadHosts
      ..clear()
      ..addAll(builtinDeadHosts);
    _failures.clear();
  }
}