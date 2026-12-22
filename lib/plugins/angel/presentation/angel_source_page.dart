import 'package:livepool/core/index.dart';
import 'package:livepool/core/network/http_client.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/plugins/angel/install/plugin_sources.dart';
import 'package:livepool/plugins/angel/install/recommended_sources.dart';
import 'package:livepool/plugins/angel/model/remote_source.dart';
import 'package:livepool/plugins/angel/runtime/angel_plugin_runtime.dart';
import 'package:livepool/plugins/angel/site/plugin_brand_icon.dart';
import 'package:livepool/plugins/angel/site/plugin_site_catalog.dart';

/// 从在线插件源安装：支持官方站点生成的 `…/s/<key>.json` 安装源、`angellive://`
/// 深链，以及目录接口（目录接口只列清单，没有下载地址时不能装）。
class AngelSourcePage extends StatefulWidget {
  const AngelSourcePage({super.key});

  @override
  State<AngelSourcePage> createState() => _AngelSourcePageState();
}

class _AngelSourcePageState extends State<AngelSourcePage> {
  final TextEditingController _controller = TextEditingController();
  AngelRemoteSource? _source;
  List<String> _savedSources = <String>[];
  String? _error;
  bool _loading = false;
  String? _installingId;

  @override
  void initState() {
    super.initState();
    _savedSources = AngelPluginSourceStore.list();
    if (_savedSources.isNotEmpty) {
      _controller.text = _savedSources.first;
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    } else if (AngelRecommendedSources.all.isNotEmpty) {
      _controller.text = AngelRecommendedSources.all.first.url;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: LivePoolAppBar(title: Text(i18n('angel_plugin_source'))),
      body: ListView(
        physics: const LivePoolScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: <Widget>[
          if (_savedSources.isNotEmpty) ...<Widget>[
            context.buildGroupTitle(i18n('angel_plugin_source_saved')),
            context.buildModernCard(<Widget>[
              for (final String url in _savedSources)
                ListTile(
                  leading: const Icon(Icons.bookmark_outline_rounded),
                  title: Text(AngelPluginSourceStore.labelFor(url)),
                  subtitle: Text(url, maxLines: 1),
                  trailing: IconButton(
                    tooltip: i18n('delete'),
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () => _removeSource(url),
                  ),
                  onTap: _loading
                      ? null
                      : () {
                          _controller.text = url;
                          _load();
                        },
                ),
            ]),
            const SizedBox(height: 20),
          ],
          context.buildGroupTitle(i18n('angel_plugin_source_recommended')),
          context.buildModernCard(<Widget>[
            for (final AngelRecommendedSource source in AngelRecommendedSources.all)
              ListTile(
                leading: _brandIcon(angelPluginBrandIconForText('${source.label} ${source.url}')),
                title: Text(source.label),
                subtitle: Text(source.url, maxLines: 1),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: _loading ? null : () => _selectRecommended(source),
              ),
          ]),
          const SizedBox(height: 20),
          context.buildGroupTitle(i18n('angel_plugin_source')),
          context.buildModernCard(<Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: TextField(
                controller: _controller,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(hintText: i18n('angel_plugin_source_hint'), border: InputBorder.none),
                onSubmitted: (_) => _load(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      i18n('angel_plugin_source_note'),
                      style: AppTextStyles.t12.copyWith(color: Theme.of(context).hintColor),
                    ),
                  ),
                  TextButton(
                    onPressed: _loading ? null : _load,
                    child: _loading
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(i18n('angel_plugin_source_load')),
                  ),
                ],
              ),
            ),
          ]),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          if (_source != null) ...<Widget>[
            const SizedBox(height: 20),
            context.buildGroupTitle('${_source!.name} · ${_source!.plugins.length}'),
            context.buildModernCard(<Widget>[
              for (final AngelRemotePlugin plugin in _source!.plugins) _buildPluginTile(plugin),
            ]),
          ],
        ],
      ),
    );
  }

  /// 推荐源 / 插件条目的图标：能识别出插件就用内置品牌图标，否则退回通用图标。
  Widget _brandIcon(String? asset, {double size = 28}) {
    if (asset == null) {
      return Icon(Icons.recommend_outlined, size: size);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.24),
      child: Image.asset(asset, width: size, height: size, filterQuality: FilterQuality.medium),
    );
  }

  Widget _buildPluginTile(AngelRemotePlugin plugin) {
    final AngelPluginSiteHandle? handle = AngelPluginCatalog.instance.handleFor('angel_${plugin.pluginId}');
    final String installed = handle?.plugin.version ?? '';
    final bool upToDate = installed.isNotEmpty && installed == plugin.version;
    final StringBuffer subtitle = StringBuffer('v${plugin.version}');
    if (plugin.capabilities.isNotEmpty) {
      subtitle.write(' · ${plugin.capabilities.take(4).join('/')}');
    }
    if (plugin.authRequired) {
      subtitle.write(' · ${i18n('angel_plugin_login_required')}');
    }
    if (installed.isNotEmpty) {
      subtitle.write(upToDate ? ' · ${i18n('angel_plugin_source_installed')}' : ' · 已装 v$installed');
    }
    final Widget trailing;
    if (!plugin.canInstall) {
      trailing = Text(
        i18n('angel_plugin_source_no_zip'),
        style: AppTextStyles.t12.copyWith(color: Theme.of(context).hintColor),
      );
    } else if (_installingId == plugin.pluginId) {
      trailing = const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2));
    } else {
      trailing = TextButton(
        onPressed: upToDate || _installingId != null ? null : () => _install(plugin),
        child: Text(upToDate ? i18n('angel_plugin_source_installed') : i18n('angel_plugin_source_install')),
      );
    }
    final String? brandAsset = angelPluginBrandIcon(plugin.pluginId) ?? angelPluginBrandIconForText(plugin.displayName);
    final Widget leading = brandAsset != null
        ? _brandIcon(brandAsset, size: 40)
        : CircleAvatar(
            backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: Text(plugin.displayName.characters.first.toUpperCase()),
          );
    return ListTile(
      leading: leading,
      title: Text(plugin.displayName),
      subtitle: Text(subtitle.toString(), maxLines: 2),
      trailing: trailing,
    );
  }

  void _selectRecommended(AngelRecommendedSource source) {
    _controller.text = source.url;
    _loadUrl(source.url, mirrors: source.mirrors);
  }

  Future<void> _load() => _loadUrl(_controller.text.trim());

  Future<void> _loadUrl(String input, {List<String> mirrors = const <String>[]}) async {
    if (input.isEmpty) {
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final AngelRemoteSource source = await AngelRemoteSource.load(
        input,
        dio: HttpClient.instance.dio,
        extraMirrors: mirrors,
      );
      await AngelPluginSourceStore.add(input);
      final List<String> saved = AngelPluginSourceStore.list();
      if (!mounted) {
        return;
      }
      setState(() {
        _source = source;
        _savedSources = saved;
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  Future<void> _removeSource(String url) async {
    await AngelPluginSourceStore.remove(url);
    final List<String> saved = AngelPluginSourceStore.list();
    if (!mounted) {
      return;
    }
    setState(() {
      _savedSources = saved;
      if (_source != null && _source!.url == url) {
        _source = null;
        _error = null;
      }
    });
  }

  Future<void> _install(AngelRemotePlugin plugin) async {
    if (_installingId != null) {
      return;
    }
    setState(() => _installingId = plugin.pluginId);
    try {
      final installed = await AngelPluginRuntime.instance.installZipUrl(plugin.zipURL, sha256: plugin.sha256);
      if (!mounted) {
        return;
      }
      SnackBarUtil.success('${installed.manifest.displayTitle} ${installed.version}');
      FavoriteRoomController.to.addRuntimeSites(<String>[installed.siteId]);
      setState(() {});
    } on Object catch (error) {
      if (mounted) {
        SnackBarUtil.error('$error');
      }
    } finally {
      if (mounted) {
        setState(() => _installingId = null);
      }
    }
  }
}
