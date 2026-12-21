import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/app_path_manager.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';

enum BrowserDownloadStatus { running, paused, completed, failed, canceled }

class BrowserDownloadTask {
  BrowserDownloadTask({
    required this.id,
    required this.url,
    required this.fileName,
    required this.filePath,
    required this.headers,
    this.mimeType,
    this.received = 0,
    this.total = -1,
    this.status = BrowserDownloadStatus.running,
    this.error,
  });

  final String id;
  final String url;
  final String fileName;
  final String filePath;
  final Map<String, String> headers;
  final String? mimeType;
  int received;
  int total;
  BrowserDownloadStatus status;
  String? error;

  /// 服务端没给总大小时返回 null，UI 用不确定进度条。
  double? get progress {
    if (total <= 0) return null;
    return (received / total).clamp(0.0, 1.0);
  }

  bool get isRunning => status == BrowserDownloadStatus.running;

  bool get isPaused => status == BrowserDownloadStatus.paused;

  bool get canOpenFile => status == BrowserDownloadStatus.completed;

  /// 进程重启后不再是 running：统一恢复成可续传的暂停态。
  factory BrowserDownloadTask.fromJson(Map<String, dynamic> json) {
    final status = switch (json['status'] as String?) {
      'paused' => BrowserDownloadStatus.paused,
      'completed' => BrowserDownloadStatus.completed,
      'failed' => BrowserDownloadStatus.failed,
      'canceled' => BrowserDownloadStatus.canceled,
      _ => BrowserDownloadStatus.paused,
    };
    return BrowserDownloadTask(
      id: json['id'] as String? ?? '',
      url: json['url'] as String? ?? '',
      fileName: json['fileName'] as String? ?? '',
      filePath: json['filePath'] as String? ?? '',
      headers: (json['headers'] as Map?)?.map((key, value) => MapEntry('$key', '$value')) ?? const {},
      mimeType: json['mimeType'] as String?,
      received: json['received'] as int? ?? 0,
      total: json['total'] as int? ?? -1,
      status: status,
      error: json['error'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'url': url,
    'fileName': fileName,
    'filePath': filePath,
    if (headers.isNotEmpty) 'headers': headers,
    if (mimeType != null) 'mimeType': mimeType,
    'received': received,
    'total': total,
    'status': status.name,
    if (error != null) 'error': error,
  };
}

/// 站点内网页下载：拦截 WebView 的下载请求，落到应用下载目录。
///
/// 任务会持久化到本地：应用重启后未完成的任务恢复成暂停态，可以接着续传。
class BrowserDownloadController extends GetxController {
  final RxList<BrowserDownloadTask> tasks = <BrowserDownloadTask>[].obs;

  final Dio _dio = Dio();
  final Map<String, CancelToken> _tokens = {};
  int _sequence = 0;

  static const String _storageKey = 'browserDownloadsV1';

  /// 正在下载或已暂停的任务数，用于首页入口角标。
  int get activeCount => tasks.where((task) => task.isRunning || task.isPaused).length;

  @override
  void onInit() {
    super.onInit();
    unawaited(_restore());
  }

  Future<BrowserDownloadTask> start({
    required String url,
    String? fileName,
    String? mimeType,
    int contentLength = -1,
    Map<String, String> headers = const {},
  }) async {
    final dir = await AppPathManager().downloadDir;
    final resolvedName = resolveFileName(suggested: fileName, url: url, mimeType: mimeType);
    final task = BrowserDownloadTask(
      id: '${DateTime.now().microsecondsSinceEpoch}-${_sequence++}',
      url: url,
      fileName: resolvedName,
      filePath: uniqueFilePath(dir.path, resolvedName),
      headers: Map<String, String>.from(headers),
      mimeType: mimeType,
      total: contentLength,
    );
    tasks.insert(0, task);
    _persist();
    unawaited(_run(task));
    return task;
  }

  /// 暂停：保留已下载的部分，下次从断点续传。
  void pause(BrowserDownloadTask task) {
    if (!task.isRunning) return;
    task.status = BrowserDownloadStatus.paused;
    _tokens[task.id]?.cancel();
    tasks.refresh();
    _persist();
  }

  /// 续传：带 Range 头从当前进度继续；服务端不支持时自动从头开始。
  void resume(BrowserDownloadTask task) {
    if (task.status == BrowserDownloadStatus.running || task.status == BrowserDownloadStatus.completed) return;
    task.status = BrowserDownloadStatus.running;
    task.error = null;
    tasks.refresh();
    _persist();
    unawaited(_run(task));
  }

  /// 失败/取消后的重试与续传是同一个动作，统一走 [resume]。
  void retry(BrowserDownloadTask task) {
    if (task.status != BrowserDownloadStatus.failed && task.status != BrowserDownloadStatus.canceled) return;
    if (!File(task.filePath).existsSync()) task.received = 0;
    resume(task);
  }

  void cancel(BrowserDownloadTask task) {
    if (!task.isRunning) return;
    _tokens[task.id]?.cancel();
    task.status = BrowserDownloadStatus.canceled;
    tasks.refresh();
    _persist();
  }

  Future<void> deleteTask(BrowserDownloadTask task) async {
    if (task.isRunning) {
      task.status = BrowserDownloadStatus.canceled;
      _tokens[task.id]?.cancel();
    }
    await _deleteQuietly(task.filePath);
    tasks.remove(task);
    _persist();
  }

  Future<void> _run(BrowserDownloadTask task) async {
    final token = CancelToken();
    _tokens[task.id] = token;
    final file = File(task.filePath);
    final existed = await file.exists();
    final receivedBefore = existed ? await file.length() : 0;
    final resumed = receivedBefore > 0;
    task.received = resumed ? receivedBefore : 0;
    try {
      final response = await _dio.get<ResponseBody>(
        task.url,
        cancelToken: token,
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: true,
          headers: {
            ...task.headers,
            if (resumed) 'range': 'bytes=$receivedBefore-',
          },
          validateStatus: (status) => status != null && status >= 200 && status < 400,
        ),
      );
      final body = response.data;
      if (body == null) throw StateError('empty response body');
      final statusCode = response.statusCode ?? 200;
      // 只有服务端明确返回 206 时才在已有文件后面追加。
      final append = resumed && statusCode == 206;
      if (!append) task.received = 0;
      final contentLength = body.contentLength;
      if (contentLength > 0) task.total = task.received + contentLength;
      if (!await file.parent.exists()) await file.parent.create(recursive: true);
      final sink = file.openWrite(mode: append ? FileMode.append : FileMode.writeOnly);
      try {
        await for (final chunk in body.stream) {
          sink.add(chunk);
          task.received += chunk.length;
          tasks.refresh();
        }
      } finally {
        await sink.flush();
        await sink.close();
      }
      if (task.status == BrowserDownloadStatus.running) {
        task.status = BrowserDownloadStatus.completed;
        if (task.total <= 0) task.total = task.received;
      }
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) {
        // 暂停保留已下载内容；取消则把半成品删掉。
        if (task.status != BrowserDownloadStatus.paused) {
          task.status = BrowserDownloadStatus.canceled;
          await _deleteQuietly(task.filePath);
        }
      } else {
        task.status = BrowserDownloadStatus.failed;
        task.error = error.message ?? error.type.name;
      }
    } catch (error) {
      task.status = BrowserDownloadStatus.failed;
      task.error = error.toString();
    } finally {
      _tokens.remove(task.id);
      tasks.refresh();
      _persist();
    }
  }

