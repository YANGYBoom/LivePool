import 'package:flutter/services.dart';
import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/network/proxy_connectivity_test.dart';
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

String proxyTestResultText(ProxyTestResult result) {
  if (result.success) {
    return i18n('proxy_test_success', args: {'ms': '${result.latencyMs ?? 0}'});
  }
  switch (result.failure) {
    case ProxyTestFailure.incomplete:
      return i18n('proxy_test_incomplete');
    case ProxyTestFailure.auth:
      return i18n('proxy_test_auth_failed');
    case ProxyTestFailure.timeout:
      return i18n('proxy_test_timeout');
    case ProxyTestFailure.unreachable:
      return i18n('proxy_test_unreachable');
    case ProxyTestFailure.unknown:
    case null:
      return i18n('proxy_test_failed', args: {'detail': result.detail ?? ''});
  }
}

class NetworkProxySettingsPage extends StatefulWidget {
  const NetworkProxySettingsPage({super.key});

  @override
  State<NetworkProxySettingsPage> createState() => _NetworkProxySettingsPageState();
}

class _NetworkProxySettingsPageState extends State<NetworkProxySettingsPage> {
  final proxyCtrl = SettingsService.to.proxy;
  final Set<String> _testingIds = <String>{};
  final Map<String, ProxyTestResult> _testResults = <String, ProxyTestResult>{};

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: LivePoolAppBar(title: Text(i18n('network_proxy_settings'))),
      body: Obx(() {
        return ListView(
          physics: const LivePoolScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          children: [
            context.buildGroupTitle(i18n('app_proxy_group_title')),
            _buildChannelCard(
              context,
              channel: ProxyChannel.app,
              icon: Remix.apps_line,
              titleKey: 'enable_app_proxy',
              descKey: 'enable_app_proxy_desc',
              enabled: proxyCtrl.enableAppProxy.v,
              onEnabledChanged: (value) => proxyCtrl.enableAppProxy.v = value,
            ),
            const SizedBox(height: 24),
            context.buildGroupTitle(i18n('plugin_proxy_group_title')),
            _buildChannelCard(
              context,
              channel: ProxyChannel.plugin,
              icon: Remix.puzzle_line,
              titleKey: 'enable_plugin_proxy',
              descKey: 'enable_plugin_proxy_desc',
              enabled: proxyCtrl.enableAngelProxy.v,
              onEnabledChanged: (value) => proxyCtrl.enableAngelProxy.v = value,
            ),
            const SizedBox(height: 24),
            context.buildGroupTitle(i18n('player_proxy_group_title')),
            _buildChannelCard(
              context,
              channel: ProxyChannel.player,
              icon: Remix.video_line,
              titleKey: 'enable_player_proxy',
              descKey: 'enable_player_proxy_desc',
              enabled: proxyCtrl.enableProxy.v,
              onEnabledChanged: (value) => proxyCtrl.enableProxy.v = value,
            ),
            const SizedBox(height: 24),
            context.buildGroupTitle(i18n('proxy_profiles_title')),
            context.buildModernCard([
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  i18n('proxy_profiles_hint'),
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
              if (proxyCtrl.profiles.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Column(
                    children: [
                      Icon(Remix.server_line, size: 32, color: theme.colorScheme.onSurfaceVariant),
                      const SizedBox(height: 8),
                      Text(i18n('proxy_profile_empty'), style: theme.textTheme.bodyMedium),
                      const SizedBox(height: 4),
                      Text(
                        i18n('proxy_profile_empty_desc'),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                )
              else
                for (final profile in proxyCtrl.profiles) _buildProfileTile(context, theme, profile),
              ListTile(
                leading: Icon(Remix.add_line, color: theme.colorScheme.primary),
                title: Text(i18n('proxy_profile_add')),
                onTap: () => _openProfileEditor(),
              ),
            ]),
            const SizedBox(height: 24),
          ],
        );
      }),
    );
  }

  Widget _buildChannelCard(
    BuildContext context, {
    required ProxyChannel channel,
    required IconData icon,
    required String titleKey,
    required String descKey,
    required bool enabled,
    required ValueChanged<bool> onEnabledChanged,
  }) {
    final theme = Theme.of(context);
    final selected = proxyCtrl.selectedProfile(channel);
    final profileId = proxyCtrl.profileIdFor(channel);
    final testing = profileId.isNotEmpty && _testingIds.contains(profileId);
    final result = profileId.isEmpty ? null : _testResults[profileId];

    return context.buildModernCard([
      SwitchListTile(
        secondary: Icon(icon, color: theme.colorScheme.primary),
        title: Text(i18n(titleKey)),
        subtitle: Text(i18n(descKey)),
        value: enabled,
        onChanged: onEnabledChanged,
      ),
      if (selected != null)
        ListTile(
          key: ValueKey('proxy-channel-${channel.name}-profile'),
          leading: Icon(Remix.server_line, color: theme.colorScheme.onSurfaceVariant),
          title: Text(selected.displayName),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                selected.hasCredentials
                    ? '${selected.endpointLabel} · ${i18n('proxy_profile_auth_set')}'
                    : selected.endpointLabel,
              ),
              if (testing)
                Text(i18n('proxy_test_testing'), style: theme.textTheme.bodySmall)
              else if (result != null)
                Text(
                  proxyTestResultText(result),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: result.success ? Colors.green : theme.colorScheme.error,
                  ),
                ),
            ],
          ),
          onTap: () => _chooseProfile(channel),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (testing)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                )
              else
                IconButton(
                  tooltip: i18n('proxy_test_connection'),
                  icon: const Icon(Remix.route_line),
                  onPressed: () => _runTest(profileId, selected.toConfig()),
                ),
              const Icon(Remix.arrow_right_s_line),
            ],
          ),
        )
      else
        ListTile(
          key: ValueKey('proxy-channel-${channel.name}-empty'),
          leading: Icon(Remix.server_line, color: theme.colorScheme.onSurfaceVariant),
          title: Text(i18n('proxy_profile_none')),
          subtitle: Text(i18n('proxy_profile_none_desc')),
          onTap: () => _chooseProfile(channel),
          trailing: const Icon(Remix.arrow_right_s_line),
        ),
      if (enabled && selected == null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Text(
            i18n('proxy_profile_required'),
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
          ),
        ),
    ]);
  }

  Widget _buildProfileTile(BuildContext context, ThemeData theme, ProxyProfile profile) {
    final testing = _testingIds.contains(profile.id);
    final result = _testResults[profile.id];

    return ListTile(
      key: ValueKey('proxy-profile-${profile.id}'),
      leading: Icon(Remix.server_line, color: theme.colorScheme.primary),
      title: Text(profile.displayName),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            profile.hasCredentials
                ? '${profile.endpointLabel} · ${i18n('proxy_profile_auth_set')}'
                : profile.endpointLabel,
          ),
          if (testing)
            Text(i18n('proxy_test_testing'), style: theme.textTheme.bodySmall)
          else if (result != null)
            Text(
              proxyTestResultText(result),
              style: theme.textTheme.bodySmall?.copyWith(
                color: result.success ? Colors.green : theme.colorScheme.error,
              ),
            ),
        ],
      ),
      onTap: () => _openProfileEditor(profile),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (testing)
            const Padding(
              padding: EdgeInsets.all(12),
              child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else
            PopupMenuButton<String>(
              tooltip: i18n('more'),
              icon: const Icon(Remix.more_2_fill),
              onSelected: (action) {
                switch (action) {
                  case 'test':
                    _runTest(profile.id, profile.toConfig());
                  case 'edit':
                    _openProfileEditor(profile);
                  case 'delete':
                    _confirmDelete(profile);
                }
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: 'test',
                  child: Row(
                    children: [
                      const Icon(Remix.route_line, size: 18),
                      const SizedBox(width: 8),
                      Text(i18n('proxy_test_connection')),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'edit',
                  child: Row(
                    children: [const Icon(Remix.edit_line, size: 18), const SizedBox(width: 8), Text(i18n('edit'))],
                  ),
                ),
                PopupMenuItem(
                  value: 'delete',
                  child: Row(
                    children: [
                      const Icon(Remix.delete_bin_line, size: 18),
                      const SizedBox(width: 8),
                      Text(i18n('delete')),
                    ],
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _runTest(String key, ProxyConfig config) async {
    if (_testingIds.contains(key)) return;
    setState(() {
      _testingIds.add(key);
      _testResults.remove(key);
    });
    final result = await testProxyConnectivity(config);
    if (!mounted) return;
    setState(() {
      _testingIds.remove(key);
      _testResults[key] = result;
    });
  }

  Future<void> _chooseProfile(ProxyChannel channel) async {
    final selectedId = proxyCtrl.profileIdFor(channel);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        return SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.7),
            child: Obx(() {
              final profiles = proxyCtrl.profiles.toList();
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                    child: Text(i18n('proxy_profile_select'), style: Theme.of(sheetContext).textTheme.titleMedium),
                  ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        if (profiles.isEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                            child: Text(i18n('proxy_profile_empty_desc')),
                          ),
                        for (final profile in profiles)
                          ListTile(
                            leading: Icon(
                              profile.id == selectedId ? Remix.check_line : Remix.server_line,
                              color: profile.id == selectedId
                                  ? Theme.of(sheetContext).colorScheme.primary
                                  : Theme.of(sheetContext).colorScheme.onSurfaceVariant,
                            ),
                            title: Text(profile.displayName),
                            subtitle: Text(profile.endpointLabel),
                            onTap: () {
                              proxyCtrl.selectProfile(channel, profile.id);
                              Navigator.of(sheetContext).pop();
                            },
                          ),
                        ListTile(
                          leading: Icon(Remix.add_line, color: Theme.of(sheetContext).colorScheme.primary),
                          title: Text(i18n('proxy_profile_new')),
                          onTap: () async {
                            Navigator.of(sheetContext).pop();
                            final created = await _openProfileEditor();
                            if (created != null && mounted) {
                              proxyCtrl.selectProfile(channel, created.id);
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              );
            }),
          ),
        );
      },
    );
  }

  Future<ProxyProfile?> _openProfileEditor([ProxyProfile? profile]) async {
    final result = await showDialog<ProxyProfile>(
      context: context,
      builder: (_) => _ProxyProfileEditorDialog(initial: profile),
    );
    if (result == null || !mounted) return null;
    if (profile != null) {
      proxyCtrl.updateProfile(result);
      ToastUtil.show(i18n('proxy_profile_saved'));
      return result;
    }
    final created = proxyCtrl.addProfile(
      name: result.name,
      protocol: result.protocol,
      host: result.host,
      port: result.port,
      username: result.username,
      password: result.password,
    );
    ToastUtil.show(i18n('proxy_profile_saved'));
    return created;
  }

  Future<void> _confirmDelete(ProxyProfile profile) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(i18n('proxy_profile_delete_title')),
        content: Text(i18n('proxy_profile_delete_confirm', args: {'name': profile.displayName})),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: Text(i18n('cancel'))),
          FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: Text(i18n('delete'))),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    proxyCtrl.deleteProfile(profile.id);
    setState(() {
      _testResults.remove(profile.id);
      _testingIds.remove(profile.id);
    });
    ToastUtil.show(i18n('proxy_profile_deleted'));
  }
}

