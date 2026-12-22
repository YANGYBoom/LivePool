import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:livepool/core/index.dart';
import 'package:livepool/core/widgets/qr_code_widget.dart';
import 'package:livepool/plugins/angel/install/plugin_credentials.dart';
import 'package:livepool/plugins/angel/model/plugin_manifest.dart';
import 'package:livepool/plugins/angel/presentation/angel_login_page.dart';
import 'package:livepool/plugins/angel/site/plugin_site_catalog.dart';

/// 插件扫码登录页。
///
/// 走 AngelLive 的 loginChallenge 协议：插件调平台接口拿二维码内容，宿主只负责
/// 展示二维码 + 按固定节奏轮询；登录成功那一刻平台通过 `Set-Cookie` 把登录态
/// 种进「登录事务罐」，宿主再把罐里的 Cookie 落盘成插件平台 Cookie。
class AngelQrLoginPage extends StatefulWidget {
  const AngelQrLoginPage({super.key, required this.handle});

  final AngelPluginSiteHandle handle;

  @override
  State<AngelQrLoginPage> createState() => _AngelQrLoginPageState();
}

class _AngelQrLoginPageState extends State<AngelQrLoginPage> {
  static const String _txnPrefix = 'angel-login';

  AngelPluginLoginChallenge? get _challenge => widget.handle.plugin.manifest.loginChallenge;
  List<String> get _cookieDomains {
    final List<String> domains = widget.handle.plugin.manifest.loginFlow?.cookieDomains ?? const <String>[];
    return domains.isEmpty ? <String>[widget.handle.plugin.pluginId] : domains;
  }

