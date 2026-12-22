import 'dart:async';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/network/cookie_sanitizer.dart';
import 'package:livepool/plugins/angel/install/plugin_credentials.dart';
import 'package:livepool/plugins/angel/model/plugin_manifest.dart';

/// 通用插件登录页：按 manifest 的 `loginFlow` 打开官方登录页，抓 Cookie 存下来。
///
/// 不模拟点击、不解析账号接口——登录交给网页本身，宿主只负责「把浏览器里的
/// Cookie 变成插件能用的 Cookie 头」。插件声明的 `cookieDomains` 决定抓哪些域，
/// `authSignalCookies` 用来判断「是否已经登录成功」。
class AngelLoginPage extends StatefulWidget {
  const AngelLoginPage({super.key, required this.manifest});

  final AngelPluginManifest manifest;

  @override
  State<AngelLoginPage> createState() => _AngelLoginPageState();
}

class _AngelLoginPageState extends State<AngelLoginPage> {
  bool _saving = false;
  bool _loggedIn = false;
  String? _message;
  WebUri? _currentUrl;

  AngelPluginLoginFlow? get _flow => widget.manifest.loginFlow;

  @override
  Widget build(BuildContext context) {
    final AngelPluginLoginFlow? flow = _flow;
    final String loginUrl = flow?.loginURL ?? '';
    if (loginUrl.isEmpty) {
      return Scaffold(
        appBar: LivePoolAppBar(title: Text(widget.manifest.displayTitle)),
        body: Center(child: Text(i18nOr('angel_plugin_no_login_flow', '该插件没有提供应用内登录入口'))),
      );
    }
    return Scaffold(
      appBar: LivePoolAppBar(
        title: Text(widget.manifest.displayTitle),
        actions: <Widget>[
          TextButton(
            onPressed: _saving ? null : () => _collectAndSave(showToast: true),
            child: _saving
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(i18n('angel_plugin_login_done')),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          if (_message != null)
            Container(
              width: double.infinity,
              color: _loggedIn
                  ? Theme.of(context).colorScheme.primaryContainer
                  : Theme.of(context).colorScheme.surfaceContainerHighest,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(_message!, style: AppTextStyles.t13),
            ),
          Expanded(
            child: InAppWebView(
              initialUrlRequest: URLRequest(url: WebUri(loginUrl)),
              initialSettings: InAppWebViewSettings(
                // 用桌面 UA 更容易碰到平台网页登录页；插件包声明的登录页都是
                // 网页版地址，移动端 UA 有些平台会跳 App 唤起。
                userAgent:
                    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 '
                    '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
                useShouldOverrideUrlLoading: false,
                thirdPartyCookiesEnabled: true,
              ),
              onLoadStop: (InAppWebViewController controller, WebUri? url) {
                _currentUrl = url;
                unawaited(_inspectCookies());
              },
            ),
          ),
        ],
      ),
    );
  }

  /// 登录成功后自动保存并返回；没有信号 Cookie 时只更新提示，等用户点「完成」。
  Future<void> _inspectCookies() async {
    if (_saving || _loggedIn) {
      return;
    }
    final Map<String, String> cookies = await _readCookies();
    if (cookies.isEmpty) {
      return;
    }
    final List<String> signals = _flow?.authSignalCookies ?? const <String>[];
    final bool hasSignal = signals.isEmpty || signals.any(cookies.containsKey);
    if (!hasSignal) {
      return;
    }
    await _collectAndSave(cookies: cookies, showToast: false);
    if (!mounted) {
      return;
    }
    setState(() {
      _loggedIn = true;
      _message = i18nOr('angel_plugin_login_success', '已检测到登录态，正在保存');
    });
    SnackBarUtil.success(i18n('angel_plugin_login_saved'));
    Navigator.of(context).pop(true);
  }

  Future<void> _collectAndSave({bool showToast = false, Map<String, String>? cookies}) async {
    if (_saving) {
      return;
    }
    setState(() => _saving = true);
    try {
      final Map<String, String> values = cookies ?? await _readCookies();
      if (values.isEmpty) {
        if (mounted) {
          setState(() => _message = i18nOr('angel_plugin_login_empty', '还没有取到 Cookie，请先在页面里完成登录'));
        }
        return;
      }
      final String header = values.entries
          .map((MapEntry<String, String> entry) => normalizeAccountCookie('${entry.key}=${entry.value}'))
          .where((String item) => item.isNotEmpty)
          .join(';');
      await AngelPluginCredentialStore.save(widget.manifest.pluginId, header);
      if (showToast && mounted) {
        SnackBarUtil.success(i18n('angel_plugin_login_saved'));
        Navigator.of(context).pop(true);
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _message = '$error');
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  /// 按 `cookieDomains` 逐个域名读 Cookie；缺省时用登录页自己的域名。
  Future<Map<String, String>> _readCookies() async {
    final List<String> domains = <String>[...?_flow?.cookieDomains];
    // 登录页实际停留在哪个域也要读：有些平台把 host-only Cookie 种在
    // passport/登录子域上，只按 manifest 的根域读会漏掉。
    final String currentHost = _currentUrl?.host ?? '';
    if (currentHost.isNotEmpty && !domains.contains(currentHost)) {
      domains.add(currentHost);
    }
    if (domains.isEmpty) {
      final String host = Uri.tryParse(_flow?.loginURL ?? '')?.host ?? '';
      if (host.isNotEmpty) {
        domains.add(host);
      }
    }
    final Map<String, String> cookies = <String, String>{};
    for (final String domain in domains) {
      final String trimmed = domain.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      final WebUri uri = WebUri('https://$trimmed');
      final List<Cookie> found = await CookieManager.instance().getCookies(url: uri);
      for (final Cookie cookie in found) {
        // 同名 Cookie 只保留先读到的一条；宿主只需要「名字=值」。
        cookies.putIfAbsent(cookie.name, () => cookie.value);
      }
    }
    return cookies;
  }
}
