import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:livepool/core/models/live_area.dart';
import 'package:livepool/core/models/live_category.dart';
import 'package:livepool/core/models/live_play_quality.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/core/network/http_client.dart';
import 'package:livepool/shared/platforms/live_site.dart';

/// 检测结果里「为什么不能播」的分类。
enum SourceCheckReason { none, offline, replay, banned, unknown, noQuality, noUrl, probeFailed, error, timeout }

/// 一个直播间的检测结果。
class SourceCheckRoomResult {
  const SourceCheckRoomResult({
    required this.room,
    required this.platformName,
    required this.status,
    required this.playable,
    required this.reason,
    this.qualityLabel = '',
    this.elapsed = Duration.zero,
  });

  final LiveRoom room;
  final String platformName;
  final LiveStatus status;
  final bool playable;
  final SourceCheckReason reason;
  final String qualityLabel;
  final Duration elapsed;
}

/// 枚举出的一个待检测任务（平台 + 房间）。
class SourceCheckTask {
  const SourceCheckTask({required this.platform, required this.platformName, required this.site, required this.room});

  final String platform;
  final String platformName;
  final LiveSite site;
  final LiveRoom room;
}

/// 平台目录接口失败：分类和推荐房间都拿不到任何房间。
///
/// 与「平台确实没有房间」区分开，避免把它们都显示成「未找到直播间」。
class SourceCheckEnumerationException implements Exception {
  const SourceCheckEnumerationException(this.platformName, this.cause);

  final String platformName;
  final Object cause;

  @override
  String toString() => '$platformName: $cause';
}

/// 直播源检测：枚举平台目录房间，逐个查直播状态并探测取流是否可拉通。
///
/// 只依赖 [LiveSite] 抽象，因此内置平台和 AngelLive 插件平台共用同一套逻辑。
class SourceCheckService {
  SourceCheckService({
    Dio? dio,
    this.maxPagesPerArea = 10,
    this.pageSize = 30,
    this.maxRooms = 300,
    this.maxConcurrent = 6,
    this.maxConsecutiveAreaFailures = 4,
    this.roomTimeout = const Duration(seconds: 8),
    this.probeTimeout = const Duration(seconds: 6),
    this.maxQualities = 3,
    this.maxUrlsPerQuality = 3,
    this.onDiagnostic,
  }) : _dio = dio ?? HttpClient.instance.dio;

  final Dio _dio;
  final int maxPagesPerArea;
  final int pageSize;
  final int maxRooms;
  final int maxConcurrent;

  /// 连续这么多个分类都取不到房间就放弃分类目录，改用推荐房间。
  final int maxConsecutiveAreaFailures;
  final Duration roomTimeout;
  final Duration probeTimeout;
  final int maxQualities;
  final int maxUrlsPerQuality;

  /// 诊断输出（平台枚举失败原因等）。默认打到调试日志，便于真机定位。
  final void Function(String message)? onDiagnostic;

