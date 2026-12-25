import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_artwork_view.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_override_store.dart';
import 'package:livepool/domains/live/presentation/areas/area_pic_mapper.dart';

/// 校验平台返回的板块封面是否真的能加载。
///
/// 插件平台（尤其 AngelLive）经常给出失效、空图或防盗链的封面地址，表现为
/// 分类页出现一堆坏图。切到某个平台时统一探测一次，坏图换成精选映射里
/// 语义相同/相近的封面；映射里也没有就清空，交给卡片的「直播间封面 →
/// 首字」兜底。
///
/// “坏”包含三类：请求失败/非 200、返回的不是图片、能下载但文件过小
/// 或解码后尺寸过小（占位图、错误页截图、截断文件）。
class AreaCoverValidator {
  static const Duration _probeTimeout = Duration(seconds: 5);

  /// 小于这个字节数基本不可能是正常封面。
  static const int _minBytes = 512;

  /// 超过这个大小不像板块封面，直接判坏，避免整包下载。
  static const int _maxBytes = 4 * 1024 * 1024;

  /// 解码后的最小边长，低于此值算“尺寸过小”。
  static const int _minDimension = 64;

  /// url -> 是否可用。同一地址只探测一次，切平台来回切换不重复请求。
  static final Map<String, bool> _urlResults = {};

  /// 就地修复 [areas] 的封面，返回是否发生过替换。
  static Future<bool> sanitize(List<LiveArea> areas) async {
    final Map<String, List<LiveArea>> byUrl = {};
    for (final area in areas) {
      // 平台开启了一键替换且能匹配到精选封面时，卡片直接画合集图，
      // 平台原图不会再出现，没必要再为它发探测请求。
      if (AreaCoverOverrideStore.instance.prefersCurated(area.platform) &&
          AreaPicMapper.matchCurated(area.areaName).isNotEmpty) {
        continue;
      }
      final String url = (area.areaPic ?? '').trim();
      if (url.isEmpty || isBuiltinAreaCover(url)) continue;
      byUrl.putIfAbsent(url, () => []).add(area);
    }
    if (byUrl.isEmpty) return false;

    final List<String> pending = byUrl.keys.where((url) => !_urlResults.containsKey(url)).toList();
    if (pending.isNotEmpty) {
      // 板块多的平台（如 B 站）一次要探几十张图，限制并发避免冲垮网络。
      await boundedAsyncMap<String, bool>(pending, maxConcurrent: 6, task: _probeAndCache);
    }

    bool changed = false;
    for (final MapEntry<String, List<LiveArea>> entry in byUrl.entries) {
      if (_urlResults[entry.key] != false) continue;
      for (final LiveArea area in entry.value) {
        area.areaPic = AreaPicMapper.matchCurated(area.areaName);
        changed = true;
      }
    }
    return changed;
  }

  static Future<bool> _probeAndCache(String url) async {
    final bool ok = await _probe(url);
    _urlResults[url] = ok;
    return ok;
  }

  /// 探测一张封面：按 [networkImageCandidates] 的顺序试，任意一个能出图就算好。
  ///
  /// 插件自建图片代理下线时（小雅 xiaoya 的 Worker 就是这样），死代理已经被
  /// 排到候选之外，这里只会探原图，不会为每张封面白等一次 5 秒超时。
  static Future<bool> _probe(String url) async {
    final List<String> candidates = networkImageCandidates(url);
    for (final String candidate in candidates) {
      if (await _probeSingle(candidate)) return true;
    }
    return false;
  }

  static Future<bool> _probeSingle(String url) async {
    final String normalized = normalizeNetworkImageUrl(url);
    final Uri? uri = Uri.tryParse(normalized);
    if (uri == null || normalized.isEmpty) return false;

    final HttpClient client = HttpClient()..connectionTimeout = _probeTimeout;
    try {
      final HttpClientRequest request = await client.getUrl(uri);
      networkImageHeaders(normalized)?.forEach((key, value) => request.headers.set(key, value));
      final HttpClientResponse response = await request.close().timeout(_probeTimeout);
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>().catchError((_) {});
        return false;
      }
      final String mime = response.headers.contentType?.mimeType ?? '';
      if (mime.isNotEmpty && !mime.startsWith('image')) {
        await response.drain<void>().catchError((_) {});
        return false;
      }

      // 完整下载再解码，才能识别“能下载但过小/损坏”的图。
      final BytesBuilder builder = BytesBuilder(copy: false);
      await for (final List<int> chunk in response.timeout(_probeTimeout)) {
        builder.add(chunk);
        if (builder.length > _maxBytes) return false;
      }
      final Uint8List bytes = builder.takeBytes();
      if (bytes.length < _minBytes) return false;
      return await _isDecodableAndLargeEnough(bytes);
    } on Object {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  static Future<bool> _isDecodableAndLargeEnough(Uint8List bytes) async {
    ui.Codec? codec;
    try {
      codec = await ui.instantiateImageCodec(bytes);
      final ui.FrameInfo frame = await codec.getNextFrame();
      final bool ok = frame.image.width >= _minDimension && frame.image.height >= _minDimension;
      frame.image.dispose();
      return ok;
    } on Object {
      // 解码失败：文件损坏或根本不是图片。
      return false;
    } finally {
      codec?.dispose();
    }
  }
}
