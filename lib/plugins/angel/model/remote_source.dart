import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:livepool/core/network/http_client.dart';

/// Angel Live 在线插件源里的一条记录。
///
/// 官方目录接口（`/api/plugins`）只给元数据，真正能装的是「安装源」JSON 里的
/// `zipURL` / `zipURLs`；两种 JSON 字段基本一致，所以统一按宽松方式解析。
class AngelRemotePlugin {
  const AngelRemotePlugin({
    required this.pluginId,
    required this.version,
    required this.platformName,
    this.description = '',
    this.zipURL = '',
    this.zipURLs = const <String>[],
    this.sha256 = '',
    this.iconURL = '',
    this.authRequired = false,
    this.capabilities = const <String>[],
  });

  final String pluginId;
  final String version;
  final String platformName;
  final String description;
  final String zipURL;

  /// 规范化后的全部下载地址（去掉失效中转前缀、去重），[zipURL] 是其中第一条。
  final List<String> zipURLs;

  final String sha256;
  final String iconURL;
  final bool authRequired;

  /// 能力位里状态为 available 的项：playback / danmaku / search / categories …
  final List<String> capabilities;

  bool get canInstall => zipURL.isNotEmpty;

  String get displayName => platformName.trim().isEmpty ? pluginId : platformName.trim();

  /// 写进本地缓存用的 JSON，字段名与安装源 JSON 保持一致，
  /// 这样读回来还能走 [tryParse]，不用再维护一套解析逻辑。
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'pluginId': pluginId,
      'version': version,
      if (platformName.trim().isNotEmpty) 'platformName': platformName,
      if (description.trim().isNotEmpty) 'platformDescription': description,
      if (zipURL.isNotEmpty) 'zipURL': zipURL,
      if (zipURLs.length > 1) 'zipURLs': zipURLs,
      if (sha256.isNotEmpty) 'sha256': sha256,
      if (iconURL.isNotEmpty) 'iconURL': iconURL,
      if (authRequired) 'auth': <String, Object?>{'required': true},
      if (capabilities.isNotEmpty)
        'capabilities': <String, Object?>{
          for (final String capability in capabilities) capability: <String, Object?>{'status': 'available'},
        },
    };
  }

  static AngelRemotePlugin? tryParse(Object? value, {Uri? sourceBase}) {
    if (value is! Map) {
      return null;
    }
    final Map<String, dynamic> json = value.map<String, dynamic>(
      (Object? key, Object? item) => MapEntry<String, dynamic>('$key', item),
    );
    final String pluginId = '${json['pluginId'] ?? ''}'.trim();
    final String version = '${json['version'] ?? ''}'.trim();
    if (pluginId.isEmpty || version.isEmpty) {
      return null;
    }
    final List<String> declaredZipURLs = <String>[
      if (json['zipURL'] is String) '${json['zipURL']}'.trim(),
      if (json['zipURLs'] is List)
        for (final Object? item in json['zipURLs'] as List)
          if (item is String) item.trim(),
    ].where((String item) => item.isNotEmpty).toList();
    // 有些源把已经失效的 ghfast.top 中转写在第一条，去掉前缀留下真实地址再使用。
    final List<String> zipURLs = <String>[];
    for (final String item in declaredZipURLs) {
      final String cleaned = AngelRemoteSource.unwrapDeadProxy(item);
      if (cleaned.isNotEmpty && !zipURLs.contains(cleaned)) {
        zipURLs.add(cleaned);
      }
    }
    final Map<String, dynamic> auth = json['auth'] is Map
        ? (json['auth'] as Map).map<String, dynamic>((Object? k, Object? v) => MapEntry<String, dynamic>('$k', v))
        : <String, dynamic>{};
    final List<String> capabilities = <String>[];
    final Object? caps = json['capabilities'];
    if (caps is Map) {
      caps.forEach((Object? key, Object? value) {
        if (value is Map && '${value['status']}'.trim().toLowerCase() == 'available') {
          capabilities.add('$key');
        }
      });
    }
    final String icon = '${json['iconURL'] ?? ''}'.trim();
    final String sha = '${json['sha256'] ?? ''}'.trim().toLowerCase();
    String zipURL = zipURLs.isEmpty ? '' : zipURLs.first;
    // 目录接口不带 zip 地址；plugins.carsonn.works 的正式包有稳定的直链规则
    // （/zips/<id>/<version>.zip?sha256=…），只有这个站点做自动补齐。
    final String host = sourceBase?.host.toLowerCase() ?? '';
    final bool isCarsonn = host == 'carsonn.works' || host.endsWith('.carsonn.works');
    if (zipURL.isEmpty && sha.isNotEmpty && isCarsonn && sourceBase != null) {
      zipURL = '${sourceBase.origin}/zips/$pluginId/$version.zip?sha256=$sha';
    }
    final List<String> resolvedZipURLs = zipURL.isEmpty
        ? const <String>[]
        : <String>[zipURL, ...zipURLs.where((String item) => item != zipURL)];
    return AngelRemotePlugin(
      pluginId: pluginId,
      version: version,
      platformName: '${json['platformName'] ?? json['displayName'] ?? ''}',
      description: '${json['platformDescription'] ?? ''}',
      zipURL: zipURL,
      zipURLs: resolvedZipURLs,
      sha256: sha,
      iconURL: icon,
      authRequired: auth['required'] == true,
      capabilities: capabilities,
    );
  }
}