  /// 枚举一个平台目录下的房间。
  ///
  /// 先按分类分页读取；单个分类失败不再中断整个平台。分类为空或连续失败时
  /// 退回推荐房间分页。按 roomId 去重，最多返回 [maxRooms] 个。
  ///
  /// 两个入口都拿不到房间且确实发生了错误时抛出
  /// [SourceCheckEnumerationException]，让调用方能把「接口失败」和
  /// 「平台没有房间」区分开。
  Future<List<LiveRoom>> enumerate(
    LiveSite site, {
    bool Function()? shouldCancel,
    void Function(int count)? onRoomsFound,
  }) async {
    final List<LiveRoom> rooms = <LiveRoom>[];
    final Set<String> seen = <String>{};
    Object? lastError;

    bool keepGoing() => shouldCancel?.call() != true;
    bool addRoom(LiveRoom room) {
      final String id = room.roomId?.trim() ?? '';
      if (id.isEmpty) return true;
      if (!seen.add(id)) return true;
      rooms.add(room);
      onRoomsFound?.call(rooms.length);
      return rooms.length < maxRooms;
    }

    bool addBatch(List<LiveRoom> batch) {
      for (final LiveRoom room in batch) {
        if (!addRoom(room)) return false;
      }
      return true;
    }

    final List<LiveArea> areas = <LiveArea>[];
    try {
      final List<LiveCategory> categories = await site.getCategores(1, pageSize).timeout(roomTimeout);
      for (final LiveCategory category in categories) {
        for (final LiveArea area in category.children) {
          if ((area.areaId ?? '').trim().isNotEmpty) areas.add(area);
        }
      }
    } on Object catch (error) {
      lastError = error;
      _diagnose('${site.name} 分类接口失败：$error');
    }

    final Set<String> seenAreas = <String>{};
    final List<LiveArea> uniqueAreas = <LiveArea>[];
    for (final LiveArea area in areas) {
      final String key = area.identityKey ?? '${area.areaId}';
      if (seenAreas.add(key)) uniqueAreas.add(area);
    }

    int consecutiveFailures = 0;
    for (final LiveArea area in uniqueAreas) {
      for (int page = 1; page <= maxPagesPerArea; page++) {
        if (!keepGoing()) return rooms;
        final List<LiveRoom> batch;
        try {
          batch = await site.getCategoryRooms(area, page: page, pageSize: pageSize).timeout(roomTimeout);
        } on Object catch (error) {
          // 一个分类被限流/超时不应该让整个平台变成「0 房间」。
          lastError = error;
          consecutiveFailures++;
          _diagnose('${site.name} 分类 ${area.areaName} 第 $page 页失败：$error');
          break;
        }
        consecutiveFailures = 0;
        if (batch.isEmpty) break;
        if (!addBatch(batch)) return rooms;
        if (batch.length < pageSize) break;
      }
      if (rooms.length >= maxRooms) return rooms;
      if (consecutiveFailures >= maxConsecutiveAreaFailures) {
        _diagnose('${site.name} 连续 $consecutiveFailures 个分类失败，改取推荐房间');
        break;
      }
    }

    if (rooms.isEmpty && keepGoing()) {
      for (int page = 1; page <= maxPagesPerArea; page++) {
        if (!keepGoing()) return rooms;
        final List<LiveRoom> batch;
        try {
          batch = await site.getRecommendRooms(page: page, pageSize: pageSize).timeout(roomTimeout);
        } on Object catch (error) {
          lastError ??= error;
          _diagnose('${site.name} 推荐房间第 $page 页失败：$error');
          break;
        }
        if (batch.isEmpty) break;
        if (!addBatch(batch)) return rooms;
        if (batch.length < pageSize) break;
      }
    }

    if (rooms.isEmpty && lastError != null) {
      throw SourceCheckEnumerationException(site.name, lastError);
    }
    return rooms;
  }

  void _diagnose(String message) {
    final void Function(String message)? handler = onDiagnostic;
    if (handler != null) {
      handler(message);
      return;
    }
    debugPrint('[SourceCheck] $message');
  }

