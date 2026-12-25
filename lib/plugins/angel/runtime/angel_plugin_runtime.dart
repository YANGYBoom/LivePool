import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:livepool/get/get.dart';
import 'package:livepool/core/network/http_client.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';

// 模块内部相对导入。
import '../install/plugin_installer.dart';
import '../install/plugin_settings.dart';
import '../install/plugin_store.dart';
import '../model/loaded_plugin.dart';
import '../model/remote_source.dart';
import '../site/plugin_site_catalog.dart';
import 'angel_webview_js_engine.dart';
import 'angel_transaction_jar.dart';
import 'host_delegate_impl.dart';
import 'cookie_bridge.dart';
import 'host_http_transport.dart';
import 'plugin_session.dart';

/// 插件运行期的装配层：扫目录 → 为每个插件建「懒启动」的会话 → 注册站点。
///
/// 懒启动是刻意的：一次扫描可能有十几个插件，每个都起一个 JS 引擎会在启动时
/// 直接吃掉几百毫秒和一批内存；只有真的打开某个插件的分类/房间时，才建引擎。
class AngelPluginRuntime {
  AngelPluginRuntime({
    // 扫码登录走 login_transaction + loginChallenge 协议（协议版本 1）。
    // loginTransaction 打开后插件才会认为宿主支持临时 Cookie 罐。
    this.capabilities = const AngelHostCapabilities(loginTransaction: true, loginChallengeProtocol: 1),
    this.cookieProvider,
  });

  /// 全局单例，供启动流程调用。
  static final AngelPluginRuntime instance = AngelPluginRuntime(cookieProvider: AngelCookieBridge.snapshot);

  /// 刻意保持全关：能力位打开意味着插件会走更复杂的登录路径，而登录还没实现。
  final AngelHostCapabilities capabilities;

  /// 取当前平台 Cookie 表（键是插件 id / 内置 id）。为空表示匿名访问。
  ///
  /// 每次插件调用前都会重读一次：用户可能在应用里刚登录完，不该等重启。
  final Map<String, String> Function()? cookieProvider;

  final List<AngelPluginRunner> _runners = <AngelPluginRunner>[];

  /// 最近一次 bootstrap 用的目录，安装/卸载后按它重扫。
  Directory? _pluginRoot;

  /// 扫描并注册插件。返回扫描结果，调用方可以据此提示「哪些包坏了」。
  Future<PluginScanResult> bootstrap(Directory pluginRoot, {bool replaceExisting = true}) async {
    _pluginRoot = pluginRoot;
    final PluginStore store = PluginStore(pluginRoot);
    final PluginScanResult result = await store.scan(preferredVersion: AngelPluginSettings.pinnedVersion);
    if (replaceExisting) {
      await shutdown();
      AngelPluginCatalog.instance.clear();
    }
    final List<AngelPluginSiteHandle> handles = <AngelPluginSiteHandle>[];
    for (final LoadedPlugin plugin in result.plugins) {
      final AngelPluginRunner runner = AngelPluginRunner(
        plugin: plugin,
        capabilities: capabilities,
        cookieProvider: cookieProvider,
      );
      _runners.add(runner);
      handles.add(
        AngelPluginSiteHandle(
          plugin: plugin,
          invoker: runner.invoke,
          transactionCookies: runner.transactionCookieHeader,
          // 平台的显示/隐藏统一由「平台显示」页管理（hotAreasList），插件安装后
          // 一律参与平台集合；旧版本 Angel 插件页的停用标记不再生效，避免停用后
          // 无处重新打开。
          enabled: true,
        ),
      );
    }
    AngelPluginCatalog.instance.replaceAll(handles);
    final List<String> siteIds = handles
        .map((AngelPluginSiteHandle handle) => handle.siteId)
        .toList(growable: false);
    if (Get.isRegistered<FavoriteRoomController>()) {
      FavoriteRoomController.to.syncRuntimeSites(siteIds);
    }
    if (kDebugMode) {
      debugPrint(
        'Angel 插件已注册 ${handles.length} 个：${handles.map((AngelPluginSiteHandle h) => h.displayName).join('、')}'
        '${result.failures.isEmpty ? '' : '；失败 ${result.failures.length} 个'}',
      );
    }
    return result;
  }

