import 'dart:async';

import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/areas/area_pic_mapper.dart';

/// 分区预览图的兜底封面解析。
///
/// 插件平台的分区目录经常不带封面（例如 Stripchat 的每个分组、标签都是
/// `icon: ""`），卡片只能拿「该分区第一个房间」的封面顶上，而这是一次真正的
/// 插件调用（JS + 网络），动辄几秒。
///
/// 分区网格用的是 `addAutomaticKeepAlives: false`，卡片滚出屏幕就会被回收，
/// 所以这项状态不能放在卡片里：
///  - 旧实现用 State 里的 `_coverRequested` 去重，卡片一被回收标志就清零，
///    滚回来立刻又发一次请求；
///  - 旧实现把 `if (!mounted) return;` 写在 `setAutoCover` 之前，快速滚动时
///    几乎每个请求都在卡片被回收之后才返回，结果被整条丢掉，于是每次滚回来
///    预览图都要重新加载一遍。
///
/// 这里把请求收拢成单例：结果缓存、并发去重、失败负缓存和并发上限都放在这
/// 一层，卡片只负责在结果到达后刷新自己。
class AreaCoverResolver {
  AreaCoverResolver({this.loader, this.maxConcurrent = 3, this.failureTtl = const Duration(minutes: 5)});

  /// 全局单例：分区网格里所有卡片共用同一份去重表与失败记录。
  static final AreaCoverResolver instance = AreaCoverResolver();

  /// 测试注入点：不传时走 `Sites.of(platform).liveSite.getCategoryRooms`。
  final Future<String?> Function(String platform, LiveArea area)? loader;

  /// 同时进行的插件请求上限。
  final int maxConcurrent;

  /// 失败分区的负缓存时长。
  final Duration failureTtl;

  final Map<String, Future<String?>> _inflight = <String, Future<String?>>{};
  final Map<String, DateTime> _failedAt = <String, DateTime>{};
  final List<Completer<void>> _queue = <Completer<void>>[];
  int _running = 0;

  /// 是否仍有请求在飞（测试用）。
  bool get hasPendingRequests => _inflight.isNotEmpty;

  /// 取该分区的兜底封面。
  ///
  /// 命中缓存直接返回；同一分区同时只会有一次插件请求；刚失败过的分区在
  /// 失败缓存有效期内直接返回空，避免滚动一次就重试一轮必定超时的请求。
  Future<String?> resolve(String platform, LiveArea area) {
    final String cached = AreaPicMapper.getAutoCover(platform, area.areaId) ?? '';
    if (cached.isNotEmpty) return Future<String?>.value(cached);

    final String key = _keyFor(platform, area);
    final Future<String?>? running = _inflight[key];
    if (running != null) return running;
    if (_recentlyFailed(key)) return Future<String?>.value();

    final Future<String?> request = _run(key, platform, area);
    _inflight[key] = request;
    return request;
  }

  /// 分区目录刷新后清空失败记录，让之前取不到封面的分区重新试一次。
  void clearFailures() => _failedAt.clear();

  /// 测试用：清空全部缓存与计数。
  @visibleForTesting
  void reset() {
    _inflight.clear();
    _failedAt.clear();
    _queue.clear();
    _running = 0;
  }

  Future<String?> _run(String key, String platform, LiveArea area) async {
    await _acquire();
    try {
      final String? cover = await (loader?.call(platform, area) ?? _loadFirstRoomCover(platform, area));
      if (cover == null || cover.isEmpty) {
        _markFailed(key);
        return null;
      }
      // 结果与卡片生命周期无关：卡片滚出屏幕被回收时也要把封面留下，
      // 否则滚回来又得重新请求一次插件。
      AreaPicMapper.setAutoCover(platform, area.areaId, cover);
      _failedAt.remove(key);
      return cover;
    } on Object {
      _markFailed(key);
      return null;
    } finally {
      _inflight.remove(key);
      _release();
    }
  }

  Future<String?> _loadFirstRoomCover(String platform, LiveArea area) async {
    final List<LiveRoom> rooms = await Sites.of(platform).liveSite.getCategoryRooms(area, page: 1, pageSize: 1);
    for (final LiveRoom room in rooms) {
      final String cover = room.cover ?? '';
      if (cover.isNotEmpty) return cover;
    }
    return null;
  }

  String _keyFor(String platform, LiveArea area) {
    final String? identity = area.identityKey;
    if (identity != null && identity.isNotEmpty) return identity;
    return '${platform.trim().toLowerCase()}:${area.areaType ?? ''}:${area.areaId ?? ''}';
  }

  bool _recentlyFailed(String key) {
    final DateTime? at = _failedAt[key];
    if (at == null) return false;
    return DateTime.now().difference(at) < failureTtl;
  }

  void _markFailed(String key) {
    _failedAt.remove(key);
    _failedAt[key] = DateTime.now();
    if (_failedAt.length <= 512) return;
    final DateTime deadline = DateTime.now().subtract(failureTtl);
    _failedAt.removeWhere((String _, DateTime at) => at.isBefore(deadline));
  }

  Future<void> _acquire() {
    if (_running < (maxConcurrent < 1 ? 1 : maxConcurrent)) {
      _running++;
      return Future<void>.value();
    }
    final Completer<void> waiter = Completer<void>();
    _queue.add(waiter);
    return waiter.future;
  }

  void _release() {
    if (_queue.isNotEmpty) {
      // 名额直接转交给排队者，_running 不变。
      _queue.removeAt(0).complete();
      return;
    }
    if (_running > 0) _running--;
  }
}