import 'package:dio/dio.dart' show DioException, DioExceptionType;
import 'package:flutter/services.dart' show ByteData, rootBundle;
import 'package:livepool/core/index.dart';
import 'package:livepool/core/network/http_client.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/plugins/angel/install/bundled_plugins.dart';
import 'package:livepool/plugins/angel/install/plugin_sources.dart';
import 'package:livepool/plugins/angel/install/recommended_sources.dart';
import 'package:livepool/plugins/angel/install/retired_sources.dart';
import 'package:livepool/plugins/angel/install/source_cache.dart';
import 'package:livepool/plugins/angel/model/loaded_plugin.dart';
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
  List<BundledAngelPackage> _bundledPackages = const <BundledAngelPackage>[];
  String? _error;
  bool _loading = false;

  /// 正在读取的列表项地址；为 null 表示这次读取来自输入框。
  /// 用它让对应的那一行显示 loading，而不是把地址写进输入框。
  String? _loadingUrl;

  /// 插件列表标题行的刷新：数据已经展示出来，只是重新拉一次最新版本。
  bool _refreshing = false;
  String? _installingId;
  String? _togglingBundledId;

  @override
  void initState() {
    super.initState();
    AngelPluginCatalog.instance.revision.addListener(_onCatalogChanged);
    _savedSources = AngelPluginSourceStore.list();
    _loadBundledPackages();
  }

  void _onCatalogChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _loadBundledPackages() async {
    final List<BundledAngelPackage> packages = await BundledAngelPlugins.listPackages();
    if (!mounted) {
      return;
    }
    setState(() => _bundledPackages = packages);
  }

  bool _isBundledInstalled(String pluginId) {
    return AngelPluginCatalog.instance.handles.any(
      (AngelPluginSiteHandle handle) => handle.plugin.pluginId == pluginId,
    );
  }

  /// 内置插件包勾选/取消：勾上安装内置 ZIP，取消卸载；
  /// 卸载后记住标记，重启也不会被启动时的内置种子自动装回来。
  Future<void> _toggleBundled(BundledAngelPackage package) async {
    if (_togglingBundledId != null) {
      return;
    }
    final bool installed = _isBundledInstalled(package.pluginId);
    setState(() => _togglingBundledId = package.pluginId);
    try {
      if (installed) {
        await AngelPluginRuntime.instance.uninstall(package.pluginId);
        await BundledAngelPlugins.rememberUninstalled(package.pluginId);
        if (mounted) {
          SnackBarUtil.success(i18n('angel_plugin_removed'));
        }
      } else {
        final ByteData data = await rootBundle.load(package.asset);
        final LoadedPlugin installedPlugin = await AngelPluginRuntime.instance.installZipBytes(
          data.buffer.asUint8List(),
          fileName: package.asset,
        );
        FavoriteRoomController.to.addRuntimeSites(<String>[installedPlugin.siteId]);
        if (mounted) {
          SnackBarUtil.success('${installedPlugin.manifest.displayTitle} ${installedPlugin.version}');
        }
      }
    } on Object catch (error) {
      if (mounted) {
        SnackBarUtil.error('$error');
      }
    } finally {
      if (mounted) {
        setState(() => _togglingBundledId = null);
      }
    }
  }

  @override
  void dispose() {
    AngelPluginCatalog.instance.revision.removeListener(_onCatalogChanged);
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
          context.buildGroupTitle(i18n('angel_plugin_source')),
          _buildSourceInputCard(context),
          if (_savedSources.isNotEmpty) ...<Widget>[
            const SizedBox(height: 20),
            context.buildGroupTitle(i18n('angel_plugin_source_saved')),
            context.buildModernCard(<Widget>[
              for (final String url in _savedSources)
                _buildSavedSourceTile(context, url),
            ]),
          ],
          if (_bundledPackages.isNotEmpty) ...<Widget>[
            const SizedBox(height: 20),
            context.buildGroupTitle(i18n('angel_plugin_bundled')),
            context.buildModernCard(<Widget>[
              for (final BundledAngelPackage package in _bundledPackages)
                ListTile(
                  leading: _brandIcon(angelPluginBrandIconForText('${package.displayName} ${package.pluginId}')),
                  title: Text(package.displayName),
                  subtitle: Text('v${package.version} · ${package.pluginId}'),
                  trailing: _togglingBundledId == package.pluginId
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : Checkbox(
                          value: _isBundledInstalled(package.pluginId),
                          onChanged: (_) => _toggleBundled(package),
                        ),
                  onTap: _togglingBundledId == null ? () => _toggleBundled(package) : null,
                ),
            ]),
          ],
          const SizedBox(height: 20),
          context.buildGroupTitle(i18n('angel_plugin_source_recommended')),
          context.buildModernCard(<Widget>[
            for (final AngelRecommendedSource source in AngelRecommendedSources.all)
              ListTile(
                leading: _brandIcon(angelPluginBrandIconForText('${source.label} ${source.url}')),
                title: Text(source.label),
                subtitle: Text(source.url, maxLines: 1),
                trailing: _buildTrailingWithLoading(source.url, const Icon(Icons.chevron_right_rounded)),
                onTap: _loading || _refreshing ? null : () => _selectRecommended(source),
              ),
          ]),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          if (_source != null) ...<Widget>[
            const SizedBox(height: 20),
            _buildSourceHeader(context, _source!),
            context.buildModernCard(<Widget>[
              for (final AngelRemotePlugin plugin in _source!.plugins) _buildPluginTile(plugin),
            ]),
          ],
        ],
      ),
    );
  }

  /// 「已配置的插件源」条目：显示与推荐源一致的图标和名称，避免只看到
  /// 一长串 URL 认不出自己添加的是哪一个。
  ///
  /// 已下线的官方源（`carsonn.works`）单独标出来：副标题说明下线原因，
  /// 点击不再发起请求，而是提示到下方「推荐插件源」里换一条。
  Widget _buildSavedSourceTile(BuildContext context, String url) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final AngelRetiredSource? retired = AngelRetiredSources.matchUrl(url);
    final Map<String, String>? meta = AngelPluginSourceStore.metaFor(url);
    final AngelRecommendedSource? recommended = AngelRecommendedSources.matchUrl(url);
    final String title =
        retired?.label ??
        recommended?.label ??
        meta?['name'] ??
        AngelPluginSourceStore.labelFor(url);
    final String iconHint = '${meta?['icon'] ?? ''} $title $url';
    final String? brandAsset = angelPluginBrandIconForText(iconHint);
    final Widget bodyUrl = Text(url, maxLines: 1, overflow: TextOverflow.ellipsis);
    final Widget leading;
    final Widget subtitle;
    if (retired != null) {
      leading = Icon(Icons.link_off_rounded, color: colors.error);
      subtitle = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          bodyUrl,
          Text(
            i18n('angel_plugin_source_retired_hint'),
            style: AppTextStyles.t12.copyWith(color: colors.error),
          ),
        ],
      );
    } else {
      leading = brandAsset != null ? _brandIcon(brandAsset, size: 36) : const Icon(Icons.bookmark_outline_rounded);
      subtitle = bodyUrl;
    }
    return ListTile(
      leading: leading,
      title: Text(title, maxLines: 2),
      subtitle: subtitle,
      trailing: _buildTrailingWithLoading(
        url,
        IconButton(
          tooltip: i18n('delete'),
          icon: const Icon(Icons.delete_outline_rounded),
          onPressed: () => _removeSource(url),
        ),
      ),
      onTap: _loading || _refreshing
          ? null
          : () {
              if (retired != null) {
                _notifyRetired(retired);
                return;
              }
              // 直接读取该源，不回填输入框：输入框只用于用户手填地址。
              _loadUrl(url, listItem: true);
            },
    );
  }

  /// 下线源只提示、不发请求：整站已停，重试只会再等一次超时。
  void _notifyRetired(AngelRetiredSource retired) {
    SnackBarUtil.error('${retired.reason}；${i18n('angel_plugin_source_retired_hint')}');
  }

  /// 已读取的插件源标题行：名称与数量 + 手动刷新。
  ///
  /// 列表默认展示本地快照（快，且不需要科学上网），要拿最新版本时点刷新。
  Widget _buildSourceHeader(BuildContext context, AngelRemoteSource source) {
    return Row(
      children: <Widget>[
        Expanded(child: context.buildGroupTitle('${source.name} · ${source.plugins.length}')),
        if (_refreshing)
          const Padding(
            padding: EdgeInsets.only(right: 12, bottom: 10),
            child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else
          IconButton(
            tooltip: i18n('angel_plugin_source_refresh'),
            iconSize: 18,
            padding: const EdgeInsets.only(bottom: 10),
            constraints: const BoxConstraints(),
            onPressed: _loading || _refreshing ? null : () => _refreshSource(source),
            icon: const Icon(Icons.refresh_rounded),
          ),
      ],
    );
  }

  /// 列表项尾部的 loading：放在原有图标（右箭头 / 删除）的左边，
  /// 只在这一行正在读取时出现，避免用户点了不知道有没有在加载。
  Widget _buildTrailingWithLoading(String url, Widget trailing) {
    if (!_loading || _loadingUrl != url) {
      return trailing;
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        const SizedBox(width: 4),
        trailing,
      ],
    );
  }

  /// 在线插件源输入区：做成有边框、有底色、带图标和明确按钮的卡片，
  /// 让用户一眼看出这里可以直接填写插件源地址。
  Widget _buildSourceInputCard(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final bool hasText = _controller.text.trim().isNotEmpty;
    // 输入框里填的是已下线的官方域名：立即提示，不用等点了「读取」再超时一次。
    final AngelRetiredSource? retiredInput = AngelRetiredSources.matchUrl(_controller.text);
    // 只有输入框触发的读取才在这里显示 loading；点列表项时 loading 在那一行。
    final bool inputLoading = _loading && _loadingUrl == null;
    final OutlineInputBorder baseBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: colors.primary.withValues(alpha: 0.55), width: 1.2),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      decoration: BoxDecoration(
        color: colors.primaryContainer.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.primary.withValues(alpha: 0.6), width: 1.3),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.link_rounded, size: 18, color: colors.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  i18n('angel_plugin_source_input_title'),
                  style: AppTextStyles.t13SemiBold.copyWith(color: colors.primary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _controller,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.go,
            autocorrect: false,
            enableSuggestions: false,
            style: AppTextStyles.t14,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _load(),
            decoration: InputDecoration(
              hintText: i18n('angel_plugin_source_hint'),
              hintStyle: AppTextStyles.t13.copyWith(color: colors.onSurfaceVariant.withValues(alpha: 0.75)),
              filled: true,
              fillColor: colors.surface,
              prefixIcon: Icon(Icons.edit_rounded, size: 20, color: colors.primary),
              suffixIcon: hasText
                  ? IconButton(
                      tooltip: i18n('angel_plugin_source_clear'),
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: _loading
                          ? null
                          : () {
                              _controller.clear();
                              setState(() => _error = null);
                            },
                    )
                  : null,
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
              enabledBorder: baseBorder,
              border: baseBorder,
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: colors.primary, width: 2),
              ),
            ),
          ),
          if (retiredInput != null) ...<Widget>[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(Icons.link_off_rounded, size: 16, color: colors.error),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${retiredInput.reason}；${i18n('angel_plugin_source_retired_hint')}',
                    style: AppTextStyles.t12.copyWith(color: colors.error),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          SizedBox(
            height: 44,
            child: FilledButton.icon(
              onPressed: _loading || _refreshing || retiredInput != null ? null : _load,
              icon: inputLoading
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: colors.onSurfaceVariant),
                    )
                  : const Icon(Icons.travel_explore_rounded, size: 20),
              label: Text(inputLoading ? i18n('angel_plugin_source_loading') : i18n('angel_plugin_source_load')),
              style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
            ),
          ),
          const SizedBox(height: 8),
          Text(i18n('angel_plugin_source_note'), style: AppTextStyles.t12.copyWith(color: Theme.of(context).hintColor)),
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
    _loadUrl(source.url, listItem: true);
  }

  Future<void> _load() => _loadUrl(_controller.text.trim());

  /// 缓存 / 去重的键：推荐源和它的镜像地址算同一个源，共用一个快照。
  String _cacheKey(String input) {
    final String trimmed = input.trim();
    return AngelRecommendedSources.matchUrl(trimmed)?.url ?? trimmed;
  }

  List<String> _mirrorsFor(String input) {
    return AngelRecommendedSources.matchUrl(input)?.mirrors ?? const <String>[];
  }

  /// 显式刷新：忽略本地快照重新读一次，失败时保留已经展示的数据。
  Future<void> _refreshSource(AngelRemoteSource source) {
    return _loadUrl(source.url, forceRefresh: true, fromHeader: true);
  }

  /// [listItem] 为 true 表示这次读取由列表项点击触发：
  /// 输入框保持用户自己填写的内容，loading 显示在被点击的那一行。
  /// [fromHeader] 表示插件列表标题行里的刷新，loading 显示在刷新按钮的位置。
  ///
  /// 已经有缓存时直接展示上次读到的插件列表，不再请求网络（插件源索引在境外
  /// 主机上，重复请求既慢又容易撞上被挡的节点）；[forceRefresh] 由用户显式
  /// 刷新时才走网络。
  Future<void> _loadUrl(
    String input, {
    bool listItem = false,
    bool forceRefresh = false,
    bool fromHeader = false,
  }) async {
    final String trimmed = input.trim();
    if (trimmed.isEmpty || _loading || _refreshing) {
      return;
    }
    // 已下线的官方源：直接给结论，不再等一次超时。
    final AngelRetiredSource? retired = AngelRetiredSources.matchUrl(trimmed);
    if (retired != null) {
      final String message = '${retired.reason}；${i18n('angel_plugin_source_retired_hint')}';
      setState(() {
        _error = message;
        _source = null;
      });
      _notifyRetired(retired);
      return;
    }
    final String key = _cacheKey(trimmed);
    if (!forceRefresh) {
      final AngelRemoteSource? cached = AngelSourceCache.read(key);
      if (cached != null) {
        setState(() {
          _source = cached;
          _error = null;
        });
        return;
      }
    }
    setState(() {
      if (fromHeader) {
        _refreshing = true;
      } else {
        _loading = true;
        _loadingUrl = listItem ? trimmed : null;
      }
      _error = null;
    });
    try {
      final AngelRemoteSource source = await AngelRemoteSource.load(
        trimmed,
        dio: HttpClient.instance.pluginDio,
        extraMirrors: _mirrorsFor(trimmed),
      );
      final AngelRecommendedSource? recommended = AngelRecommendedSources.matchUrl(trimmed);
      final String sourceName = recommended?.label ?? source.name.trim();
      final String displayName = sourceName.isNotEmpty ? sourceName : AngelPluginSourceStore.labelFor(trimmed);
      final String iconHint = <String>[
        displayName,
        source.name,
        for (final AngelRemotePlugin plugin in source.plugins) '${plugin.pluginId} ${plugin.displayName}',
        trimmed,
      ].where((String item) => item.trim().isNotEmpty).join(' ');
      await AngelPluginSourceStore.add(trimmed, name: displayName, iconHint: iconHint);
      await AngelSourceCache.write(key, source);
      final List<String> saved = AngelPluginSourceStore.list();
      if (!mounted) {
        return;
      }
      setState(() {
        _source = source;
        _savedSources = saved;
        _loading = false;
        _loadingUrl = null;
        _refreshing = false;
      });
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = _errorText(error);
        _loading = false;
        _loadingUrl = null;
        _refreshing = false;
      });
      if (listItem || fromHeader) {
        // 列表项触发的读取失败时页面底部提示可能不在视野内，用浮层补一条。
        SnackBarUtil.error(_errorText(error));
      }
    }
  }

  String _errorText(Object error) {
    // 首选地址和镜像全部连不上时，原始 DioException 文案对用户没有意义。
    if (error is DioException) {
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.connectionError:
          return i18n('plugin_source_unreachable');
        default:
          break;
      }
    }
    return '$error';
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
