import 'package:flutter/services.dart';
import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/network/proxy_routing.dart';

final TextInputFormatter _proxyHostInputFormatter = TextInputFormatter.withFunction((oldValue, newValue) {
  final normalized = normalizeProxyHost(newValue.text);
  if (normalized == newValue.text) return newValue;
  return TextEditingValue(
    text: normalized,
    selection: TextSelection.collapsed(offset: normalized.length),
    composing: TextRange.empty,
  );
});

class NetworkProxySettingsPage extends StatefulWidget {
  const NetworkProxySettingsPage({super.key});

  @override
  State<NetworkProxySettingsPage> createState() => _NetworkProxySettingsPageState();
}

class _NetworkProxySettingsPageState extends State<NetworkProxySettingsPage> {
  final proxyCtrl = SettingsService.to.proxy;

  late final TextEditingController _appHostController;
  late final TextEditingController _appPortController;
  late final TextEditingController _appUsernameController;
  late final TextEditingController _appPasswordController;
  late final TextEditingController _playerHostController;
  late final TextEditingController _playerPortController;
  late final TextEditingController _playerUsernameController;
  late final TextEditingController _playerPasswordController;
  bool _appPortInvalid = false;
  bool _playerPortInvalid = false;

  @override
  void initState() {
    super.initState();
    _appHostController = TextEditingController(text: proxyCtrl.appProxyHost.v);
    _appPortController = TextEditingController(text: proxyCtrl.appProxyPort.v.toString());
    _appUsernameController = TextEditingController(text: proxyCtrl.appProxyUsername.v);
    _appPasswordController = TextEditingController(text: proxyCtrl.appProxyPassword.v);
    _playerHostController = TextEditingController(text: proxyCtrl.proxyHost.v);
    _playerPortController = TextEditingController(text: proxyCtrl.proxyPort.v.toString());
    _playerUsernameController = TextEditingController(text: proxyCtrl.proxyUsername.v);
    _playerPasswordController = TextEditingController(text: proxyCtrl.proxyPassword.v);
    _appPortInvalid = parseProxyPortInput(_appPortController.text) == null;
    _playerPortInvalid = parseProxyPortInput(_playerPortController.text) == null;
  }

  @override
  void dispose() {
    _appHostController.dispose();
    _appPortController.dispose();
    _appUsernameController.dispose();
    _appPasswordController.dispose();
    _playerHostController.dispose();
    _playerPortController.dispose();
    _playerUsernameController.dispose();
    _playerPasswordController.dispose();
    super.dispose();
  }

  void _updatePort(String rawValue, {required bool isAppProxy}) {
    final port = parseProxyPortInput(rawValue);
    final invalid = port == null;
    if (isAppProxy) {
      if (_appPortInvalid != invalid) setState(() => _appPortInvalid = invalid);
      if (port != null) proxyCtrl.appProxyPort.v = port;
      return;
    }
    if (_playerPortInvalid != invalid) setState(() => _playerPortInvalid = invalid);
    if (port != null) proxyCtrl.proxyPort.v = port;
  }

