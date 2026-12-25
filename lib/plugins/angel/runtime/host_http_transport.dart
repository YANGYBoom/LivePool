import 'dart:convert';
import 'dart:io' show gzip, zlib;

import 'package:dio/dio.dart';
import 'package:livepool/core/network/http_client.dart';

// 模块内部相对导入。
import 'angel_transaction_jar.dart';
import 'host_contract.dart';

/// `Host.http.request` 的 Dart 实现。
///
/// 设计要点：
/// - 使用插件专用出口 [HttpClient.pluginDio]：跟随「插件代理」开关，地址沿用
///   应用代理的主机和端口。插件覆盖的境外平台需要代理，而宿主内置的境内平台
///   不需要，所以不能和 `HttpClient.dio`（应用代理）共用一份出口；
/// - 强制 `ResponseType.plain`，插件要的是原始文本，不是宿主解析后的对象；
/// - 不禁用非 2xx：插件经常靠 412/403 判断风控，宿主不能提前抛异常；
/// - 不自动注入 Cookie，除非调用方给出 [cookieHeaderProvider]。Angel Live 的
///   语义是「插件自己决定带不带、带哪些」，宿主只在登录事务里回灌。
class AngelHttpTransport {
  AngelHttpTransport({Dio? dio, this.cookieHeaderProvider, AngelTransactionJar? transactionJar, this.defaultPlatformId})
    : _injectedDio = dio,
      transactionJar = transactionJar ?? AngelTransactionJar();

  final Dio? _injectedDio;

  /// 每次请求都重新读出口：用户在设置里打开「插件代理」后，`rebuildDio` 会换掉
  /// 整个 dio（丢弃旧的直连连接池）。会话是长生命周期的，构造时就抓住旧实例
  /// 会让开关只对下次启动的插件会话生效。
  Dio get _dio => _injectedDio ?? HttpClient.instance.pluginDio;

  /// 当前出口 dio：默认是插件专用出口，测试可注入 fake 适配器。
  Dio get dio => _dio;

  /// 插件没有在请求里写 `platformId` 时，用所在插件的 id 查登录 Cookie。
  final String? defaultPlatformId;

  /// 给定时，只有插件明确要求登录态（`authMode != none`）才注入 Cookie。
  final String Function(Uri uri, String? platformId)? cookieHeaderProvider;

  /// 扫码等登录事务用的临时 Cookie 罐，和平台 Cookie 完全隔离。
  final AngelTransactionJar transactionJar;

  Future<AngelHostResult> request(Map<String, Object?> args) async {
    // 插件里存在两种调用形态，宿主必须都认：
    // 1) 扁平：{url, method, headers, timeout, body, followRedirects}
    // 2) 登录助手包装：{platformId, authMode, transactionId, request:{...}}
    final Map<String, Object?> envelope = args;
    final Object? rawRequest = args['request'];
    final Map<String, Object?> request = rawRequest is Map
        ? rawRequest.map<String, Object?>(
            (Object? key, Object? value) => MapEntry<String, Object?>(key.toString(), value),
          )
        : args;

    final String url = (request['url'] as String?)?.trim() ?? '';
    if (url.isEmpty) {
      return AngelHostResult.failure(code: 'INVALID_ARGS', message: 'http.request 缺少 url');
    }
    final Uri? uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) {
      return AngelHostResult.failure(code: 'INVALID_ARGS', message: '无法解析的 url: $url');
    }

    final String method = ((request['method'] as String?) ?? 'GET').toUpperCase();
    final Duration timeout = Duration(seconds: _asInt(request['timeout'], fallback: 20));
    final String? explicitPlatformId = (envelope['platformId'] as String?) ?? (request['platformId'] as String?);
    final String? platformId = (explicitPlatformId != null && explicitPlatformId.trim().isNotEmpty)
        ? explicitPlatformId
        : defaultPlatformId;
    // 两种调用形态都可能把 authMode / followRedirects 放在外层或请求体里。
    // 社区插件通常是扁平对象，只读外层会把平台登录态直接丢掉。
    final String authMode = (envelope['authMode'] as String?) ?? (request['authMode'] as String?) ?? 'none';
    final String transactionId = (envelope['transactionId'] as String?) ?? (request['transactionId'] as String?) ?? '';

    Map<String, String> headers = _asHeaders(request['headers']);
    headers = _normalizeAcceptEncoding(headers);
    final bool alreadyHasCookie = headers.keys.any((String key) => key.toLowerCase() == 'cookie');
    // Cookie 只在插件明确要求时才注入：none 是匿名请求，platform_cookie 用平台
    // 会话，login_transaction 用登录事务里的临时罐（M4 才有）。
    if (!alreadyHasCookie && authMode != 'none') {
      if (authMode == 'login_transaction') {
        final String cookie = transactionJar.cookieHeader(transactionId, uri);
        if (cookie.isNotEmpty) {
          headers = <String, String>{...headers, 'Cookie': cookie};
        }
      } else if (cookieHeaderProvider != null) {
        final String cookie = cookieHeaderProvider!(uri, platformId);
        if (cookie.isNotEmpty) {
          headers = <String, String>{...headers, 'Cookie': cookie};
        }
      }
    }

    // 插件有两种请求体写法：
    // - `body`：文本/JSON；
    // - `bodyBase64`：二进制协议（虎牙 WUP、B 站部分接口），必须按字节发出去，
    //   否则对端拿到空 body 会一直挂着等。
    Object? data = request['body'];
    final String bodyBase64 = '${request['bodyBase64'] ?? ''}';
    if (bodyBase64.isNotEmpty) {
      data = base64Decode(bodyBase64);
    } else if (data is Map || data is List) {
      data = jsonEncode(data);
      if (!headers.keys.any((String key) => key.toLowerCase() == 'content-type')) {
        headers = <String, String>{...headers, 'Content-Type': 'application/json'};
      }
    }

