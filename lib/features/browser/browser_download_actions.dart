import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:livepool/features/browser/browser_download_controller.dart';

typedef BrowserDownloadConfirmCallback = Future<bool> Function(String fileName, int contentLength);
typedef BrowserCookieLoader = Future<List<Cookie>> Function(Uri uri);

Future<List<Cookie>> _loadCookies(Uri uri) {
  return CookieManager.instance().getCookies(url: WebUri(uri.toString()));
}

/// Handles WebView download requests and long-press image downloads for the
/// browser page: filename resolution, cookie/user-agent headers and handing
/// the task to [BrowserDownloadController].
class BrowserDownloadActionController {
  BrowserDownloadActionController({
    required this.downloads,
    required this.fallbackUserAgent,
    BrowserCookieLoader? cookieLoader,
  }) : _cookieLoader = cookieLoader ?? _loadCookies;

  final BrowserDownloadController downloads;
  final String Function() fallbackUserAgent;
  final BrowserCookieLoader _cookieLoader;

  String resolveRequestFileName(DownloadStartRequest request) {
    return BrowserDownloadController.resolveFileName(
      suggested:
          request.suggestedFilename ??
          BrowserDownloadController.fileNameFromContentDisposition(request.contentDisposition),
      url: request.url.toString(),
      mimeType: request.mimeType,
    );
  }

  Future<bool> handleStartRequest(
    DownloadStartRequest request, {
    required BrowserDownloadConfirmCallback confirm,
  }) async {
    final url = request.url.toString();
    final name = resolveRequestFileName(request);
    final confirmed = await confirm(name, request.contentLength);
    if (!confirmed) return false;
    final headers = await buildHeaders(url, request.userAgent);
    await downloads.start(
      url: url,
      fileName: name,
      mimeType: request.mimeType,
      contentLength: request.contentLength,
      headers: headers,
    );
    return true;
  }

  Future<Map<String, String>> buildHeaders(String url, String? userAgent) async {
    final headers = <String, String>{
      'User-Agent': (userAgent?.trim().isNotEmpty ?? false) ? userAgent!.trim() : fallbackUserAgent(),
    };
    try {
      final cookies = await _cookieLoader(Uri.parse(url));
      final header = cookies
          .where((cookie) => cookie.name.isNotEmpty)
          .map((cookie) => '${cookie.name}=${cookie.value}')
          .join('; ');
      if (header.isNotEmpty) headers['Cookie'] = header;
    } catch (_) {
      // 取不到 Cookie 时仍按匿名请求下载。
    }
    return headers;
  }

  Future<bool> startImageDownload(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return false;
    final headers = await buildHeaders(url, null);
    final name = BrowserDownloadController.resolveFileName(url: url, mimeType: null);
    await downloads.start(url: url, fileName: name, headers: headers);
    return true;
  }
}