class _ProxyProfileEditorDialog extends StatefulWidget {
  const _ProxyProfileEditorDialog({this.initial});

  final ProxyProfile? initial;

  @override
  State<_ProxyProfileEditorDialog> createState() => _ProxyProfileEditorDialogState();
}

class _ProxyProfileEditorDialogState extends State<_ProxyProfileEditorDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _hostController;
  late final TextEditingController _portController;
  late final TextEditingController _usernameController;
  late final TextEditingController _passwordController;
  late ProxyProtocol _protocol;
  bool _obscurePassword = true;
  bool _hostInvalid = false;
  bool _portInvalid = false;
  bool _testing = false;
  ProxyTestResult? _testResult;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _nameController = TextEditingController(text: initial?.name ?? '');
    _hostController = TextEditingController(text: initial?.host ?? '');
    _portController = TextEditingController(text: (initial?.port ?? defaultProxyPort).toString());
    _usernameController = TextEditingController(text: initial?.username ?? '');
    _passwordController = TextEditingController(text: initial?.password ?? '');
    _protocol = initial?.protocol ?? ProxyProtocol.http;
    _hostInvalid =
        (initial?.host ?? '').trim().isEmpty && initial == null; // only flag after a save attempt for new profiles
    _portInvalid = false;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _hostController.dispose();
    _portController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  ProxyConfig _draftConfig() {
    return ProxyConfig(
      enabled: true,
      protocol: _protocol,
      host: normalizeProxyHost(_hostController.text),
      port: parseProxyPortInput(_portController.text) ?? 0,
      username: _usernameController.text,
      password: _passwordController.text,
    );
  }

  Future<void> _runTest() async {
    if (_testing) return;
    final host = normalizeProxyHost(_hostController.text);
    final port = parseProxyPortInput(_portController.text);
    if (host.isEmpty || port == null) {
      setState(() {
        _testResult = const ProxyTestResult.failure(ProxyTestFailure.incomplete);
      });
      return;
    }
    setState(() {
      _testing = true;
      _testResult = null;
    });
    final result = await testProxyConnectivity(_draftConfig());
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testResult = result;
    });
  }

  void _submit() {
    final host = normalizeProxyHost(_hostController.text);
    final port = parseProxyPortInput(_portController.text);
    final hostInvalid = host.isEmpty;
    final portInvalid = port == null;
    if (hostInvalid || portInvalid) {
      setState(() {
        _hostInvalid = hostInvalid;
        _portInvalid = portInvalid;
      });
      return;
    }
    Navigator.of(context).pop(
      ProxyProfile(
        id: widget.initial?.id ?? '',
        name: _nameController.text.trim(),
        protocol: _protocol,
        host: host,
        port: port,
        username: _usernameController.text,
        password: _passwordController.text,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final testResult = _testResult;
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(i18n(widget.initial == null ? 'proxy_profile_new' : 'proxy_profile_edit')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('proxy-profile-name'),
            controller: _nameController,
            decoration: InputDecoration(
              labelText: i18n('proxy_profile_name'),
              hintText: i18n('proxy_profile_name_hint'),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: Text(i18n('proxy_type_label'), style: theme.textTheme.bodyMedium)),
              SegmentedButton<ProxyProtocol>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: ProxyProtocol.http, label: Text('HTTP')),
                  ButtonSegment(value: ProxyProtocol.socks5, label: Text('SOCKS5')),
                ],
                selected: {_protocol},
                onSelectionChanged: (selection) {
                  if (selection.isNotEmpty) setState(() => _protocol = selection.first);
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('proxy-profile-host'),
            controller: _hostController,
            keyboardType: TextInputType.url,
            autocorrect: false,
            enableSuggestions: false,
            inputFormatters: [_proxyHostInputFormatter],
            decoration: InputDecoration(
              labelText: i18n('proxy_address_label'),
              hintText: '127.0.0.1',
              errorText: _hostInvalid ? i18n('proxy_address_required') : null,
              errorMaxLines: 3,
              border: const OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (_) {
              if (_hostInvalid) setState(() => _hostInvalid = false);
            },
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('proxy-profile-port'),
            controller: _portController,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              labelText: i18n('proxy_port_label'),
              hintText: _protocol == ProxyProtocol.socks5 ? '1080' : '7890',
              errorText: _portInvalid ? i18n('proxy_port_invalid') : null,
              errorMaxLines: 3,
              border: const OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (_) {
              if (_portInvalid) setState(() => _portInvalid = false);
            },
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('proxy-profile-username'),
            controller: _usernameController,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: i18n('proxy_username_label'),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('proxy-profile-password'),
            controller: _passwordController,
            obscureText: _obscurePassword,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: i18n('proxy_password_label'),
              border: const OutlineInputBorder(),
              isDense: true,
              suffixIcon: IconButton(
                icon: Icon(_obscurePassword ? Remix.eye_off_line : Remix.eye_line),
                onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
              ),
            ),
          ),
          if (testResult != null) ...[
            const SizedBox(height: 12),
            Text(
              proxyTestResultText(testResult),
              style: theme.textTheme.bodySmall?.copyWith(
                color: testResult.success ? Colors.green : theme.colorScheme.error,
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _testing ? null : _runTest,
          child: _testing
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(i18n('proxy_test_connection')),
        ),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(i18n('cancel'))),
        FilledButton(onPressed: _submit, child: Text(i18n('save'))),
      ],
    );
  }
}
