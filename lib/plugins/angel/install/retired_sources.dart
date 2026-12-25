/// 已经彻底下线的 Angel Live 插件源。
///
/// 这些地址留在用户的「已配置的插件源」里只会一直报「连不上」，让人以为是网络
/// 问题。这里按域名识别出来，界面上标成「已下线的官方源」并引导改用推荐源，
/// 避免用户再手动把它配回去。
///
/// 判定只看域名（含子域）：官方源当年的安装源 `…/s/<key>.json`、站点根目录的
/// `/api/plugins` 目录接口都在 `plugins.carsonn.works` 下，整站下线后这些路径
/// 一起失效，不需要逐条列路径。
class AngelRetiredSource {
  const AngelRetiredSource({
    required this.label,
    required this.hosts,
    required this.reason,
    this.shortKey = false,
  });

  /// 界面展示名称，例如 `官方源 · carsonn.works（已下线）`。
  final String label;

  /// 命中的域名，自身含子域匹配（`carsonn.works` 同时匹配 `plugins.carsonn.works`）。
  final List<String> hosts;

  /// 下线原因，显示在副标题里，说明为什么填了也读不到。
  final String reason;

  /// 是否也命中当年那种只写 key 的短链（`angellive://install-source?source=<key>`）：
  /// 展开短链依赖官方站点，站点停掉后这种地址同样无法使用。
  final bool shortKey;

  bool matches(String url) {
    final String value = _unwrapDeepLink(url.trim());
    if (value.isEmpty) {
      return false;
    }
    if (shortKey && _looksLikeShortKey(value)) {
      return true;
    }
    final String host = _hostOf(value);
    if (host.isEmpty) {
      return false;
    }
    for (final String item in hosts) {
      if (host == item || host.endsWith('.$item')) {
        return true;
      }
    }
    return false;
  }

  /// `angellive://install-source?source=…` 只展开一层，拿到真正的地址或裸 key。
  static String _unwrapDeepLink(String value) {
    if (!value.startsWith('angellive://')) {
      return value;
    }
    final String? source = Uri.tryParse(value)?.queryParameters['source']?.trim();
    if (source == null || source.isEmpty) {
      return '';
    }
    final String decoded;
    try {
      decoded = Uri.decodeComponent(source);
    } on FormatException {
      return '';
    }
    return decoded.startsWith('angellive://') ? '' : decoded;
  }

  /// 只有字母数字、没有协议头、没有域名点号或路径的裸 key。
  ///
  /// 官方 key 是 12 位左右的字母数字；下限取 10 位是为了不把 `localhost`
  /// 这类九位主机名误判成短链。
  static bool _looksLikeShortKey(String value) {
    if (value.length < 10 || value.length > 40) {
      return false;
    }
    for (final int unit in value.codeUnits) {
      final bool allowed =
          (unit >= 0x30 && unit <= 0x39) || (unit >= 0x41 && unit <= 0x5a) || (unit >= 0x61 && unit <= 0x7a);
      if (!allowed) {
        return false;
      }
    }
    return true;
  }

  /// 取域名：允许用户只填 `plugins.carsonn.works/xxx`（没有协议头）。
  static String _hostOf(String url) {
    final String trimmed = url.trim();
    if (trimmed.isEmpty) {
      return '';
    }
    final Uri? parsed = Uri.tryParse(trimmed.contains('://') ? trimmed : 'https://$trimmed');
    return parsed?.host.toLowerCase() ?? '';
  }
}

abstract final class AngelRetiredSources {
  /// 命中的下线源；不是下线地址时返回 null。
  static AngelRetiredSource? matchUrl(String url) {
    final String value = url.trim();
    if (value.isEmpty) {
      return null;
    }
    for (final AngelRetiredSource source in all) {
      if (source.matches(value)) {
        return source;
      }
    }
    return null;
  }

  static const List<AngelRetiredSource> all = <AngelRetiredSource>[
    AngelRetiredSource(
      label: '官方源 · carsonn.works（已下线）',
      hosts: <String>['carsonn.works'],
      reason: '域名 2026-12-08 到期后整站下线，现在只解析到域名停放页，安装源与目录接口都已失效',
      shortKey: true,
    ),
  ];
}