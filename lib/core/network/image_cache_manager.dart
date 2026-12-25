import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

class AppImageCacheManager {
  static const String key = 'livePoolImagesV2';
  static String Function()? _proxyDirectiveProvider;

  static final CacheManager instance = _createManager();

  static CacheManager _createManager() {
    final client = HttpClient()
      ..idleTimeout = const Duration(seconds: 30)
      // 死掉的图片代理（DNS 黑洞）默认会一直挂到系统超时，一张封面就能拖 25 秒。
      ..connectionTimeout = const Duration(seconds: 10)
      ..badCertificateCallback = (X509Certificate cert, String host, int port) {
        // Ignore all HTTPS certificate validation errors.
        return true;
      };

    client.findProxy = (_) {
      try {
        return _proxyDirectiveProvider?.call() ?? 'DIRECT';
      } catch (_) {
        return 'DIRECT';
      }
    };

    return CacheManager(
      Config(
        key,
        // 封面/头像的地址基本是稳定的：只要 URL 不变就是同一张图，过期由用户
        // 手动「刷新缩略图」通过 imageCacheEpoch 换缓存键来完成。
        // 原来 30 分钟 + 320 个对象会把「半小时没看过的封面」当垃圾删掉，重启后
        // 整页重新下载，插件平台（小雅等分区上百个）尤其明显。
        stalePeriod: const Duration(days: 7),
        maxNrOfCacheObjects: 800,
        fileService: _StableHttpFileService(httpClient: IOClient(client)),
      ),
    );
  }

  static Future<void> initialize({String Function()? proxyDirectiveProvider}) async {
    _proxyDirectiveProvider = proxyDirectiveProvider;
    instance;
  }

  static Future<void> remove(String url) async {
    final fileInfo = await instance.getFileFromCache(url);

    if (fileInfo == null) {
      return;
    }

    final file = fileInfo.file;

    for (var i = 0; i < 5; i++) {
      try {
        if (!await file.exists()) {
          return;
        }

        await file.delete();
        return;
      } on PathAccessException catch (_) {
        if (i == 4) {
          return;
        }

        await Future.delayed(Duration(milliseconds: 100 * (i + 1)));
      } catch (_) {
        return;
      }
    }
  }

  static Future<void> clear() async {
    await instance.emptyCache();
  }

  static Future<Directory> cacheDirectory() {
    return IOFileSystem.createDirectory(key);
  }
}

/// 忽略源站 `Cache-Control` 的图片下载服务。
///
/// `flutter_cache_manager` 按响应头算有效期：源站发 `no-cache` 就是「每次都要
/// 重新下载」，发 `max-age=60` 就是一分钟后失效，重启 App 当然又全部重来。
/// 封面/头像没有这种实时性要求，这里统一按固定有效期缓存，主动更新交给
/// 「刷新缩略图」换缓存键。
class _StableHttpFileService extends FileService {
  _StableHttpFileService({http.Client? httpClient}) : _inner = HttpFileService(httpClient: httpClient);

  /// 与 cache_manager 的 stalePeriod 对齐，保证「还没过期就被清理」不会发生。
  static const Duration validity = Duration(days: 7);

  final HttpFileService _inner;

  @override
  Future<FileServiceResponse> get(String url, {Map<String, String>? headers}) async {
    final FileServiceResponse response = await _inner.get(url, headers: headers);
    return _StableResponse(response);
  }
}

class _StableResponse implements FileServiceResponse {
  _StableResponse(this._inner);

  final FileServiceResponse _inner;

  @override
  DateTime get validTill => DateTime.now().add(_StableHttpFileService.validity);

  @override
  Stream<List<int>> get content => _inner.content;

  @override
  int? get contentLength => _inner.contentLength;

  @override
  int get statusCode => _inner.statusCode;

  @override
  String? get eTag => _inner.eTag;

  @override
  String get fileExtension => _inner.fileExtension;
}
