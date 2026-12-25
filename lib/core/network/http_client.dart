import 'dart:io' as io;
import 'dart:typed_data';

import 'package:dio/io.dart';
import 'package:dio/dio.dart';
import 'package:livepool/core/network/core_error.dart';
import 'package:livepool/core/network/custom_interceptor.dart';
import 'package:livepool/core/network/proxy_routing.dart';
import 'package:livepool/core/config/settings_service.dart';

class HttpClient {
  static const Duration _connectTimeout = Duration(seconds: 20);
  static const Duration _receiveTimeout = Duration(seconds: 20);
  static const Duration _sendTimeout = Duration(seconds: 20);

  static const int _downloadSuccessCode1 = 200;
  static const int _downloadSuccessCode2 = 206;

  static const String _errorGet = "发送GET请求失败";
  static const String _errorPost = "发送POST请求失败";
  static const String _errorHead = "发送HEAD请求失败";
  static const String _errorDownload = "下载请求失败";
  static const String _errorDownloadFailed = "下载失败";
  static const String _errorDownloadCancel = "下载已取消";

  HttpClient._();
  static final HttpClient instance = HttpClient._();

  /// 宿主自身发起的请求（平台目录、房间详情、播放地址等）。
  late Dio dio = _createDio();

  /// AngelLive 第三方插件平台发出的请求。
  ///
  /// 插件覆盖的平台大多是境外站点（Stripchat、17Live、LiveAll 里的国际站），
  /// 而宿主内置的虎牙/斗鱼/B 站等境内平台不需要代理。共用一份 dio 只能把整个
  /// 应用一起代理或一起直连，所以插件单独一个出口：用户只想让插件走代理时，
  /// 境内请求仍然保持 DIRECT。
  ///
  /// 出口规则是「插件代理 或 应用代理」：新增开关之前插件请求跟随应用代理，
  /// 不能因为拆了出口就让老用户升级后插件突然断网。地址沿用应用代理的主机和
  /// 端口，因为对端始终是同一台本机代理。
  late Dio pluginDio = _createDio(pluginTraffic: true);

