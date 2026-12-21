import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/network/http_client.dart';

class IconLibraryIcon {
  const IconLibraryIcon({required this.name, required this.url});

  final String name;
  final String url;

  Map<String, dynamic> toJson() => {'name': name, 'url': url};

  factory IconLibraryIcon.fromJson(Map<String, dynamic> json) =>
      IconLibraryIcon(name: json['name'] as String? ?? '', url: json['url'] as String? ?? '');
}

class IconLibrary {
  const IconLibrary({
    required this.name,
    required this.url,
    this.icons = const [],
    this.loading = false,
    this.error = '',
    this.detail = '',
  });

  final String name;
  final String url;
  final List<IconLibraryIcon> icons;
  final bool loading;
  final String error;

  /// 失败原因的技术细节（如 HTTP 404），只用于排查，不参与 i18n。
  final String detail;

  IconLibrary copyWith({
    String? name,
    String? url,
    List<IconLibraryIcon>? icons,
    bool? loading,
    String? error,
    String? detail,
  }) => IconLibrary(
    name: name ?? this.name,
    url: url ?? this.url,
    icons: icons ?? this.icons,
    loading: loading ?? this.loading,
    error: error ?? this.error,
    detail: detail ?? this.detail,
  );

  Map<String, dynamic> toJson() => {'name': name, 'url': url, 'icons': icons.map((icon) => icon.toJson()).toList()};

  factory IconLibrary.fromJson(Map<String, dynamic> json) => IconLibrary(
    name: json['name'] as String? ?? '',
    url: json['url'] as String? ?? '',
    icons: (json['icons'] as List? ?? const [])
        .whereType<Map>()
        .map((item) {
          final data = Map<String, dynamic>.from(item);
          return IconLibraryIcon(name: data['name'] as String? ?? '', url: data['url'] as String? ?? '');
        })
        .where((icon) => icon.url.isNotEmpty)
        .toList(),
  );
}

class _ParsedLibrary {
  const _ParsedLibrary({required this.name, required this.icons});

  final String name;
  final List<IconLibraryIcon> icons;
}

/// 抓取失败时带上可读的技术原因（`HTTP 404` / `TIMEOUT` / `JSON`），
/// 让“加载失败”能区分地址写错和网络问题。
class _LibraryFetchException implements Exception {
  const _LibraryFetchException(this.detail);

  final String detail;

  @override
  String toString() => 'LibraryFetchException($detail)';
}

/// 图标库：用户添加 JSON 地址，解析成一组可点选的图标。
///
/// 图标本身缓存在本地，离开网络也能在站点编辑里继续选上次拉到的图标。
class IconLibraryController extends GetxController {
  static const _storageKey = 'browserIconLibraries';

  final Rx<List<IconLibrary>> libraries = hiveObject(
    _storageKey,
    <IconLibrary>[],
    fromJson: (json) => (json['list'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => IconLibrary.fromJson(Map<String, dynamic>.from(item)))
        .where((library) => library.url.isNotEmpty)
        .toList(),
    toJson: (items) => {'list': items.map((library) => library.toJson()).toList()},
  );

  static String? normalizeUrl(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return null;
    final uri = Uri.tryParse(value.contains('://') ? value : 'https://$value');
    if (uri == null || !{'http', 'https'}.contains(uri.scheme) || uri.host.isEmpty) return null;
    return uri.toString();
  }

  IconLibrary? byUrl(String url) => libraries.v.where((library) => library.url == url).firstOrNull;

  /// 返回 null 表示已经开始加载；返回键名表示参数有问题。
  Future<String?> addLibrary({required String name, required String url}) async {
    final uri = normalizeUrl(url);
    if (uri == null) return 'browser_icon_library_invalid_url';
    if (libraries.v.any((library) => library.url == uri)) return 'browser_icon_library_duplicate';
    libraries.v = [...libraries.v, IconLibrary(name: name.trim(), url: uri, loading: true)];
    await _load(uri, customName: name.trim());
    return null;
  }

  Future<String?> updateLibrary({required String oldUrl, required String name, required String url}) async {
    final uri = normalizeUrl(url);
    if (uri == null) return 'browser_icon_library_invalid_url';
    if (libraries.v.any((library) => library.url == uri && library.url != oldUrl)) {
      return 'browser_icon_library_duplicate';
    }
    final existing = byUrl(oldUrl);
    if (existing == null) return null;
    libraries.v = libraries.v
        .map(
          (library) => library.url == oldUrl
              ? existing.copyWith(name: name.trim(), url: uri, loading: true, error: '')
              : library,
        )
        .toList();
    await _load(uri, customName: name.trim());
    return null;
  }

  Future<void> refreshLibrary(IconLibrary library) => _load(library.url, customName: library.name);

  void remove(IconLibrary library) => libraries.v = libraries.v.where((item) => item.url != library.url).toList();

  void _patch(String url, IconLibrary Function(IconLibrary library) update) {
    libraries.v = libraries.v.map((library) => library.url == url ? update(library) : library).toList();
  }

  Future<void> _load(String url, {String customName = ''}) async {
    _patch(url, (library) => library.copyWith(loading: true, error: '', detail: ''));
    try {
      final parsed = await _fetch(url);
      final resolved = customName.trim().isNotEmpty
          ? customName.trim()
          : (parsed.name.isNotEmpty ? parsed.name : _nameFromUrl(url));
      _patch(url, (library) => IconLibrary(name: resolved, url: url, icons: parsed.icons, loading: false));
    } on _LibraryFetchException catch (error) {
      _patch(
        url,
        (library) => library.copyWith(loading: false, error: 'browser_icon_library_fetch_failed', detail: error.detail),
      );
    } catch (error) {
      _patch(
        url,
        (library) => library.copyWith(
          loading: false,
          error: 'browser_icon_library_fetch_failed',
          detail: error.runtimeType.toString(),
        ),
      );
    }
  }

  Future<_ParsedLibrary> _fetch(String url) async {
    try {
      return await _fetchOnce(url);
    } catch (_) {
      // 部分图标库同时提供同名的 .js / .json，用户贴错后缀时自动换 .json 再试一次。
      final fallback = _jsonFallbackUrl(url);
      if (fallback == null) rethrow;
      return _fetchOnce(fallback);
    }
  }

  Future<_ParsedLibrary> _fetchOnce(String url) async {
    final Response<List<int>> response;
    try {
      response = await HttpClient.instance.dio.get<List<int>>(
        url,
        options: Options(responseType: ResponseType.bytes, receiveTimeout: const Duration(seconds: 30)),
      );
    } on DioException catch (error) {
      throw _LibraryFetchException(_networkDetail(error));
    }
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) throw _LibraryFetchException('HTTP $status');
    final text = utf8.decode(response.data ?? const [], allowMalformed: true);
    final dynamic decoded;
    try {
      decoded = jsonDecode(_stripBom(text));
    } catch (_) {
      throw const _LibraryFetchException('JSON');
    }
    return _parse(decoded, Uri.parse(url));
  }