  /// 从 ZIP 安装插件包，然后整表重扫。安装失败不会影响已装的插件。
  Future<LoadedPlugin> installZip(File zip) async {
    final Directory? pluginRoot = _pluginRoot;
    if (pluginRoot == null) {
      throw StateError('AngelPluginRuntime 还没 bootstrap，不知道插件目录');
    }
    final LoadedPlugin plugin = await PluginInstaller(pluginRoot)
        .installZipBytes(await zip.readAsBytes(), fileName: zip.path);
    await _syncPinToInstalled(pluginRoot, plugin);
    await bootstrap(pluginRoot);
    return plugin;
  }

  /// 安装内存里的 ZIP 字节（内置插件包重新勾选时用）。
  Future<LoadedPlugin> installZipBytes(Uint8List bytes, {String? fileName}) async {
    final Directory? pluginRoot = _pluginRoot;
    if (pluginRoot == null) {
      throw StateError('AngelPluginRuntime 还没 bootstrap，不知道插件目录');
    }
    final LoadedPlugin plugin = await PluginInstaller(pluginRoot)
        .installZipBytes(bytes, fileName: fileName);
    await _syncPinToInstalled(pluginRoot, plugin);
    await bootstrap(pluginRoot);
    return plugin;
  }

  /// 从链接安装：插件仓库/群文件给的 ZIP 直链，下载后走同一套安装流程。
  ///
  /// GitHub raw / Releases 地址会按 [AngelRemoteSource.downloadCandidates]
  /// 展开成多个镜像候选（jsDelivr、gh-proxy 等），某个地址下载或校验失败时
  /// 自动换下一个，避免源能用、插件却装不上。
  Future<LoadedPlugin> installZipUrl(String url, {String? sha256}) async {
    final Directory? pluginRoot = _pluginRoot;
    if (pluginRoot == null) {
      throw StateError('AngelPluginRuntime 还没 bootstrap，不知道插件目录');
    }
    final Uri? uri = Uri.tryParse(url.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw PluginInstallException('BAD_URL', '只支持 http/https 链接');
    }
    final List<String> candidates = AngelRemoteSource.downloadCandidates(uri.toString());
    if (candidates.isEmpty) {
      throw PluginInstallException('BAD_URL', '只支持 http/https 链接');
    }
    Object? lastError;
    for (final String candidate in candidates) {
      try {
        // 插件包几乎都托管在 GitHub raw / Releases，和插件接口同一条出口。
        final Response<List<int>> response = await HttpClient.instance.pluginDio.get<List<int>>(
          candidate,
          options: Options(
            responseType: ResponseType.bytes,
            followRedirects: true,
            receiveTimeout: const Duration(seconds: 60),
            validateStatus: (int? code) => code == 200,
          ),
        );
        final List<int>? bytes = response.data;
        if (bytes == null || bytes.isEmpty) {
          lastError = PluginInstallException('EMPTY_BODY', '下载到的内容是空的');
          continue;
        }
        final Uri? candidateUri = Uri.tryParse(candidate);
        final LoadedPlugin plugin = await PluginInstaller(pluginRoot)
            .installZipBytes(bytes, fileName: candidateUri?.path, expectedSha256: sha256);
        await _syncPinToInstalled(pluginRoot, plugin);
        await bootstrap(pluginRoot);
        return plugin;
      } on Object catch (error) {
        lastError = error;
      }
    }
    throw lastError ?? PluginInstallException('DOWNLOAD_FAILED', '插件包下载失败');
  }

  /// 装完把「跟最新」和「回滚」分清楚：装的是最高版本就清掉锁定，装的是旧版本
  /// （降级）就锁在它上面，否则扫描按最高版本又会把降级顶回去。
  Future<void> _syncPinToInstalled(Directory pluginRoot, LoadedPlugin plugin) async {
    final List<String> versions = PluginStore(pluginRoot).installedVersions(plugin.pluginId);
    if (versions.isEmpty) {
      await AngelPluginSettings.setPinnedVersion(plugin.pluginId, null);
      return;
    }
    await AngelPluginSettings.setPinnedVersion(
      plugin.pluginId,
      versions.first == plugin.version ? null : plugin.version,
    );
  }

