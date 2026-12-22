import 'dart:io';

import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/app_path_manager.dart';
import 'package:livepool/core/platform/import_file_picker.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_tab.dart';
import 'package:livepool/plugins/angel/install/plugin_credentials.dart';
import 'package:livepool/plugins/angel/install/plugin_settings.dart';
import 'package:livepool/plugins/angel/model/plugin_manifest.dart';
import 'package:livepool/plugins/angel/install/plugin_store.dart';
import 'package:livepool/plugins/angel/model/loaded_plugin.dart';
import 'package:livepool/plugins/angel/runtime/angel_plugin_runtime.dart';
import 'package:livepool/plugins/angel/presentation/angel_login_page.dart';
import 'package:livepool/plugins/angel/presentation/angel_qr_login_page.dart';
import 'package:livepool/plugins/angel/presentation/angel_source_page.dart';
import 'package:livepool/plugins/angel/site/plugin_site_catalog.dart';

/// Angel Live 插件的安装与管理页。
///
/// 列表、安装（本地 ZIP / 直链 ZIP）、启用开关、登录入口、删除、加载失败原因。
/// 版本回滚留到后面：现在一次只保留一个版本。
class AngelPluginPage extends StatefulWidget {
  const AngelPluginPage({super.key});

  @override
  State<AngelPluginPage> createState() => _AngelPluginPageState();
}

class _AngelPluginPageState extends State<AngelPluginPage> {
  bool _busy = true;
  bool _installing = false;
  String? _error;
  List<AngelPluginSiteHandle> _handles = const <AngelPluginSiteHandle>[];
  List<PluginLoadFailure> _failures = const <PluginLoadFailure>[];
  Map<String, List<String>> _versions = <String, List<String>>{};
  String _pluginRoot = '';

  @override
  void initState() {
    super.initState();
    // 打开页面只读注册表，不重扫：重扫会重建全部会话，正在播放的插件平台会断。
    _reload(rescan: false);
  }