/// 一个 Angel Live 安装源（`https://…/s/<key>.json`）。
class AngelRemoteSource {
  const AngelRemoteSource({required this.name, required this.url, required this.plugins});

  /// GitHub raw 的 jsDelivr 接入点。
  ///
  /// 2026-12-24 无代理实测三个接入点都能读到索引；`cdn.jsdelivr.net` 在部分
  /// 运营商上会被 DNS 污染，多写两个备用节点可以让第一轮并发里至少有一条通。
  static const List<String> _jsdelivrPrefixes = <String>[
    'https://cdn.jsdelivr.net/gh/',
    'https://testingcf.jsdelivr.net/gh/',
    'https://gcore.jsdelivr.net/gh/',
  ];

  /// GitHub 原始地址的通用镜像前缀，按顺序尝试（ghfast.top 已失效，不再使用）。
  ///
  /// 2026-12-24 无代理实测可用：gh-proxy.com / ghproxy.net /
  /// edgeone.gh-proxy.org / hk.gh-proxy.org；statically、moeyy、llkk、
  /// ghproxy.cc、gitmirror 均不可达，不要加回来。
  static const List<String> _defaultMirrorPrefixes = <String>[
    'https://gh-proxy.com/',
    'https://ghproxy.net/',
    'https://edgeone.gh-proxy.org/',
    'https://hk.gh-proxy.org/',
  ];

  /// 已经无法访问的 GitHub 中转前缀，旧插件源里还残留着它们包过的地址。
  static const List<String> _deadProxyPrefixes = <String>['https://ghfast.top/'];

  /// 去掉失效中转前缀，返回真正的下载地址；没有失效前缀时原样返回。
  static String unwrapDeadProxy(String url) {
    String current = url.trim();
    bool changed = true;
    while (changed) {
      changed = false;
      for (final String prefix in _deadProxyPrefixes) {
        if (current.startsWith(prefix)) {
          current = current.substring(prefix.length).trim();
          changed = true;
        }
      }
    }
    return current;
  }