  Widget _buildEndpointFields({
    required String keyPrefix,
    required ProxyProtocol protocol,
    required ValueChanged<ProxyProtocol> onProtocolChanged,
    required TextEditingController hostController,
    required TextEditingController portController,
    required TextEditingController usernameController,
    required TextEditingController passwordController,
    required bool portInvalid,
    required ValueChanged<String> onHostChanged,
    required ValueChanged<String> onPortChanged,
    required ValueChanged<String> onUsernameChanged,
    required ValueChanged<String> onPasswordChanged,
    required String portHint,
  }) {
    final protocolField = Row(
      children: [
        Expanded(child: Text(i18n('proxy_type_label'), style: Theme.of(context).textTheme.bodyMedium)),
        SegmentedButton<ProxyProtocol>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: ProxyProtocol.http, label: Text('HTTP')),
            ButtonSegment(value: ProxyProtocol.socks5, label: Text('SOCKS5')),
          ],
          selected: {protocol},
          onSelectionChanged: (selection) {
            if (selection.isNotEmpty) onProtocolChanged(selection.first);
          },
        ),
      ],
    );
    final authFields = Row(
      children: [
        Expanded(
          child: TextField(
            key: ValueKey('$keyPrefix-username'),
            controller: usernameController,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: i18n('proxy_username_label'),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: onUsernameChanged,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: TextField(
            key: ValueKey('$keyPrefix-password'),
            controller: passwordController,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: i18n('proxy_password_label'),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: onPasswordChanged,
          ),
        ),
      ],
    );
    final hostField = TextField(
      key: ValueKey('$keyPrefix-host'),
      controller: hostController,
      keyboardType: TextInputType.url,
      autocorrect: false,
      enableSuggestions: false,
      inputFormatters: [_proxyHostInputFormatter],
      decoration: InputDecoration(
        labelText: i18n('proxy_address_label'),
        hintText: '127.0.0.1',
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      onChanged: onHostChanged,
    );
    final portField = TextField(
      key: ValueKey('$keyPrefix-port'),
      controller: portController,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: InputDecoration(
        labelText: i18n('proxy_port_label'),
        hintText: portHint,
        errorText: portInvalid ? i18n('proxy_port_invalid') : null,
        errorMaxLines: 3,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      onChanged: onPortChanged,
    );

    return Padding(
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final mediaQuery = MediaQuery.of(context);
          final stackFields = constraints.maxWidth < 420 || mediaQuery.textScaler.scale(13) > 18;
          final endpoint = stackFields
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [hostField, const SizedBox(height: 12), portField],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: hostField),
                    const SizedBox(width: 12),
                    Expanded(flex: 2, child: portField),
                  ],
                );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [protocolField, const SizedBox(height: 12), endpoint, const SizedBox(height: 12), authFields],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: LivePoolAppBar(title: Text(i18n("network_proxy_settings"))),
      body: Obx(() {
        return ListView(
          physics: const LivePoolScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          children: [
            context.buildGroupTitle(i18n("app_proxy_group_title")),
            context.buildModernCard([
              SwitchListTile(
                secondary: Icon(Remix.apps_line, color: theme.colorScheme.primary),
                title: Text(i18n("enable_app_proxy")),
                subtitle: Text(i18n("enable_app_proxy_desc")),
                value: proxyCtrl.enableAppProxy.v,
                onChanged: (val) => proxyCtrl.enableAppProxy.v = val,
              ),
              // 插件代理沿用这组主机与端口，所以「插件请求走代理」开着时也要显示，
              // 否则用户开着插件代理却无处填写地址。
              if (showAppProxyEndpoint(
                appProxyEnabled: proxyCtrl.enableAppProxy.v,
                pluginProxyEnabled: proxyCtrl.enableAngelProxy.v,
              )) ...[
                _buildEndpointFields(
                  keyPrefix: 'app-proxy',
                  protocol: parseProxyProtocol(proxyCtrl.appProxyProtocol.v),
                  onProtocolChanged: (value) => proxyCtrl.appProxyProtocol.v = encodeProxyProtocol(value),
                  hostController: _appHostController,
                  portController: _appPortController,
                  usernameController: _appUsernameController,
                  passwordController: _appPasswordController,
                  portInvalid: _appPortInvalid,
                  onHostChanged: (value) => proxyCtrl.appProxyHost.v = normalizeProxyHost(value),
                  onPortChanged: (value) => _updatePort(value, isAppProxy: true),
                  onUsernameChanged: (value) => proxyCtrl.appProxyUsername.v = value,
                  onPasswordChanged: (value) => proxyCtrl.appProxyPassword.v = value,
                  portHint: '7890',
                ),
                // 应用层代理关着、只靠插件代理时，说明这组字段是给插件代理用的。
                if (!proxyCtrl.enableAppProxy.v)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Text(
                      i18n("app_proxy_endpoint_shared_hint"),
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ),
              ],
            ]),

            const SizedBox(height: 24),
            context.buildGroupTitle(i18n("plugin_proxy_group_title")),
            context.buildModernCard([
              SwitchListTile(
                secondary: Icon(Remix.puzzle_line, color: theme.colorScheme.primary),
                title: Text(i18n("enable_plugin_proxy")),
                subtitle: Text(i18n("enable_plugin_proxy_desc")),
                value: proxyCtrl.enableAngelProxy.v,
                onChanged: (val) => proxyCtrl.enableAngelProxy.v = val,
              ),
              // 插件代理没有自己的地址：应用代理地址为空时开关不会生效，
              // 直接说清楚，别让用户以为插件请求已经走代理了。
              if (proxyCtrl.enableAngelProxy.v && proxyCtrl.appProxyHost.v.trim().isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(
                    i18n("plugin_proxy_missing_host"),
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
                  ),
                ),
            ]),

            const SizedBox(height: 24),
            context.buildGroupTitle(i18n("player_proxy_group_title")),
            context.buildModernCard([
              SwitchListTile(
                secondary: Icon(Remix.video_line, color: theme.colorScheme.primary),
                title: Text(i18n("enable_player_proxy")),
                subtitle: Text(i18n("enable_player_proxy_desc")),
                value: proxyCtrl.enableProxy.v,
                onChanged: (val) => proxyCtrl.enableProxy.v = val,
              ),
              if (proxyCtrl.enableProxy.v) ...[
                _buildEndpointFields(
                  keyPrefix: 'player-proxy',
                  protocol: parseProxyProtocol(proxyCtrl.proxyProtocol.v),
                  onProtocolChanged: (value) => proxyCtrl.proxyProtocol.v = encodeProxyProtocol(value),
                  hostController: _playerHostController,
                  portController: _playerPortController,
                  usernameController: _playerUsernameController,
                  passwordController: _playerPasswordController,
                  portInvalid: _playerPortInvalid,
                  onHostChanged: (value) => proxyCtrl.proxyHost.v = normalizeProxyHost(value),
                  onPortChanged: (value) => _updatePort(value, isAppProxy: false),
                  onUsernameChanged: (value) => proxyCtrl.proxyUsername.v = value,
                  onPasswordChanged: (value) => proxyCtrl.proxyPassword.v = value,
                  portHint: '1080',
                ),
              ],
            ]),
            const SizedBox(height: 32),
          ],
        );
      }),
    );
  }
}