  /// 恢复上次未完成的任务：状态统一改为暂停，进度以磁盘文件大小为准。
  Future<void> _restore() async {
    final raw = HivePrefUtil.getString(_storageKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final restored = (decoded['list'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => BrowserDownloadTask.fromJson(Map<String, dynamic>.from(item)))
          .where((task) => task.url.isNotEmpty && task.filePath.isNotEmpty)
          .toList();
      for (final task in restored) {
        if (task.status == BrowserDownloadStatus.completed) continue;
        final file = File(task.filePath);
        task.received = await file.exists() ? await file.length() : 0;
        task.status = BrowserDownloadStatus.paused;
      }
      final existing = tasks.map((task) => task.id).toSet();
      tasks.addAll(restored.where((task) => !existing.contains(task.id)));
    } catch (error) {
      debugPrint('[BrowserDownloadController] Failed to restore tasks: $error');
    }
  }

  void _persist() {
    try {
      unawaited(
        HivePrefUtil.setString(
          _storageKey,
          jsonEncode({'list': tasks.map((task) => task.toJson()).toList()}),
        ),
      );
    } catch (_) {
      // 持久化失败不影响当前下载。
    }
  }

  static Future<void> _deleteQuietly(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {
      // 删除失败不影响任务状态展示。
    }
  }

  static final RegExp _fileNameStarPattern = RegExp(r"filename\*\s*=\s*([^;]+)", caseSensitive: false);
  static final RegExp _fileNamePattern = RegExp(r'filename\s*=\s*("([^"]*)"|[^;]+)', caseSensitive: false);

  /// 汇总服务端与 URL 给出的文件名，并做非法字符清理。
  static String resolveFileName({String? suggested, required String url, String? mimeType}) {
    var name = (suggested ?? '').trim();
    if (name.isEmpty) name = _nameFromUrl(url);
    name = _sanitize(name);
    if (name.isEmpty) name = 'download';
    if (p.extension(name).isEmpty) {
      final extension = _extensionForMime(mimeType);
      if (extension.isNotEmpty) name = '$name$extension';
    }
    return name;
  }

  /// 从 Content-Disposition 头里取文件名，兼容 filename* 与普通 filename。
  static String fileNameFromContentDisposition(String? header) {
    final value = header?.trim() ?? '';
    if (value.isEmpty) return '';
    final star = _fileNameStarPattern.firstMatch(value)?.group(1)?.trim() ?? '';
    if (star.isNotEmpty) {
      final decoded = _decodeStarValue(star);
      if (decoded.isNotEmpty) return _sanitize(decoded);
    }
    final match = _fileNamePattern.firstMatch(value);
    final quoted = match?.group(2);
    final raw = (quoted ?? match?.group(1) ?? '').trim();
    return _sanitize(raw.replaceAll('"', ''));
  }

  static String _decodeStarValue(String value) {
    var encoded = value;
    final marker = encoded.indexOf("''");
    if (marker >= 0) encoded = encoded.substring(marker + 2);
    try {
      return Uri.decodeComponent(encoded);
    } catch (_) {
      return encoded;
    }
  }

  static String _nameFromUrl(String url) {
    try {
      final uri = Uri.parse(url);
      if (uri.pathSegments.isEmpty) return '';
      final last = uri.pathSegments.last;
      // pathSegments 一般已经解码；含裸 % 时再解一次会抛错，直接退回原值。
      try {
        return Uri.decodeComponent(last);
      } catch (_) {
        return last;
      }
    } catch (_) {
      return '';
    }
  }

  static String _sanitize(String value) {
    var name = value.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_').trim();
    while (name.startsWith('.')) {
      name = name.substring(1);
    }
    if (name.length > 120) {
      final extension = p.extension(name);
      final head = name.substring(0, 120 - extension.length);
      name = '$head$extension';
    }
    return name;
  }

  static String _extensionForMime(String? mimeType) {
    final type = (mimeType ?? '').split(';').first.trim().toLowerCase();
    return switch (type) {
      'video/mp4' => '.mp4',
      'video/webm' => '.webm',
      'video/quicktime' => '.mov',
      'audio/mpeg' => '.mp3',
      'audio/mp4' => '.m4a',
      'image/jpeg' => '.jpg',
      'image/png' => '.png',
      'image/gif' => '.gif',
      'image/webp' => '.webp',
      'application/pdf' => '.pdf',
      'application/zip' => '.zip',
      'application/vnd.apple.mpegurl' => '.m3u8',
      'application/x-mpegurl' => '.m3u8',
      'text/plain' => '.txt',
      _ => '',
    };
  }

  /// 同名文件追加序号，避免下载覆盖已有文件。
  static String uniqueFilePath(String directory, String fileName) {
    final base = p.basenameWithoutExtension(fileName);
    final extension = p.extension(fileName);
    var candidate = p.join(directory, fileName);
    var index = 1;
    while (File(candidate).existsSync() && index < 100) {
      candidate = p.join(directory, '$base ($index)$extension');
      index++;
    }
    return candidate;
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    const units = ['KB', 'MB', 'GB', 'TB'];
    var value = bytes / 1024;
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(value >= 100 ? 0 : 1)} ${units[unit]}';
  }

  @override
  void onClose() {
    for (final token in _tokens.values) {
      token.cancel();
    }
    _tokens.clear();
    _persist();
    super.onClose();
  }
}