    final Object? followRedirectsValue = envelope['followRedirects'] ?? request['followRedirects'];
    final Options options = Options(
      method: method,
      headers: headers,
      // 必须收原始字节：WUP 这类协议要 base64 回给插件，按文本解码会丢字节。
      responseType: ResponseType.bytes,
      followRedirects: followRedirectsValue != false,
      validateStatus: (int? _) => true,
      sendTimeout: timeout,
      receiveTimeout: timeout,
    );

    try {
      final Response<dynamic> response = await _dio.request<dynamic>(
        url,
        data: data,
        options: options,
        cancelToken: null,
      );
      if (authMode == 'login_transaction' && transactionId.isNotEmpty) {
        transactionJar.capture(transactionId, uri, response.headers['set-cookie']);
      }
      final Headers responseHeaders = response.headers;
      final Map<String, String> flatHeaders = <String, String>{};
      responseHeaders.map.forEach((String name, List<String> values) {
        flatHeaders[name] = values.join(',');
      });
      final List<int> encodedBytes = response.data is List<int>
          ? response.data as List<int>
          : utf8.encode('${response.data ?? ''}');
      final List<int> rawBytes = _decodeContentEncoding(encodedBytes, flatHeaders);
      return AngelHostResult.success(<String, Object?>{
        'status': response.statusCode ?? 0,
        'statusCode': response.statusCode ?? 0,
        'bodyText': _decodeText(rawBytes, flatHeaders),
        'bodyBase64': base64Encode(rawBytes),
        'url': response.realUri.toString(),
        'headers': flatHeaders,
      });
    } on DioException catch (error) {
      final String code = switch (error.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout => 'TIMEOUT',
        DioExceptionType.badCertificate => 'TLS',
        DioExceptionType.cancel => 'CANCELLED',
        DioExceptionType.connectionError => 'NETWORK',
        _ => 'HTTP_ERROR',
      };
      return AngelHostResult.failure(code: code, message: error.message ?? error.toString());
    } on Object catch (error) {
      return AngelHostResult.failure(code: 'HTTP_ERROR', message: error.toString());
    }
  }

  /// 插件（例如 YY）会显式要求 `gzip, deflate, br, zstd`，但 Dart 的
  /// HttpClient 只会自动解 gzip；服务端一旦回 br/zstd，插件拿到的就是乱码。
  /// 统一收敛到宿主能解开的编码。
  Map<String, String> _normalizeAcceptEncoding(Map<String, String> headers) {
    String? key;
    for (final String candidate in headers.keys) {
      if (candidate.toLowerCase() == 'accept-encoding') {
        key = candidate;
        break;
      }
    }
    if (key == null) {
      return headers;
    }
    final List<String> tokens = headers[key]!
        .split(',')
        .map((String item) => item.trim().toLowerCase())
        .where((String item) => item.isNotEmpty)
        .toList();
    final bool onlySupported = tokens.every((String item) => item == 'gzip' || item == 'identity');
    if (onlySupported) {
      return headers;
    }
    return <String, String>{...headers, key: 'gzip, identity'};
  }

  /// 少数情况下底层已经解压但响应头仍保留 Content-Encoding，或者代理回包
  /// 没有自动解压；按魔数和声明再兜一层，失败时保留原始字节。
  List<int> _decodeContentEncoding(List<int> bytes, Map<String, String> headers) {
    if (bytes.isEmpty) {
      return bytes;
    }
    String encoding = '';
    for (final MapEntry<String, String> entry in headers.entries) {
      if (entry.key.toLowerCase() == 'content-encoding') {
        encoding = entry.value.toLowerCase();
        break;
      }
    }
    if (encoding.isEmpty) {
      return bytes;
    }
    try {
      if (encoding.contains('gzip') && bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) {
        return gzip.decode(bytes);
      }
      if (encoding.contains('deflate')) {
        return zlib.decode(bytes);
      }
    } on Object {
      // 已经是解压后的内容，或数据不完整：继续交给插件按原始字节处理。
    }
    return bytes;
  }

  /// 文本视图：插件里绝大多数解析还是 `JSON.parse(bodyText)`，二进制协议用
  /// `bodyBase64`。UTF-8 解码刻意宽松，坏字节不该把整次请求判成失败。
  String _decodeText(List<int> bytes, Map<String, String> headers) {
    if (bytes.isEmpty) {
      return '';
    }
    String? charset;
    for (final MapEntry<String, String> entry in headers.entries) {
      if (entry.key.toLowerCase() == 'content-type') {
        charset = entry.value.toLowerCase();
        break;
      }
    }
    if (charset != null && (charset.contains('gbk') || charset.contains('gb2312'))) {
      // 老站点的 GBK 页面：Dart 没有内置 GBK 解码器，保留字节由插件按需处理。
      return latin1.decode(bytes, allowInvalid: true);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  int _asInt(Object? value, {required int fallback}) {
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    if (value is String) {
      return int.tryParse(value.trim()) ?? fallback;
    }
    return fallback;
  }

  Map<String, String> _asHeaders(Object? value) {
    if (value is! Map) {
      return const <String, String>{};
    }
    final Map<String, String> result = <String, String>{};
    value.forEach((Object? key, Object? item) {
      if (item == null) {
        return;
      }
      result[key.toString()] = item is String ? item : item.toString();
    });
    return result;
  }
}
