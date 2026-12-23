import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/features/browser/browser_download_actions.dart';
import 'package:livepool/features/browser/browser_download_controller.dart';

void main() {
  group('下载任务持久化', () {
    test('JSON 往返保留进度，重启后按暂停态恢复', () {
      final task = BrowserDownloadTask(
        id: '1',
        url: 'https://example.com/a.mp4',
        fileName: 'a.mp4',
        filePath: '/tmp/a.mp4',
        headers: const {'referer': 'https://example.com'},
        total: 100,
        received: 40,
      );

      final restored = BrowserDownloadTask.fromJson(task.toJson());

      expect(restored.received, 40);
      expect(restored.total, 100);
      expect(restored.status, BrowserDownloadStatus.paused);
      expect(restored.headers['referer'], 'https://example.com');
    });

    test('已完成的任务保持完成态', () {
      final task = BrowserDownloadTask(
        id: '2',
        url: 'https://example.com/b.mp4',
        fileName: 'b.mp4',
        filePath: '/tmp/b.mp4',
        headers: const {},
        status: BrowserDownloadStatus.completed,
      );

      expect(BrowserDownloadTask.fromJson(task.toJson()).status, BrowserDownloadStatus.completed);
    });
  });

  group('下载文件名', () {
    test('优先使用服务端给出的文件名并清掉非法字符', () {
      final name = BrowserDownloadController.resolveFileName(
        suggested: 'a/b:c*?.mp4',
        url: 'https://example.com/video',
        mimeType: null,
      );

      expect(name, 'a_b_c__.mp4');
    });

    test('没有建议文件名时从 URL 推断并解码', () {
      final name = BrowserDownloadController.resolveFileName(
        url: 'https://example.com/files/%E6%B5%8B%E8%AF%95%20video.mp4?token=1',
        mimeType: null,
      );

      expect(name, '测试 video.mp4');
    });

    test('没有扩展名时按 MIME 补全', () {
      final name = BrowserDownloadController.resolveFileName(
        suggested: 'clip',
        url: 'https://example.com/play',
        mimeType: 'video/mp4',
      );

      expect(name, 'clip.mp4');
    });

    test('取不到文件名时退回 download', () {
      final name = BrowserDownloadController.resolveFileName(url: 'https://example.com/', mimeType: null);

      expect(name, 'download');
    });

    test('解析 Content-Disposition 的 filename*', () {
      final name = BrowserDownloadController.fileNameFromContentDisposition(
        "attachment; filename*=UTF-8''%E6%B5%8B%E8%AF%95.mp4",
      );

      expect(name, '测试.mp4');
    });

    test('解析 Content-Disposition 的普通 filename', () {
      final name = BrowserDownloadController.fileNameFromContentDisposition('attachment; filename="report final.pdf"');

      expect(name, 'report final.pdf');
    });
  });

  test('文件大小格式化', () {
    expect(BrowserDownloadController.formatBytes(0), '');
    expect(BrowserDownloadController.formatBytes(512), '512 B');
    expect(BrowserDownloadController.formatBytes(1024), '1.0 KB');
    expect(BrowserDownloadController.formatBytes(1536 * 1024), '1.5 MB');
  });

  group('下载请求动作控制器', () {
    test('缺省 UA 回退当前运行时 UA，并拼接有效 Cookie', () async {
      final actions = BrowserDownloadActionController(
        downloads: BrowserDownloadController(),
        fallbackUserAgent: () => 'LivePool Desktop UA',
        cookieLoader: (uri) async => [
          Cookie(name: 'sid', value: 'abc'),
          Cookie(name: '', value: 'ignored'),
          Cookie(name: 'theme', value: 'dark'),
        ],
      );

      final headers = await actions.buildHeaders('https://example.com/file', null);

      expect(headers['User-Agent'], 'LivePool Desktop UA');
      expect(headers['Cookie'], 'sid=abc; theme=dark');
    });

    test('请求自带 UA 优先；取 Cookie 失败仍保留匿名请求头', () async {
      final actions = BrowserDownloadActionController(
        downloads: BrowserDownloadController(),
        fallbackUserAgent: () => 'fallback',
        cookieLoader: (uri) async => throw StateError('cookie channel unavailable'),
      );

      final headers = await actions.buildHeaders('https://example.com/file', '  Custom UA  ');

      expect(headers['User-Agent'], 'Custom UA');
      expect(headers.containsKey('Cookie'), isFalse);
    });

    test('非 http(s) 图片地址不启动下载', () async {
      final actions = BrowserDownloadActionController(
        downloads: BrowserDownloadController(),
        fallbackUserAgent: () => 'fallback',
        cookieLoader: (uri) async => const <Cookie>[],
      );

      expect(await actions.startImageDownload('data:image/png;base64,AAAA'), isFalse);
      expect(await actions.startImageDownload('not a url'), isFalse);
    });
  });
}