  Dio _createDio({bool pluginTraffic = false}) {
    bool proxyEnabled() {
      final proxyCtrl = SettingsService.to.proxy;
      if (pluginTraffic) {
        return proxyCtrl.enableAngelProxy.value || proxyCtrl.enableAppProxy.value;
      }
      return proxyCtrl.enableAppProxy.value;
    }

    return Dio(BaseOptions(connectTimeout: _connectTimeout, receiveTimeout: _receiveTimeout, sendTimeout: _sendTimeout))
      ..transformer = CustomTransformer()
      ..httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () {
          final client = io.HttpClient();
          client.idleTimeout = const Duration(seconds: 30);
          // When the proxy is enabled, Clash (or similar) intercepts HTTPS
          // traffic and re-signs TLS with its own CA. That certificate isn't in
          // the system trust chain, so every request through the proxy would
          // fail with HandshakeException. The user explicitly enabled the
          // proxy, so we trust the proxy's certificate.
          client.badCertificateCallback = (cert, host, port) => proxyEnabled();
          client.findProxy = (uri) {
            final proxyCtrl = SettingsService.to.proxy;
            return buildProxyDirective(
              enabled: proxyEnabled(),
              host: proxyCtrl.appProxyHost.value,
              port: proxyCtrl.appProxyPort.value,
            );
          };
          return client;
        },
      )
      ..interceptors.add(CustomLogInterceptor());
  }

  void rebuildDio() {
    final oldDio = dio;
    final oldPluginDio = pluginDio;
    dio = _createDio();
    pluginDio = _createDio(pluginTraffic: true);
    oldDio.close(force: false);
    oldPluginDio.close(force: false);
  }

  Future<String> getText(
    String url, {
    Map<String, dynamic>? queryParameters,
    Map<String, dynamic>? header,
    CancelToken? cancel,
  }) async {
    try {
      final result = await dio.get(
        url,
        queryParameters: queryParameters,
        options: Options(responseType: ResponseType.plain, headers: header),
        cancelToken: cancel,
      );
      return result.data;
    } catch (e) {
      throw _handleError(e, _errorGet);
    }
  }

  Future<dynamic> getJson(
    String url, {
    Map<String, dynamic>? queryParameters,
    Map<String, dynamic>? header,
    CancelToken? cancel,
  }) async {
    try {
      final result = await dio.get(
        url,
        queryParameters: queryParameters,
        options: Options(responseType: ResponseType.json, headers: header),
        cancelToken: cancel,
      );
      return result.data;
    } catch (e) {
      throw _handleError(e, _errorGet);
    }
  }

  Future<Response<dynamic>> get(
    String url, {
    Map<String, dynamic>? queryParameters,
    Map<String, dynamic>? header,
    CancelToken? cancel,
  }) async {
    try {
      final result = await dio.get(
        url,
        queryParameters: queryParameters,
        options: Options(responseType: ResponseType.json, headers: header),
        cancelToken: cancel,
      );
      return result;
    } catch (e) {
      throw _handleError(e, _errorGet);
    }
  }

  /// GET [url] and return the raw body.
  ///
  /// Random-image endpoints are addressed directly and answer with a picture,
  /// but a misconfigured one answers JSON or an HTML page instead; the caller
  /// gets the bytes and decides, so nothing is sniffed or decoded here.
  Future<Uint8List> getBytes(
    String url, {
    Map<String, dynamic>? queryParameters,
    Map<String, dynamic>? header,
    CancelToken? cancel,
  }) async {
    try {
      final result = await dio.get<List<int>>(
        url,
        queryParameters: queryParameters,
        options: Options(responseType: ResponseType.bytes, headers: header),
        cancelToken: cancel,
      );
      return Uint8List.fromList(result.data ?? const <int>[]);
    } catch (e) {
      throw _handleError(e, _errorGet);
    }
  }

  Future<dynamic> postJson(
    String url, {
    Map<String, dynamic>? queryParameters,
    dynamic data,
    Map<String, dynamic>? header,
    bool formUrlEncoded = false,
    CancelToken? cancel,
  }) async {
    try {
      final result = await dio.post(
        url,
        queryParameters: queryParameters,
        data: data,
        options: Options(
          responseType: ResponseType.json,
          headers: header,
          contentType: formUrlEncoded ? Headers.formUrlEncodedContentType : null,
        ),
        cancelToken: cancel,
      );
      return result.data;
    } catch (e) {
      throw _handleError(e, _errorPost);
    }
  }

  Future<Response> head(
    String url, {
    Map<String, dynamic>? queryParameters,
    Map<String, dynamic>? header,
    CancelToken? cancel,
  }) async {
    try {
      final result = await dio.head(
        url,
        queryParameters: queryParameters,
        options: Options(headers: header, receiveDataWhenStatusError: true),
        cancelToken: cancel,
      );
      return result;
    } catch (e) {
      if (e is DioException && e.type == DioExceptionType.badResponse) {
        return e.response!;
      }
      throw HttpError(_errorHead);
    }
  }

  Future<io.File> download(
    String url,
    String savePath, {
    Map<String, dynamic>? header,
    CancelToken? cancel,
    Function(int value, int progress)? onReceiveProgress,
  }) async {
    final tempPath = "$savePath.part";
    final tempFile = io.File(tempPath);

    try {
      if (!await tempFile.exists()) {
        await tempFile.create(recursive: true);
      }
      final response = await dio.download(
        url,
        tempPath,
        cancelToken: cancel,
        onReceiveProgress: onReceiveProgress,
        options: Options(headers: header),
      );

      if (response.statusCode == _downloadSuccessCode1 || response.statusCode == _downloadSuccessCode2) {
        return await tempFile.rename(savePath);
      } else {
        throw HttpError(_errorDownloadFailed, statusCode: response.statusCode ?? 0);
      }
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        throw HttpError(_errorDownloadCancel);
      } else if (e.type == DioExceptionType.badResponse) {
        throw HttpError(e.message ?? "", statusCode: e.response?.statusCode ?? 0);
      } else {
        throw HttpError(_errorDownload);
      }
    }
  }

  HttpError _handleError(dynamic e, String defaultMsg) {
    if (e is DioException && e.type == DioExceptionType.badResponse) {
      final response = e.response;
      final body = response?.data?.toString();
      return HttpError(
        e.message ?? defaultMsg,
        statusCode: response?.statusCode ?? 0,
        responseBody: body == null || body.length <= 256 ? body : body.substring(0, 256),
        responseHeaders: <String, String>{
          for (final entry in response?.headers.map.entries ?? const <MapEntry<String, List<String>>>[])
            if (entry.value.isNotEmpty) entry.key: entry.value.join(', '),
        },
      );
    } else {
      return HttpError(defaultMsg);
    }
  }
}

class CustomTransformer extends BackgroundTransformer {
  @override
  Future<dynamic> transformResponse(RequestOptions options, ResponseBody responseBody) async {
    final contentType = responseBody.headers['content-type']?.first;

    if (contentType != null && contentType.toLowerCase().startsWith('json;')) {
      responseBody.headers['content-type'] = ['application/json${contentType.substring(4)}'];
    }

    return super.transformResponse(options, responseBody);
  }
}