  /// 检测单个房间：先查直播状态，直播中再验证取流能否拉通。
  Future<SourceCheckRoomResult> checkRoom(SourceCheckTask task, {bool Function()? shouldCancel}) async {
    final Stopwatch stopwatch = Stopwatch()..start();
    final String platformName = task.platformName;
    LiveRoom detail = task.room;
    LiveStatus status;
    try {
      detail = await _fetchRoomDetail(task);
      status = detail.effectiveLiveStatus;
    } on TimeoutException {
      return _result(task.room, platformName, LiveStatus.unknown, false, SourceCheckReason.timeout, stopwatch);
    } on Object {
      return _result(task.room, platformName, LiveStatus.unknown, false, SourceCheckReason.error, stopwatch);
    }

    if (status != LiveStatus.live) {
      final SourceCheckReason reason = switch (status) {
        LiveStatus.offline => SourceCheckReason.offline,
        LiveStatus.replay => SourceCheckReason.replay,
        LiveStatus.banned => SourceCheckReason.banned,
        _ => SourceCheckReason.unknown,
      };
      return _result(detail, platformName, status, false, reason, stopwatch);
    }

    List<LivePlayQuality> qualities;
    try {
      qualities = await task.site.getPlayQualites(liveroom: detail).timeout(roomTimeout);
    } on Object {
      return _result(detail, platformName, status, false, SourceCheckReason.noQuality, stopwatch);
    }
    if (qualities.isEmpty) {
      return _result(detail, platformName, status, false, SourceCheckReason.noQuality, stopwatch);
    }

    final List<LivePlayQuality> ordered = List<LivePlayQuality>.of(qualities)
      ..sort((LivePlayQuality a, LivePlayQuality b) => b.sort.compareTo(a.sort));

    // 高画质常被平台按登录状态/风控降级或直接拒绝，播放器会自动往下退。
    // 检测时按同样的思路逐个尝试，并在最后补一次最低画质兜底，
    // 避免「最高画质拉不通」被误判成整个直播间不可播放。
    final List<LivePlayQuality> attempts = <LivePlayQuality>[...ordered.take(maxQualities)];
    final LivePlayQuality lowest = ordered.last;
    if (!attempts.contains(lowest)) attempts.add(lowest);

    final Map<String, String> headers = detail.httpHeaders;
    bool sawUrl = false;
    for (final LivePlayQuality quality in attempts) {
      if (shouldCancel?.call() == true) {
        return _result(detail, platformName, status, false, SourceCheckReason.error, stopwatch);
      }
      List<String> urls;
      try {
        urls = await task.site.getPlayUrls(liveroom: detail, quality: quality).timeout(roomTimeout);
      } on Object {
        continue;
      }
      for (final String url in urls.where((String item) => item.trim().isNotEmpty).take(maxUrlsPerQuality)) {
        sawUrl = true;
        final bool playable = await _probeStream(url, headers);
        if (playable) {
          return _result(
            detail,
            platformName,
            status,
            true,
            SourceCheckReason.none,
            stopwatch,
            qualityLabel: quality.quality,
          );
        }
        if (shouldCancel?.call() == true) break;
      }
    }

    return _result(
      detail,
      platformName,
      status,
      false,
      sawUrl ? SourceCheckReason.probeFailed : SourceCheckReason.noUrl,
      stopwatch,
    );
  }

  /// 取房间完整详情（包含取流所需的媒体字段）。
  ///
  /// 不能走 `getRoomDetailForRefresh`：那是给卡片刷新用的轻量接口，部分平台
  /// （例如酷狗）会省略媒体信息，用它取画质会一律得到「无可用画质」。
  /// 只有完整详情失败时才退回轻量刷新，至少还能判断直播状态。
  Future<LiveRoom> _fetchRoomDetail(SourceCheckTask task) async {
    try {
      return await task.site.getRoomDetail(task.room).timeout(roomTimeout);
    } on TimeoutException {
      rethrow;
    } on Object catch (error) {
      final LiveSite site = task.site;
      if (site is LiveSiteRoomRefresher) {
        _diagnose('${task.platformName} ${task.room.roomId} 完整详情失败，改用轻量刷新：$error');
        return await (site as LiveSiteRoomRefresher).getRoomDetailForRefresh(task.room).timeout(roomTimeout);
      }
      rethrow;
    }
  }

  SourceCheckRoomResult _result(
    LiveRoom room,
    String platformName,
    LiveStatus status,
    bool playable,
    SourceCheckReason reason,
    Stopwatch stopwatch, {
    String qualityLabel = '',
  }) {
    return SourceCheckRoomResult(
      room: room,
      platformName: platformName,
      status: status,
      playable: playable,
      reason: reason,
      qualityLabel: qualityLabel,
      elapsed: stopwatch.elapsed,
    );
  }

  /// 浏览器 UA：部分 CDN 会拒绝 Dart 默认 UA 的首包请求，
  /// 播放器实际请求时也带着浏览器 UA，这里保持一致以免误判。
  static const String _probeUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/138.0.0.0 Safari/537.36';

  /// 用一次有界读取判断取流地址能否拉到数据。
  ///
  /// 直播流可能是无限长的 FLV/TS，所以读完第一块非空数据就立即取消，不把整个流
  /// 读完。能读到有效首包（FLV 魔数 / TS 同步字节 / MP4 ftyp / m3u8 头）或至少
  /// 非空视频数据即判定可拉通；返回 HTML 错误页才判定失败。
  ///
  /// 先带 `Range` 只取首包；个别 CDN 不支持 Range（返回 416/403），再不带
  /// `Range` 重试一次。两步都失败才算拉不通，避免把能播的直播间标成不可播放。
  Future<bool> _probeStream(String url, Map<String, String> headers) async {
    final Uri? uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    final Map<String, String> base = <String, String>{'user-agent': _probeUserAgent};
    headers.forEach((String key, String value) {
      final String lower = key.trim().toLowerCase();
      if (lower.isNotEmpty && value.trim().isNotEmpty) base[lower] = value;
    });

    if (await _probeOnce(url, base, range: 'bytes=0-4095', timeout: probeTimeout)) return true;
    return _probeOnce(url, base, range: null, timeout: probeTimeout * 2);
  }