  static String _networkDetail(DioException error) {
    final status = error.response?.statusCode;
    if (status != null) return 'HTTP $status';
    return switch (error.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout => 'TIMEOUT',
      _ => 'NETWORK',
    };
  }

  /// `.../tubiao.js` → `.../tubiao.json`；不是 .js 后缀时返回 null。
  static String? _jsonFallbackUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final path = uri.path;
    if (!path.toLowerCase().endsWith('.js')) return null;
    return uri.replace(path: '${path.substring(0, path.length - 3)}.json').toString();
  }

  static String _stripBom(String text) => text.startsWith('\uFEFF') ? text.substring(1) : text;

  static _ParsedLibrary _parse(dynamic decoded, Uri base) {
    var name = '';
    dynamic rawIcons = decoded;
    if (decoded is Map) {
      name = _firstString(decoded, const ['name', 'title', 'library', 'libraryName']);
      rawIcons = _firstValue(decoded, const ['icons', 'iconList', 'items', 'list', 'data']) ?? const [];
    }
    if (rawIcons is Map) {
      final nested = _firstValue(rawIcons, const ['icons', 'iconList', 'items', 'list', 'data']);
      if (nested != null) rawIcons = nested;
    }

    final icons = <IconLibraryIcon>[];
    final seen = <String>{};
    void add(IconLibraryIcon? icon) {
      if (icon == null || icon.url.isEmpty || !seen.add(icon.url)) return;
      icons.add(icon);
    }

    if (rawIcons is List) {
      for (final item in rawIcons) {
        add(_parseIcon(item, base));
      }
    } else if (rawIcons is Map) {
      // {"图标名": "图标地址"} 形式。
      rawIcons.forEach((key, value) {
        if (value is String) add(_iconFromUrl(value, base, name: '$key'));
        if (value is Map) add(_parseIcon(value, base));
      });
    }
    return _ParsedLibrary(name: name, icons: icons);
  }

  static IconLibraryIcon? _parseIcon(dynamic item, Uri base) {
    if (item is String) return _iconFromUrl(item, base);
    if (item is Map) {
      final rawUrl = _firstString(item, const ['url', 'icon', 'src', 'path', 'image', 'value']);
      if (rawUrl.isEmpty) return null;
      final label = _firstString(item, const ['name', 'title', 'label', 'key']);
      return _iconFromUrl(rawUrl, base, name: label);
    }
    return null;
  }

  static IconLibraryIcon? _iconFromUrl(String raw, Uri base, {String name = ''}) {
    final value = raw.trim();
    if (value.isEmpty) return null;
    final resolved = _resolve(value, base);
    if (resolved.isEmpty) return null;
    return IconLibraryIcon(name: name.isNotEmpty ? name : _nameFromUrl(resolved), url: resolved);
  }

  static String _resolve(String value, Uri base) {
    if (value.startsWith('data:')) return value;
    final uri = Uri.tryParse(value);
    if (uri == null) return '';
    if (uri.hasScheme) return uri.toString();
    if (value.startsWith('//')) return '${base.scheme}:$value';
    return base.resolve(value).toString();
  }

  static String _nameFromUrl(String url) {
    final path = Uri.tryParse(url)?.path ?? '';
    final segments = path.split('/').where((segment) => segment.isNotEmpty).toList();
    if (segments.isEmpty) return Uri.tryParse(url)?.host ?? '';
    var name = Uri.decodeComponent(segments.last);
    final dot = name.lastIndexOf('.');
    if (dot > 0) name = name.substring(0, dot);
    return name;
  }

  static String _firstString(Map<dynamic, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = map[key];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return '';
  }

  static dynamic _firstValue(Map<dynamic, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = map[key];
      if (value is List || value is Map) return value;
    }
    return null;
  }
}