  Timer? _pollTimer;
  String? _transactionId;
  String? _challengeId;
  String? _qrContent;
  String? _error;
  String _status = '';
  bool _busy = true;
  bool _done = false;
  int _refreshes = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _createChallenge());
  }

  @override
  void dispose() {
    _stopPolling();
    final String? challengeId = _challengeId;
    final String? transactionId = _transactionId;
    if (challengeId != null && transactionId != null && !_done) {
      unawaited(_cancelChallenge(challengeId, transactionId));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AngelPluginLoginChallenge? challenge = _challenge;
    final Widget body;
    if (_error != null) {
      body = _buildError(_error!);
    } else if (_qrContent == null) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      body = _buildQr(challenge!);
    }
    return Scaffold(
      appBar: LivePoolAppBar(title: Text(widget.handle.displayName)),
      body: body,
    );
  }

  Widget _buildQr(AngelPluginLoginChallenge challenge) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            QrCodeWidget(data: _qrContent!, size: 220),
            const SizedBox(height: 20),
            Text(
              _status,
              textAlign: TextAlign.center,
              style: AppTextStyles.t15.copyWith(fontWeight: FontWeight.w600),
            ),
            if (challenge.hint != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                challenge.hint!,
                textAlign: TextAlign.center,
                style: AppTextStyles.t13.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ],
            const SizedBox(height: 20),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                TextButton.icon(
                  onPressed: _busy || _done ? null : _createChallenge,
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(i18nOr('angel_plugin_qr_refresh', '刷新二维码')),
                ),
                TextButton.icon(
                  onPressed: _busy ? null : () => Get.back<void>(),
                  icon: const Icon(Icons.close_rounded),
                  label: Text(i18nOr('cancel', '取消')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildError(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.error_outline_rounded, size: 40, color: Theme.of(context).colorScheme.error),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center, style: AppTextStyles.t14),
            const SizedBox(height: 20),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                FilledButton.icon(
                  onPressed: _busy ? null : _createChallenge,
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(i18nOr('retry', '重试')),
                ),
                const SizedBox(width: 12),
                if (widget.handle.plugin.manifest.loginFlow != null)
                  OutlinedButton(
                    onPressed: () async {
                      await Get.to<bool>(() => AngelLoginPage(manifest: widget.handle.plugin.manifest));
                      if (mounted) {
                        Get.back<void>();
                      }
                    },
                    child: Text(i18nOr('angel_plugin_web_login', '用网页登录')),
                  ),
                const SizedBox(width: 12),
                OutlinedButton(onPressed: () => Get.back<void>(), child: Text(i18nOr('cancel', '取消'))),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _createChallenge() async {
    final AngelPluginLoginChallenge? challenge = _challenge;
    if (challenge == null) {
      setState(() {
        _busy = false;
        _error = i18nOr('angel_plugin_no_login_flow', '该插件没有提供应用内登录入口');
      });
      return;
    }
    _stopPolling();
    _done = false;
    if (_refreshes >= challenge.maxRefreshes) {
      setState(() {
        _busy = false;
        _error = i18nOr('angel_plugin_qr_too_many', '二维码刷新次数用完了，请稍后再试');
      });
      return;
    }
    _refreshes += 1;
    final String transactionId =
        '$_txnPrefix-${widget.handle.plugin.pluginId}-'
        '${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(0x7fffffff)}';
    setState(() {
      _busy = true;
      _error = null;
      _qrContent = null;
      _status = i18nOr('angel_plugin_qr_loading', '正在获取二维码');
      _transactionId = transactionId;
      _challengeId = null;
    });
    try {
      final String raw = await widget.handle.invoker(challenge.createFunction, <String, Object?>{
        'transactionId': transactionId,
      });
      final Map<String, Object?> data = _decodeMap(raw);
      final String qrContent = (data['qrContent'] as String?)?.trim() ?? '';
      final String challengeId = (data['challengeId'] as String?)?.trim() ?? '';
      if (qrContent.isEmpty || challengeId.isEmpty) {
        throw const FormatException('插件没有返回二维码内容');
      }
      final int intervalMs = (data['pollIntervalMs'] as num?)?.toInt() ?? challenge.pollIntervalMs;
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _qrContent = qrContent;
        _challengeId = challengeId;
        _status = i18nOr('angel_plugin_qr_waiting', '请使用手机 App 扫描二维码');
      });
      _startPolling(Duration(milliseconds: intervalMs.clamp(800, 10000)), challenge.timeoutSeconds);
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = '$error';
      });
    }
  }

  void _startPolling(Duration interval, int timeoutSeconds) {
    _stopPolling();
    final DateTime deadline = DateTime.now().add(Duration(seconds: timeoutSeconds));
    _pollTimer = Timer.periodic(interval, (Timer timer) async {
      if (DateTime.now().isAfter(deadline)) {
        timer.cancel();
        if (mounted) {
          setState(() => _status = i18nOr('angel_plugin_qr_expired', '二维码已过期，请刷新'));
        }
        return;
      }
      if (_busy || _done) {
        return;
      }
      await _pollOnce();
    });
  }

  Future<void> _pollOnce() async {
    final AngelPluginLoginChallenge? challenge = _challenge;
    final String? challengeId = _challengeId;
    final String? transactionId = _transactionId;
    if (challenge == null || challengeId == null || transactionId == null || _done) {
      return;
    }
    try {
      final String raw = await widget.handle.invoker(challenge.pollFunction, <String, Object?>{
        'challengeId': challengeId,
        'transactionId': transactionId,
      });
      final Map<String, Object?> data = _decodeMap(raw);
      final String state = (data['state'] as String?)?.trim().toLowerCase() ?? '';
      if (!mounted) {
        return;
      }
      switch (state) {
        case 'confirmed':
          await _onConfirmed(challengeId, transactionId);
        case 'scanned':
          setState(() => _status = i18nOr('angel_plugin_qr_scanned', '已扫码，请在手机上确认登录'));
        case 'expired':
          _stopPolling();
          setState(() => _status = i18nOr('angel_plugin_qr_expired', '二维码已过期，请刷新'));
        case 'failed':
          _stopPolling();
          setState(() => _status = (data['message'] as String?)?.trim() ?? i18nOr('angel_plugin_qr_failed', '登录失败'));
        case 'waiting':
        default:
          break;
      }
    } on Object {
      // 单次轮询失败（网络抖动）不算登录失败，下一次继续。
    }
  }

  Future<void> _onConfirmed(String challengeId, String transactionId) async {
    if (_done) {
      return;
    }
    _done = true;
    _stopPolling();
    if (!mounted) {
      return;
    }
    setState(() => _status = i18nOr('angel_plugin_login_success', '已检测到登录态，正在保存'));
    final Future<String> Function(String, List<String>)? reader = widget.handle.transactionCookies;
    final String cookie = reader == null ? '' : await reader(transactionId, _cookieDomains);
    if (cookie.isEmpty) {
      if (mounted) {
        setState(() {
          _done = false;
          _status = i18nOr('angel_plugin_login_empty', '还没有取到 Cookie，请先在页面里完成登录');
        });
      }
      return;
    }
    await AngelPluginCredentialStore.save(widget.handle.plugin.pluginId, cookie);
    if (!mounted) {
      return;
    }
    SnackBarUtil.success(i18n('angel_plugin_login_saved'));
    Navigator.of(context).pop(true);
  }

  Future<void> _cancelChallenge(String challengeId, String transactionId) async {
    final AngelPluginLoginChallenge? challenge = _challenge;
    if (challenge == null) {
      return;
    }
    try {
      await widget.handle.invoker(challenge.cancelFunction, <String, Object?>{
        'challengeId': challengeId,
        'transactionId': transactionId,
      });
    } on Object {
      // 取消失败不影响用户，事务罐由会话释放时统一回收。
    }
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  Map<String, Object?> _decodeMap(String raw) {
    final Object? decoded = jsonDecode(raw);
    return decoded is Map
        ? decoded.map<String, Object?>((Object? key, Object? value) => MapEntry<String, Object?>('$key', value))
        : <String, Object?>{};
  }
}