  Future<void> _reload({bool rescan = true}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final Directory root = await AppPathManager().angelPluginsDir;
      if (rescan) {
        final PluginScanResult result = await AngelPluginRuntime.instance.bootstrap(root);
        _failures = result.failures;
      }
      if (!mounted) {
        return;
      }
      final PluginStore store = PluginStore(root);
      setState(() {
        _pluginRoot = root.path;
        _handles = AngelPluginCatalog.instance.handles;
        _versions = <String, List<String>>{
          for (final AngelPluginSiteHandle handle in _handles)
            handle.plugin.pluginId: store.installedVersions(handle.plugin.pluginId),
        };
        _busy = false;
      });
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = '$error';
        _busy = false;
      });
    }
  }

  Future<void> _installFromZip() async {
    if (_installing) {
      return;
    }
    // 鸿蒙没有 file_picker 实现，统一走 ImportFilePicker：鸿蒙用原生选择器把
    // ZIP 复制到缓存目录后返回路径，其它平台回落到 file_picker。
    final String? path = await ImportFilePicker.pickFilePath(extensions: const <String>['zip']);
    if (path == null) {
      return;
    }
    setState(() => _installing = true);
    try {
      final LoadedPlugin installed = await AngelPluginRuntime.instance.installZip(File(path));
      if (!mounted) {
        return;
      }
      SnackBarUtil.success('${installed.manifest.displayTitle} ${installed.version}');
      // 新装的插件站点要补进热区列表，否则「装完看不见」，得重启才出现。
      FavoriteRoomController.to.addRuntimeSites(<String>[installed.siteId]);
      await _reload(rescan: false);
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      SnackBarUtil.error('$error');
    } finally {
      if (mounted) {
        setState(() => _installing = false);
      }
    }
  }

  Future<void> _installFromUrl() async {
    if (_installing) {
      return;
    }
    // controller 交给弹窗自己持有：showDialog 的 future 在 pop 时就完成，但路由还要
    // 播完退场动画，这时外面立刻 dispose 会让仍在树上的 TextField 用到已销毁的对象
    // （framework.dart 的 `_dependents.isEmpty` 断言）。
    final String? url = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => const _InstallUrlDialog(),
    );
    if (url == null || url.isEmpty) {
      return;
    }
    setState(() => _installing = true);
    try {
      final LoadedPlugin installed = await AngelPluginRuntime.instance.installZipUrl(url);
      if (!mounted) {
        return;
      }
      SnackBarUtil.success('${installed.manifest.displayTitle} ${installed.version}');
      // 新装的插件站点要补进热区列表，否则「装完看不见」，得重启才出现。
      FavoriteRoomController.to.addRuntimeSites(<String>[installed.siteId]);
      await _reload(rescan: false);
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      SnackBarUtil.error('$error');
    } finally {
      if (mounted) {
        setState(() => _installing = false);
      }
    }
  }

  Future<void> _remove(AngelPluginSiteHandle handle) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(handle.displayName),
        content: Text('${i18n('angel_plugin_remove_confirm')}\n${handle.plugin.root.path}'),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(i18n('cancel'))),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(i18n('delete'))),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    try {
      await AngelPluginRuntime.instance.uninstall(handle.plugin.pluginId);
      if (!mounted) {
        return;
      }
      SnackBarUtil.success(i18n('angel_plugin_removed'));
      await _reload(rescan: false);
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      SnackBarUtil.error('$error');
    }
  }

  Future<void> _selectVersion(AngelPluginSiteHandle handle, String? version) async {
    await AngelPluginSettings.setPinnedVersion(handle.plugin.pluginId, version);
    await AngelPluginRuntime.instance.bootstrap(Directory(_pluginRoot));
    if (!mounted) {
      return;
    }
    SnackBarUtil.success(i18n('angel_plugin_version_switched'));
    await _reload(rescan: false);
  }

  Future<void> _toggle(AngelPluginSiteHandle handle, bool enabled) async {
    await AngelPluginSettings.setEnabled(handle.plugin.pluginId, enabled);
    AngelPluginCatalog.instance.setEnabled(handle.siteId, enabled);
    if (mounted) {
      setState(() {});
    }
    final FavoriteRoomController favorites = FavoriteRoomController.to;
    if (enabled) {
      // 重新启用后通知关注页补验该插件平台下的存量关注房间。
      favorites.addRuntimeSites(<String>[handle.siteId]);
    }
    // 平台页只监听 hotAreasList；换一份等值列表把它叫醒，不增删用户的排序。
    favorites.hotAreasList.assignAll(List<String>.from(favorites.hotAreasList));
  }

  Future<void> _login(AngelPluginSiteHandle handle, int mode) async {
    final AngelPluginManifest manifest = handle.plugin.manifest;
    if (mode == 1 && manifest.loginChallenge != null) {
      await Get.to<bool>(() => AngelQrLoginPage(handle: handle));
    } else if (manifest.loginFlow != null) {
      await Get.to<bool>(() => AngelLoginPage(manifest: manifest));
    }
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: LivePoolAppBar(
        title: Text(i18n('angel_plugin_settings')),
        actions: <Widget>[
          IconButton(
            tooltip: i18n('refresh'),
            onPressed: _busy || _installing ? null : () => _reload(),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: ListView(
        physics: const LivePoolScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: <Widget>[
          if (_busy)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(child: CircularProgressIndicator()),
            )
          else ...<Widget>[
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            context.buildGroupTitle(i18n('angel_plugin_settings')),
            context.buildModernCard(<Widget>[
              ListTile(
                leading: const Icon(Icons.add_box_outlined),
                title: Text(i18n('angel_plugin_install')),
                subtitle: Text(i18n('angel_plugin_install_subtitle')),
                trailing: _installing
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.chevron_right_rounded),
                onTap: _installing ? null : _installFromZip,
              ),
              ListTile(
                leading: const Icon(Icons.cloud_download_outlined),
                title: Text(i18n('angel_plugin_source')),
                subtitle: Text(i18n('angel_plugin_source_subtitle')),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Get.to<void>(() => const AngelSourcePage()),
              ),
              ListTile(
                leading: const Icon(Icons.link_rounded),
                title: Text(i18n('angel_plugin_install_url')),
                subtitle: Text(i18n('angel_plugin_install_url_subtitle')),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: _installing ? null : _installFromUrl,
              ),
            ]),
            const SizedBox(height: 20),
            if (_handles.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Text(i18n('angel_plugins_empty'), style: TextStyle(color: Theme.of(context).hintColor)),
              )
            else
              context.buildModernCard(<Widget>[
                for (final AngelPluginSiteHandle handle in _handles)
                  _PluginTile(
                    handle: handle,
                    versions: _versions[handle.plugin.pluginId] ?? const <String>[],
                    onRemove: () => _remove(handle),
                    onLogin: (int mode) => _login(handle, mode),
                    onToggle: (bool value) => _toggle(handle, value),
                    onVersionSelected: (String? version) => _selectVersion(handle, version),
                  ),
              ]),
            if (_failures.isNotEmpty) ...<Widget>[
              const SizedBox(height: 20),
              context.buildGroupTitle(i18n('angel_plugins_failed')),
              context.buildModernCard(<Widget>[
                for (final PluginLoadFailure failure in _failures)
                  ListTile(
                    leading: Icon(Icons.error_outline_rounded, color: Theme.of(context).colorScheme.error),
                    title: Text(failure.path, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(failure.reason, maxLines: 3),
                  ),
              ]),
            ],
            if (_pluginRoot.isNotEmpty) ...<Widget>[
              const SizedBox(height: 20),
              context.buildGroupTitle(i18n('angel_plugins_directory')),
              context.buildModernCard(<Widget>[
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: SelectableText(
                    _pluginRoot,
                    style: AppTextStyles.t13.copyWith(color: Theme.of(context).hintColor),
                  ),
                ),
              ]),
            ],
          ],
        ],
      ),
    );
  }
}

