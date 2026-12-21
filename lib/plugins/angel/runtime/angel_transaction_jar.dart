/// 登录事务的临时 Cookie 罐。
///
/// AngelLive 的扫码登录协议里，`login_transaction` 请求共用一个「事务罐」：
/// 插件先让宿主把设备指纹 Cookie 种进去（`seedTransactionCookies`），后续的
/// 二维码创建 / 轮询请求都带上它，平台在轮询成功时通过 `Set-Cookie` 回灌登录态。
/// 这套 Cookie 只属于这一次事务，不能污染平台会话，所以要单独隔离。
class AngelTransactionJar {
  final Map<String, List<_TxnCookie>> _jars = <String, List<_TxnCookie>>{};

  void seed(String transactionId, Object? cookies, {String? domain, String? path}) {
    final String id = transactionId.trim();
    if (id.isEmpty || cookies is! Map) {
      return;
    }
    final List<_TxnCookie> jar = _jars.putIfAbsent(id, () => <_TxnCookie>[]);
    cookies.forEach((Object? key, Object? value) {
      final String name = '${key ?? ''}'.trim();
      if (name.isEmpty || value == null) {
        return;
      }
      final _TxnCookie cookie = _TxnCookie(
        name: name,
        value: '$value',
        domain: (domain ?? '').trim().toLowerCase(),
        path: path ?? '/',
      );
      final int index = jar.indexWhere((_TxnCookie item) => item.matches(domain: cookie.domain, name: name));
      if (index >= 0) {
        jar[index] = cookie;
      } else {
        jar.add(cookie);
      }
    });
  }

  /// 从响应头里的 `Set-Cookie` 收集事务 Cookie。
  void capture(String transactionId, Uri uri, List<String>? setCookieHeaders) {
    final String id = transactionId.trim();
    if (id.isEmpty || setCookieHeaders == null) {
      return;
    }
    final List<_TxnCookie> jar = _jars.putIfAbsent(id, () => <_TxnCookie>[]);
    for (final String raw in setCookieHeaders) {
      final String pair = raw.split(';').first.trim();
      final int eq = pair.indexOf('=');
      if (eq <= 0) {
        continue;
      }
      final String name = pair.substring(0, eq).trim();
      final String value = pair.substring(eq + 1).trim();
      String domain = '';
      String path = '/';
      for (final String attr in raw.split(';').skip(1)) {
        final String lower = attr.trim().toLowerCase();
        if (lower.startsWith('domain=')) {
          domain = lower.substring('domain='.length).trim();
        } else if (lower.startsWith('path=')) {
          path = attr.trim().substring('path='.length).trim();
        }
      }
      final _TxnCookie cookie = _TxnCookie(name: name, value: value, domain: domain, path: path);
      final int index = jar.indexWhere(
        (_TxnCookie item) => item.name == name && item.domain == cookie.domain && item.path == cookie.path,
      );
      if (index >= 0) {
        jar[index] = cookie;
      } else {
        jar.add(cookie);
      }
    }
    // 域名为空时，用发起请求的 host 兜底，避免后续匹配不到。
    for (final _TxnCookie cookie in jar) {
      if (cookie.domain.isEmpty) {
        cookie.domain = uri.host.toLowerCase();
      }
    }
  }

  /// 拼成 `Cookie` 头；没有任何匹配返回空串。
  String cookieHeader(String transactionId, Uri uri) {
    final List<_TxnCookie>? jar = _jars[transactionId.trim()];
    if (jar == null || jar.isEmpty) {
      return '';
    }
    final String host = uri.host.toLowerCase();
    return jar
        .where((_TxnCookie cookie) => cookie.matchesHost(host))
        .map((_TxnCookie cookie) => '${cookie.name}=${cookie.value}')
        .join('; ');
  }

  /// 事务结束后取全部 Cookie（按域名过滤），用于落盘成插件的平台 Cookie。
  String allCookies(String transactionId, Iterable<String> domains) {
    final List<_TxnCookie>? jar = _jars[transactionId.trim()];
    if (jar == null || jar.isEmpty) {
      return '';
    }
    final List<String> wanted = domains.map((String item) => item.trim().toLowerCase()).toList();
    return jar
        .where((_TxnCookie cookie) => wanted.isEmpty || wanted.any((String d) => cookie.matchesDomain(d)))
        .map((_TxnCookie cookie) => '${cookie.name}=${cookie.value}')
        .join('; ');
  }

  void remove(String transactionId) {
    _jars.remove(transactionId.trim());
  }

  void clear() {
    _jars.clear();
  }
}

class _TxnCookie {
  _TxnCookie({required this.name, required this.value, required this.domain, required this.path});

  final String name;
  final String value;
  String domain;
  final String path;

  bool matchesHost(String host) => matchesDomain(host);

  bool matchesDomain(String other) {
    final String d = domain.trim().toLowerCase().replaceFirst(RegExp(r'^\.'), '');
    final String h = other.trim().toLowerCase();
    if (d.isEmpty) {
      return true;
    }
    return h == d || h.endsWith('.$d');
  }

  bool matches({required String domain, required String name}) =>
      this.name == name && this.domain.trim().toLowerCase() == domain.trim().toLowerCase();
}