  /// 卸载某个插件（删掉它的所有版本目录）并重扫。
  Future<PluginScanResult> uninstall(String pluginId) async {
    final Directory? pluginRoot = _pluginRoot;
    if (pluginRoot == null) {
      throw StateError('AngelPluginRuntime 还没 bootstrap，不知道插件目录');
    }
    await PluginStore(pluginRoot).remove(pluginId);
    return bootstrap(pluginRoot);
  }

  /// 卸载全部插件并释放引擎。重新扫描前会先调它，避免引擎泄漏。
  Future<void> shutdown() async {
    for (final AngelPluginRunner runner in _runners) {
      await runner.dispose();
    }
    _runners.clear();
  }
}

/// 单个插件的会话持有者。
///
/// 会话启动失败（语法错误、缺预加载脚本、manifest 版本不符）时，把错误留在
/// 首次调用处抛出，交给界面按「这个平台暂时不可用」处理，而不是让整个扫描失败。
class AngelPluginRunner {
  AngelPluginRunner({required this.plugin, required this.capabilities, this.cookieProvider});

  final LoadedPlugin plugin;
  final AngelHostCapabilities capabilities;
  final Map<String, String> Function()? cookieProvider;

  AngelPluginSession? _session;
  AngelJsEngine? _engine;
  AngelHostDelegateImpl? _delegate;
  final AngelTransactionJar _transactionJar = AngelTransactionJar();

  /// 与 [AngelPluginInvoker] 同签名，直接塞进站点句柄。
  Future<String> invoke(String function, Map<String, Object?> payload) async {
    final AngelPluginSession session = await _ensureSession();
    await _refreshCookies(session);
    return session.callRaw(function, payload);
  }

  /// 扫码登录成功后，把事务罐里抓到的 Cookie 拼成平台 Cookie 头。
  Future<String> transactionCookieHeader(String transactionId, List<String> domains) async {
    await _ensureSession();
    return _transactionJar.allCookies(transactionId, domains);
  }

  /// 把最新 Cookie 灌进 JS，供 `Host.session.getCookieHeader` 同步读取。
  Future<void> _refreshCookies(AngelPluginSession session) async {
    final Map<String, String>? cookies = cookieProvider?.call();
    if (cookies == null || cookies.isEmpty) {
      return;
    }
    await session.setSessionCookies(cookies);
  }

  Future<AngelPluginSession> _ensureSession() async {
    final AngelPluginSession? existing = _session;
    if (existing != null) {
      return existing;
    }
    final AngelWebViewJsEngine engine = AngelWebViewJsEngine();
    final AngelHostDelegateImpl delegate = AngelHostDelegateImpl(
      // 插件只在 authMode != none 时才要 Cookie，具体平台由请求里的 platformId 决定。
      httpTransport: AngelHttpTransport(
        transactionJar: _transactionJar,
        defaultPlatformId: plugin.pluginId,
        cookieHeaderProvider: (Uri uri, String? platformId) {
          final Map<String, String> cookies = cookieProvider?.call() ?? const <String, String>{};
          return cookies[platformId ?? ''] ?? cookies['default'] ?? '';
        },
      ),
    );
    delegate.eventSink = (String handle, String eventJson) {
      unawaited(engine.pushWsEvent(handle, eventJson));
    };
    final AngelPluginSession session = AngelPluginSession(
      plugin: plugin,
      engine: engine,
      hostDelegate: delegate,
      capabilities: capabilities,
    );
    _engine = engine;
    _delegate = delegate;
    _session = session;
    await session.start();
    await _refreshCookies(session);
    return session;
  }

  Future<void> dispose() async {
    final AngelPluginSession? session = _session;
    _session = null;
    if (session != null) {
      await session.dispose();
      return;
    }
    await _delegate?.closeAllSessions();
    await _engine?.dispose();
  }
}