class _PluginTile extends StatelessWidget {
  const _PluginTile({
    required this.handle,
    required this.versions,
    required this.onRemove,
    required this.onLogin,
    required this.onToggle,
    required this.onVersionSelected,
  });

  final AngelPluginSiteHandle handle;
  final List<String> versions;
  final VoidCallback onRemove;
  final ValueChanged<int> onLogin;
  final ValueChanged<bool> onToggle;
  final ValueChanged<String?> onVersionSelected;

  @override
  Widget build(BuildContext context) {
    final Widget leading = PlatformLogoAsset(asset: handle.logoAsset, size: 40);
    final bool hasQr = handle.plugin.manifest.loginChallenge != null;
    final bool hasWeb = handle.plugin.manifest.loginFlow != null;
    final bool canLogin = hasQr || hasWeb;
    final bool canPickVersion = versions.length > 1;
    final bool loggedIn = AngelPluginCredentialStore.cookieFor(handle.plugin.pluginId).isNotEmpty;
    final bool pinned = AngelPluginSettings.pinnedVersion(handle.plugin.pluginId) != null;
    final colors = Theme.of(context).colorScheme;
    final List<String> notes = <String>[
      if (handle.plugin.missingPreloadScripts.isNotEmpty)
        '${i18n('angel_plugin_missing_preloads')}: ${handle.plugin.missingPreloadScripts.join('、')}',
    ];
    final Widget tile = ListTile(
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(width: 40, height: 40, child: leading),
      ),
      title: Text(handle.displayName),
      subtitle: Text(
        'v${handle.plugin.version} · ${handle.siteId}'
        '${handle.plugin.manifest.auth?.required == true ? ' · ${i18n('angel_plugin_login_required')}' : ''}'
        '${pinned ? ' · ${i18n('angel_plugin_version_pinned')}' : ''}'
        '${handle.enabled ? '' : ' · ${i18n('angel_plugin_disabled')}'}'
        '${canLogin && loggedIn ? ' · ${i18n('angel_plugin_logged_in')}' : ''}'
        '${notes.isEmpty ? '' : '\n${notes.join('\n')}'}',
        maxLines: 3,
      ),
      isThreeLine: notes.isNotEmpty,
      // 外层 PopupMenuButton 接管手势；这里留一个空回调只为保持列表项外观。
      onTap: canPickVersion ? () {} : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Switch(value: handle.enabled, onChanged: onToggle),
          if (canLogin && hasQr && hasWeb)
            PopupMenuButton<int>(
              key: ValueKey('angel-plugin-login-${handle.plugin.pluginId}'),
              tooltip: i18n('angel_plugin_login'),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              color: colors.surfaceContainerLow,
              position: PopupMenuPosition.under,
              offset: const Offset(0, 8),
              constraints: anchoredMenuConstraints(context),
              onSelected: onLogin,
              itemBuilder: (_) => <PopupMenuEntry<int>>[
                PopupMenuItem<int>(
                  value: 1,
                  child: MenuListTile(
                    leading: const Icon(Icons.qr_code_rounded, size: 20),
                    text: i18nOr('angel_plugin_qr_login', '扫码登录'),
                  ),
                ),
                PopupMenuItem<int>(
                  value: 2,
                  child: MenuListTile(
                    leading: const Icon(Icons.language_rounded, size: 20),
                    text: i18nOr('angel_plugin_web_login', '网页登录'),
                  ),
                ),
              ],
              icon: const Icon(Icons.login_rounded),
            )
          else if (canLogin)
            IconButton(
              tooltip: i18n('angel_plugin_login'),
              onPressed: () => onLogin(hasQr ? 1 : 2),
              icon: const Icon(Icons.login_rounded),
            ),
          IconButton(
            tooltip: i18n('delete'),
            onPressed: onRemove,
            icon: Icon(Icons.delete_outline_rounded, color: colors.error),
          ),
        ],
      ),
    );
    if (!canPickVersion) return tile;
    return PopupMenuButton<String>(
      key: ValueKey('angel-plugin-version-${handle.plugin.pluginId}'),
      tooltip: i18n('angel_plugin_version'),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      color: colors.surfaceContainerLow,
      position: PopupMenuPosition.under,
      offset: const Offset(8, 0),
      constraints: anchoredMenuConstraints(context),
      onSelected: (version) => onVersionSelected(version.isEmpty ? null : version),
      itemBuilder: (_) => <PopupMenuEntry<String>>[
        for (final String version in versions)
          PopupMenuItem<String>(
            value: version == versions.first ? '' : version,
            child: MenuListTile(
              leading: Icon(
                version == handle.plugin.version ? Icons.check_circle_rounded : Icons.circle_outlined,
                size: 20,
                color: version == handle.plugin.version ? colors.primary : null,
              ),
              text: version,
              trailing: version == versions.first
                  ? Text(i18n('angel_plugin_version_latest'), style: Theme.of(context).textTheme.bodySmall)
                  : null,
            ),
          ),
      ],
      // ListTile 自己的 onTap 只用于保外观；必须屏蔽，菜单才收得到点击。
      child: IgnorePointer(child: tile),
    );
  }
}

/// 「从链接安装」弹窗：自己持有输入框的 controller。
///
/// 之前 controller 由页面创建、`showDialog` 一返回就 dispose，但弹窗路由那时还在播
/// 退场动画、TextField 仍在使用它，点「取消」会触发 framework 的
/// `_dependents.isEmpty` 断言。交给弹窗自己的 State 销毁，时机才正确。
class _InstallUrlDialog extends StatefulWidget {
  const _InstallUrlDialog();

  @override
  State<_InstallUrlDialog> createState() => _InstallUrlDialogState();
}

class _InstallUrlDialogState extends State<_InstallUrlDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_controller.text.trim());

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(i18n('angel_plugin_install_url')),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(hintText: i18n('angel_plugin_install_url_hint')),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(i18n('cancel'))),
        FilledButton(onPressed: _submit, child: Text(i18n('confirm'))),
      ],
    );
  }
}