  /// 把一条 ZIP 下载地址展开成按优先级排列的候选地址。
  ///
  /// raw.githubusercontent.com 优先走 jsDelivr，其次 gh-proxy 系列，最后才直连
  /// GitHub；releases 直链（github.com）在国内直连经常超时，优先走 gh-proxy。
  static List<String> downloadCandidates(String url) {
    final String base = unwrapDeadProxy(url);
    final List<String> result = <String>[];
    void add(String value) {
      final String trimmed = value.trim();
      if (trimmed.isEmpty || result.contains(trimmed)) {
        return;
      }
      result.add(trimmed);
    }

    if (base.isEmpty) {
      return result;
    }
    final Uri? uri = Uri.tryParse(base);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return result;
    }
    String host = uri.host.toLowerCase();
    if (host == 'raw.githubusercontent.com' && uri.pathSegments.length >= 4) {
      final List<String> segments = uri.pathSegments;
      final String path = segments.sublist(3).join('/');
      for (final String prefix in _jsdelivrPrefixes) {
        add('$prefix${segments[0]}/${segments[1]}@${segments[2]}/$path');
      }
      for (final String prefix in _defaultMirrorPrefixes) {
        add('$prefix$base');
      }
      add(base);
    } else if (host == 'github.com') {
      for (final String prefix in _defaultMirrorPrefixes) {
        add('$prefix$base');
      }
      add(base);
    } else {
      add(base);
    }
    return result;
  }

  final String name;
  final String url;
  final List<AngelRemotePlugin> plugins;

  List<AngelRemotePlugin> get installable => plugins.where((AngelRemotePlugin plugin) => plugin.canInstall).toList();

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'name': name,
      'url': url,
      'plugins': <Object?>[for (final AngelRemotePlugin plugin in plugins) plugin.toJson()],
    };
  }

  /// 支持三种输入：
  /// - 安装源 JSON：`https://…/s/xxxx.json`
  /// - 目录接口：`https://…/api/plugins` 或站点根地址（会自动补 `/api/plugins`）
  /// - 深链：`angellive://install-source?source=<urlencoded URL>`
  ///
  /// 读取失败时会自动尝试镜像：GitHub 原始地址并发展开 jsDelivr，
  /// 直连类候选都失败后再并发展开 gh-proxy 系列前缀（`ghfast.top` 已失效，
  /// 不再使用），[extraMirrors] 里的地址一并放进直连那一轮。
  static Future<AngelRemoteSource> load(String input, {Dio? dio, List<String> extraMirrors = const <String>[]}) async {
    final Uri uri = _resolveInput(input);
    final List<Uri> candidates = _candidateUris(uri, extraMirrors);
    // 串行尝试会让「首选地址被墙」变成一次 8 秒白等：国内直连
    // raw.githubusercontent.com / *.github.io 基本都是超时，而 jsDelivr 几百毫秒
    // 就回来了。所以按「直连类」和「gh-proxy 类」分两轮，每轮内部并行：
    // 正常网络只打 1~2 个请求，首选被挡时也不等它超时。
    final List<Uri> direct = <Uri>[];
    final List<Uri> proxied = <Uri>[];
    for (final Uri candidate in candidates) {
      (_isProxyCandidate(candidate) ? proxied : direct).add(candidate);
    }
    final ({AngelRemoteSource? source, Object? error}) first = await _firstSuccess(
      direct,
      dio,
      uri.toString(),
    );
    if (first.source != null) return first.source!;
    final ({AngelRemoteSource? source, Object? error}) second = await _firstSuccess(
      proxied,
      dio,
      uri.toString(),
    );
    if (second.source != null) return second.source!;
    throw second.error ?? first.error ?? const FormatException('插件源加载失败');
  }

  /// 一个 gh-proxy 中转包裹的地址（第二轮才试）。
  static bool _isProxyCandidate(Uri uri) {
    final String text = uri.toString();
    return _defaultMirrorPrefixes.any(text.startsWith);
  }

  /// 并发跑一组候选，谁先解析成功就用谁，其余立刻取消。
  ///
  /// 取消不是可选项：gh-proxy 这类中转要排队回源，不取消会一直挂着占连接。
  static Future<({AngelRemoteSource? source, Object? error})> _firstSuccess(
    List<Uri> candidates,
    Dio? dio,
    String displayUrl,
  ) async {
    if (candidates.isEmpty) {
      return (source: null, error: null);
    }
    final CancelToken cancel = CancelToken();
    final Completer<({AngelRemoteSource? source, Object? error})> done =
        Completer<({AngelRemoteSource? source, Object? error})>();
    Object? lastError;
    int pending = candidates.length;
    for (final Uri candidate in candidates) {
      unawaited(
        _loadOne(candidate, dio, displayUrl, cancel).then(
          (AngelRemoteSource source) {
            if (done.isCompleted) return;
            done.complete((source: source, error: null));
            cancel.cancel('resolved');
          },
          onError: (Object error) {
            lastError = error;
            pending--;
            if (pending == 0 && !done.isCompleted) {
              done.complete((source: null, error: lastError));
            }
          },
        ),
      );
    }
    return done.future;
  }

  static Future<AngelRemoteSource> _loadOne(Uri uri, Dio? dio, String displayUrl, [CancelToken? cancel]) async {
    // 插件源的索引基本都在 GitHub raw 上：没注入 client 时也要走插件出口，
    // 裸 `Dio()` 会无视「插件代理」，源能列出插件却一装就失败。
    final Dio client = dio ?? HttpClient.instance.pluginDio;
    final Response<dynamic> response = await client.get<dynamic>(
      uri.toString(),
      cancelToken: cancel,
      options: Options(
        responseType: ResponseType.plain,
        followRedirects: true,
        // 首选直连地址被网络挡住时不要傻等：这一轮还有一个并行的 jsDelivr
        // 在跑，等太久只会拖慢整体的回退速度。
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 10),
        sendTimeout: const Duration(seconds: 5),
        validateStatus: (int? status) => status != null && status >= 200 && status < 300,
      ),
    );
    final Object? decoded = response.data is String ? jsonDecode(response.data as String) : response.data;
    if (decoded is! Map) {
      throw const FormatException('插件源不是 JSON 对象');
    }
    final List<Object?> rawPlugins = decoded['plugins'] is List ? decoded['plugins'] as List : const <Object?>[];
    if (rawPlugins.isEmpty) {
      throw const FormatException('插件源里没有任何插件');
    }
    final List<AngelRemotePlugin> plugins = <AngelRemotePlugin>[
      for (final Object? raw in rawPlugins)
        if (AngelRemotePlugin.tryParse(raw, sourceBase: uri) != null) AngelRemotePlugin.tryParse(raw, sourceBase: uri)!,
    ]..sort((AngelRemotePlugin a, AngelRemotePlugin b) => a.pluginId.compareTo(b.pluginId));
    final String name = '${decoded['sourceName'] ?? ''}'.trim();
    return AngelRemoteSource(name: name.isEmpty ? uri.host : name, url: displayUrl, plugins: plugins);
  }

  /// 生成按优先级排列的候选地址：首选地址 → [extraMirrors] → 自动镜像。
  static List<Uri> _candidateUris(Uri uri, List<String> extraMirrors) {
    final List<Uri> result = <Uri>[];
    void add(Uri? value) {
      if (value == null) {
        return;
      }
      final String text = value.toString();
      if (result.any((Uri item) => item.toString() == text)) {
        return;
      }
      result.add(value);
    }

    add(uri);
    for (final String mirror in extraMirrors) {
      final String trimmed = mirror.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      final Uri? parsed = Uri.tryParse(trimmed);
      if (parsed != null && (parsed.scheme == 'http' || parsed.scheme == 'https')) {
        add(parsed);
      }
    }
    final String host = uri.host.toLowerCase();
    final String full = uri.toString();
    // raw.githubusercontent.com/<owner>/<repo>/<ref>/<path> → jsDelivr 镜像
    // （实测最稳，先于其它镜像尝试）。
    if (host == 'raw.githubusercontent.com' && uri.pathSegments.length >= 4) {
      final List<String> segments = uri.pathSegments;
      final String path = segments.sublist(3).join('/');
      for (final String prefix in _jsdelivrPrefixes) {
        add(Uri.tryParse('$prefix${segments[0]}/${segments[1]}@${segments[2]}/$path'));
      }
    }
    if (host == 'raw.githubusercontent.com' || host == 'github.com') {
      for (final String prefix in _defaultMirrorPrefixes) {
        add(Uri.tryParse('$prefix$full'));
      }
    }
    return result;
  }

  static Uri _resolveInput(String input) {
    final String trimmed = input.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('请填写插件源地址');
    }
    if (trimmed.startsWith('angellive://')) {
      final Uri deepLink = Uri.parse(trimmed);
      final String? source = deepLink.queryParameters['source'];
      if (source == null || source.trim().isEmpty) {
        throw const FormatException('安装链接里没有 source 参数');
      }
      final String value = Uri.decodeComponent(source.trim());
      if (value.startsWith('http://') || value.startsWith('https://')) {
        return Uri.parse(value);
      }
      // 官方站点 plugins.carsonn.works 已下线，裸 key 短链无法再展开。
      throw const FormatException('短链安装源需要先展开成完整 URL（官方站点已下线）');
    }
    final Uri? parsed = Uri.tryParse(trimmed);
    if (parsed == null) {
      throw const FormatException('无法解析插件源地址');
    }
    if (parsed.scheme == 'http' || parsed.scheme == 'https') {
      final String path = parsed.path.toLowerCase();
      if (path.endsWith('.json')) {
        return parsed;
      }
      if (path.contains('/api/plugins')) {
        return parsed;
      }
      // 站点根地址：官方目录接口。注意它通常不带 zipURL，只适合看有哪些插件。
      return Uri(
        scheme: parsed.scheme,
        host: parsed.host,
        port: parsed.hasPort ? parsed.port : null,
        path: '/api/plugins',
      );
    }
    throw const FormatException('只支持 http/https 链接或 angellive:// 安装链接');
  }
}
