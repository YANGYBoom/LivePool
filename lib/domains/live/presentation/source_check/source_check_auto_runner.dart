import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/core/source_check/source_check_result_store.dart';
import 'package:livepool/core/utils/bounded_async_pool.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/areas/areas_controller.dart';
import 'package:livepool/domains/live/presentation/popular/popular_controller.dart';
import 'package:livepool/domains/live/presentation/source_check/source_check_controller.dart';
import 'package:livepool/domains/live/presentation/source_check/source_check_service.dart';
import 'package:livepool/get/get.dart';

/// 打开 App 后在后台静默跑一遍直播源检测。
///
/// - 首帧之后延迟启动，不阻塞启动、不弹任何界面；
/// - 每个平台只取一小批房间，并发低于手动检测，尽量不抢占用户正在用的网络；
/// - 结果一次性写入 [SourceCheckResultStore]，随后刷新当前热门 / 分区列表。
class SourceCheckAutoRunner {
  SourceCheckAutoRunner._();

  static final SourceCheckAutoRunner instance = SourceCheckAutoRunner._();

  /// 首帧之后再等一会，避开启动阶段的列表加载与收藏校验。
  static const Duration startupDelay = Duration(seconds: 6);

  static const int maxRoomsPerPlatform = 12;
  static const int maxRoomsTotal = 160;
  static const int maxConcurrent = 3;

  final SourceCheckService _service = SourceCheckService(
    maxRooms: maxRoomsPerPlatform,
    maxPagesPerArea: 1,
    maxConcurrent: maxConcurrent,
    roomTimeout: const Duration(seconds: 12),
    probeTimeout: const Duration(seconds: 8),
    // 高画质/主线路可能被平台风控拒绝，多试几个候选，避免误标「不可播放」。
    maxQualities: 3,
    maxUrlsPerQuality: 2,
    onDiagnostic: (String message) => debugPrint('[SourceCheck:auto] $message'),
  );

  Timer? _startTimer;
  bool _cancelRequested = false;

  /// 供界面展示的检测状态：正在进行、正在收集房间、已完成数 / 总数。
  final RxBool running = false.obs;
  final RxBool collecting = false.obs;
  final RxInt done = 0.obs;
  final RxInt total = 0.obs;

  bool get isRunning => running.value;

  /// 安排一次启动静默检测；重复调用只会安排一次。
  void schedule() {
    if (running.value || _startTimer != null) return;
    _startTimer = Timer(startupDelay, () {
      _startTimer = null;
      unawaited(run());
    });
  }

  /// 取消待启动或进行中的静默检测（手动检测开始时会调用）。
  void cancel() {
    _startTimer?.cancel();
    _startTimer = null;
    if (running.value) _cancelRequested = true;
  }

  Future<void> run() async {
    if (running.value) return;
    running.value = true;
    _cancelRequested = false;
    collecting.value = true;
    done.value = 0;
    total.value = 0;
    try {
      final List<Site> sites = _targets();
      if (sites.isEmpty) return;

      final List<SourceCheckTask> tasks = await _collect(sites);
      if (_cancelRequested || tasks.isEmpty) return;

      collecting.value = false;
      total.value = tasks.length;
      final List<SourceCheckRoomResult?> results = await boundedAsyncMap<SourceCheckTask, SourceCheckRoomResult>(
        tasks,
        maxConcurrent: maxConcurrent,
        shouldCancel: () => _cancelRequested,
        task: (SourceCheckTask task) async {
          final SourceCheckRoomResult result = await _service.checkRoom(task, shouldCancel: () => _cancelRequested);
          done.value = done.value + 1;
          return result;
        },
      );
      if (_cancelRequested) return;

      _publish(results.whereType<SourceCheckRoomResult>().toList(growable: false));
      await _refreshRoomLists();
    } on Object catch (error, stackTrace) {
      debugPrint('[SourceCheck:auto] 后台检测失败：$error\n$stackTrace');
    } finally {
      running.value = false;
      collecting.value = false;
      _cancelRequested = false;
    }
  }

  /// 用户在「平台显示」里开启的平台，与检测页的取法保持一致。
  List<Site> _targets() {
    final Map<String, Site> supported = <String, Site>{
      for (final Site site in Sites.supportSites) site.id.toLowerCase(): site,
    };
    final List<String> enabledIds = Get.isRegistered<FavoriteRoomController>()
        ? List<String>.from(FavoriteRoomController.to.hotAreasList)
        : supported.keys.toList(growable: false);
    final List<Site> result = <Site>[];
    final Set<String> seen = <String>{};
    for (final String raw in enabledIds) {
      final String id = raw.trim().toLowerCase();
      // IPTV 是本地播放列表，没有可枚举的直播间。
      if (id.isEmpty || id == Sites.allSite || id == Sites.iptvSite || !seen.add(id)) continue;
      final Site? site = supported[id];
      if (site != null) result.add(site);
    }
    return result;
  }

  Future<List<SourceCheckTask>> _collect(List<Site> sites) async {
    final List<SourceCheckTask> tasks = <SourceCheckTask>[];
    final Set<String> seen = <String>{};
    for (final Site site in sites) {
      if (_cancelRequested || tasks.length >= maxRoomsTotal) break;
      final List<LiveRoom> rooms;
      try {
        rooms = await _service.enumerate(site.liveSite, shouldCancel: () => _cancelRequested);
      } on Object catch (error) {
        debugPrint('[SourceCheck:auto] ${site.name} 枚举失败：$error');
        continue;
      }
      for (final LiveRoom room in rooms) {
        if (!seen.add(SourceCheckResultStore.keyForRoom(room))) continue;
        tasks.add(SourceCheckTask(platform: site.id, platformName: site.name, site: site.liveSite, room: room));
        if (tasks.length >= maxRoomsTotal) break;
      }
    }
    return tasks;
  }

  /// 一次性写入结果，只触发一次界面刷新，避免检测过程中列表反复重排。
  void _publish(List<SourceCheckRoomResult> results) {
    if (results.isEmpty) return;
    SourceCheckResultStore.instance.recordAll(<String, SourceCheckCategory>{
      for (final SourceCheckRoomResult result in results)
        SourceCheckResultStore.keyForRoom(result.room): sourceCheckCategoryOf(result),
    });
  }

  /// 检测完成后刷新直播间数据：只刷新当前可见的平台，不碰用户没打开的页面。
  Future<void> _refreshRoomLists() async {
    if (Get.isRegistered<PopularController>()) {
      try {
        await Get.find<PopularController>().refreshCurrentData();
      } on Object catch (error) {
        debugPrint('[SourceCheck:auto] 刷新热门列表失败：$error');
      }
    }
    if (Get.isRegistered<AreasController>()) {
      try {
        await Get.find<AreasController>().refreshCurrentData();
      } on Object catch (error) {
        debugPrint('[SourceCheck:auto] 刷新分区列表失败：$error');
      }
    }
  }
}