  Future<bool> _probeOnce(
    String url,
    Map<String, String> headers, {
    required String? range,
    required Duration timeout,
  }) async {
    final CancelToken cancelToken = CancelToken();
    try {
      final Response<ResponseBody> response = await _dio.get<ResponseBody>(
        url,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.stream,
          headers: <String, String>{...headers, 'Range': ?range},
          followRedirects: true,
          receiveTimeout: timeout,
          sendTimeout: timeout,
          validateStatus: (int? code) => code != null && code >= 200 && code < 400,
        ),
      );
      final ResponseBody? body = response.data;
      if (body == null) return false;
      final Uint8List? bytes = await _firstNonEmptyChunk(body.stream, timeout);
      if (bytes == null || bytes.isEmpty) return false;
      return _looksLikePlayable(url, bytes);
    } on Object {
      return false;
    } finally {
      if (!cancelToken.isCancelled) cancelToken.cancel('probe complete');
    }
  }

  /// 读取第一个非空数据块；空的 keep-alive 块会被跳过。
  Future<Uint8List?> _firstNonEmptyChunk(Stream<Uint8List> stream, Duration timeout) async {
    final Completer<Uint8List?> completer = Completer<Uint8List?>();
    late final StreamSubscription<Uint8List> subscription;
    void finish(Uint8List? value) {
      if (!completer.isCompleted) completer.complete(value);
    }

    subscription = stream.listen(
      (Uint8List chunk) {
        if (chunk.isNotEmpty) finish(chunk);
      },
      onError: (Object _) => finish(null),
      onDone: () => finish(null),
      cancelOnError: true,
    );
    try {
      return await completer.future.timeout(timeout, onTimeout: () => null);
    } finally {
      await subscription.cancel();
    }
  }

  bool _looksLikePlayable(String url, Uint8List bytes) {
    final String lower = url.toLowerCase();
    final bool looksText = _isMostlyText(bytes);
    if (lower.contains('.m3u8') || looksText) {
      if (_containsAscii(bytes, '#EXTM3U')) return true;
      // 文本但不是 m3u8：很可能是错误页/HTML。
      if (_startsWithAscii(bytes, '<')) return false;
    }
    if (bytes.length >= 3 && bytes[0] == 0x46 && bytes[1] == 0x4C && bytes[2] == 0x56) return true; // FLV
    if (bytes[0] == 0x47) return true; // MPEG-TS sync byte
    if (bytes.length >= 8 && bytes[4] == 0x66 && bytes[5] == 0x74 && bytes[6] == 0x79 && bytes[7] == 0x70) {
      return true; // MP4 / fMP4 'ftyp'
    }
    if (looksText && _startsWithAscii(bytes, '<')) return false;
    return true;
  }

  bool _isMostlyText(Uint8List bytes) {
    final int limit = bytes.length < 64 ? bytes.length : 64;
    int printable = 0;
    for (int i = 0; i < limit; i++) {
      final int b = bytes[i];
      if (b == 0x09 || b == 0x0A || b == 0x0D || (b >= 0x20 && b < 0x7F)) {
        printable++;
      }
    }
    return limit > 0 && printable >= limit - 1;
  }

  bool _containsAscii(Uint8List bytes, String needle) {
    final List<int> target = needle.codeUnits;
    for (int i = 0; i + target.length <= bytes.length; i++) {
      bool matched = true;
      for (int j = 0; j < target.length; j++) {
        if (bytes[i + j] != target[j]) {
          matched = false;
          break;
        }
      }
      if (matched) return true;
    }
    return false;
  }

  bool _startsWithAscii(Uint8List bytes, String needle) {
    final List<int> target = needle.codeUnits;
    if (bytes.length < target.length) return false;
    for (int j = 0; j < target.length; j++) {
      if (bytes[j] != target[j]) return false;
    }
    return true;
  }
}
