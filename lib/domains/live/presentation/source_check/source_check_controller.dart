import 'package:livepool/core/index.dart';
import 'package:livepool/core/source_check/source_check_result_store.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/source_check/source_check_auto_runner.dart';
import 'package:livepool/domains/live/presentation/source_check/source_check_service.dart';

/// 「直播源检测」控制器。
///
/// 支持两种范围：
/// - `platform`：检测某个平台目录（内置或单个 AngelLive 插件平台）；
/// - `angel`：检测全部已安装的 AngelLive 插件平台（多插件订阅源）。
///
/// 每个房间先查直播状态，直播中再验证取流能否拉通，最后按可播放/不可播放分组。
class SourceCheckController extends GetxController {
  SourceCheckController({SourceCheckService? service, List<Site> Function()? sitesProvider})
    : _service = service ?? SourceCheckService(),
      _sitesProvider = sitesProvider ?? (() => Sites.supportSites);

  final SourceCheckService _service;
  final List<Site> Function() _sitesProvider;

  static const String scopePlatform = 'platform';
  static const String scopeAngel = 'angel';

  /// 平台目录范围的「全部已开启平台」选项。
  static const String allPlatformsId = '__all__';

  final RxString scope = scopePlatform.obs;
  final RxnString selectedPlatformId = RxnString();
  final RxBool running = false.obs;
  final RxString phase = ''.obs;
  final RxInt done = 0.obs;
  final RxInt total = 0.obs;
  final RxList<SourceCheckRoomResult> playable = <SourceCheckRoomResult>[].obs;
  final RxList<SourceCheckRoomResult> unplayable = <SourceCheckRoomResult>[].obs;
  final RxList<Site> sites = <Site>[].obs;

  bool _cancelRequested = false;

  @override
  void onInit() {
    super.onInit();
    sites.assignAll(_enabledSites());
    // 默认一次性检测全部已开启平台。
    selectedPlatformId.value = allPlatformsId;
  }

  /// 只保留用户在「平台显示」里开启的平台（内置 + 已启用的 AngelLive 插件）。
  ///
  /// `FavoriteRoomController.hotAreasList` 就是「平台显示」页维护的开启集合；
  /// 再与当前可用站点（`Sites.supportSites`，已排除停用插件）求交集。
  List<Site> _enabledSites() {
    final Map<String, Site> supported = <String, Site>{
      for (final Site site in _sitesProvider()) site.id.toLowerCase(): site,
    };
    final List<String> enabledIds = Get.isRegistered<FavoriteRoomController>()
        ? List<String>.from(FavoriteRoomController.to.hotAreasList)
        : supported.keys.toList();
    final List<Site> result = <Site>[];
    final Set<String> seen = <String>{};
    for (final String raw in enabledIds) {
      final String id = raw.trim().toLowerCase();
      if (id.isEmpty || id == Sites.allSite || !seen.add(id)) continue;
      final Site? site = supported[id];
      if (site != null) result.add(site);
    }
    return result;
  }

  List<Site> get builtinSites =>
      sites.where((Site site) => !site.id.toLowerCase().startsWith('angel_')).toList(growable: false);

  List<Site> get angelSites =>
      sites.where((Site site) => site.id.toLowerCase().startsWith('angel_')).toList(growable: false);

  Site? get selectedPlatform {
    final String? id = selectedPlatformId.value;
    if (id == null) return null;
    for (final Site site in sites) {
      if (site.id == id) return site;
    }
    return null;
  }

  void setScope(String value) {
    if (!running.value) scope.value = value;
  }

  void selectPlatform(String? id) {
    if (!running.value) selectedPlatformId.value = id;
  }

  void cancel() {
    if (!running.value) return;
    _cancelRequested = true;
    phase.value = i18n('source_check_cancelling');
  }

  Future<void> start() async {
    if (running.value) return;
    // 手动检测优先：让启动时的静默检测让出网络，避免两边重复检测。
    SourceCheckAutoRunner.instance.cancel();
    _cancelRequested = false;
    playable.clear();
    unplayable.clear();
    done.value = 0;
    total.value = 0;
    running.value = true;
    try {
      final List<Site> targets = _targets();
      if (targets.isEmpty) {
        phase.value = i18n('source_check_no_target');
        return;
      }

      phase.value = i18n('source_check_enumerating');
      final List<SourceCheckTask> tasks = <SourceCheckTask>[];
      final List<String> failures = <String>[];
      for (final Site site in targets) {
        if (_cancelRequested) break;
        try {
          final List<LiveRoom> rooms = await _service.enumerate(
            site.liveSite,
            shouldCancel: () => _cancelRequested,
            onRoomsFound: (int count) {
              phase.value = '${i18n('source_check_enumerating')} ($count)';
            },
          );
          for (final LiveRoom room in rooms) {
            tasks.add(SourceCheckTask(platform: site.id, platformName: site.name, site: site.liveSite, room: room));
          }
        } on Object catch (error) {
          // 单个平台目录失败不影响其它平台，但要在结果里说明原因。
          failures.add('${site.name}: $error');
        }
      }
      if (_cancelRequested) {
        phase.value = i18n('source_check_cancelled');
        return;
      }

      total.value = tasks.length;
      if (tasks.isEmpty) {
        phase.value = failures.isEmpty
            ? i18n('source_check_empty')
            : '${i18n('source_check_enumerate_failed')} ${_summarizeFailures(failures)}';
        return;
      }
      phase.value = i18n('source_check_checking');
      final List<SourceCheckRoomResult?> results = await boundedAsyncMap<SourceCheckTask, SourceCheckRoomResult>(
        tasks,
        maxConcurrent: _service.maxConcurrent,
        shouldCancel: () => _cancelRequested,
        task: (SourceCheckTask task) async {
          final SourceCheckRoomResult result = await _service.checkRoom(task, shouldCancel: () => _cancelRequested);
          done.value = done.value + 1;
          return result;
        },
      );
      if (_cancelRequested) {
        phase.value = i18n('source_check_cancelled');
        return;
      }

      final List<SourceCheckRoomResult> resolved = results.whereType<SourceCheckRoomResult>().toList();
      final List<SourceCheckRoomResult> ok = resolved.where((SourceCheckRoomResult r) => r.playable).toList()
        ..sort(_compareResult);
      final List<SourceCheckRoomResult> bad = resolved.where((SourceCheckRoomResult r) => !r.playable).toList()
        ..sort(_compareResult);
      playable.assignAll(ok);
      unplayable.assignAll(bad);
      _publishResults(resolved);
      // 有平台目录失败时把原因留在结果行，方便定位「0 房间」。
      phase.value = failures.isEmpty
          ? i18n('source_check_done')
          : '${i18n('source_check_done')} · ${i18n('source_check_enumerate_failed')} ${_summarizeFailures(failures)}';
    } on Object catch (error) {
      phase.value = '$error';
    } finally {
      running.value = false;
    }
  }

  /// 枚举失败摘要：最多列出 3 个平台，避免长错误把状态行撑爆。
  String _summarizeFailures(List<String> failures) {
    const int head = 3;
    final String joined = failures.take(head).join(' · ');
    return failures.length <= head ? joined : '$joined …(+${failures.length - head})';
  }

  List<Site> _targets() {
    if (scope.value == scopeAngel) {
      return angelSites;
    }
    if (selectedPlatformId.value == allPlatformsId) {
      return sites;
    }
    final Site? selected = selectedPlatform;
    return selected == null ? const <Site>[] : <Site>[selected];
  }

  /// 把检测结果写入跨页面共用的结果表，供首页、分区、关注分类展示。
  void _publishResults(List<SourceCheckRoomResult> results) {
    final Map<String, SourceCheckCategory> categories = <String, SourceCheckCategory>{
      for (final SourceCheckRoomResult result in results)
        SourceCheckResultStore.keyFor(platform: result.room.platform, roomId: result.room.roomId):
            sourceCheckCategoryOf(result),
    };
    SourceCheckResultStore.instance.recordAll(categories);
  }

  int _compareResult(SourceCheckRoomResult a, SourceCheckRoomResult b) {
    final int byPlatform = a.platformName.toLowerCase().compareTo(b.platformName.toLowerCase());
    if (byPlatform != 0) return byPlatform;
    return _displayName(a.room).toLowerCase().compareTo(_displayName(b.room).toLowerCase());
  }

  String displayNameFor(LiveRoom room) => _displayName(room);

  String _displayName(LiveRoom room) {
    final String nick = room.nick?.trim() ?? '';
    if (nick.isNotEmpty) return nick;
    final String title = room.title?.trim() ?? '';
    if (title.isNotEmpty) return title;
    return room.roomId?.trim() ?? '';
  }
}

/// 把单房间检测结论折算成跨页面共用的分类。
///
/// 「未开播」只对应平台明确返回的离线状态；回放、封禁、取流失败都归到
/// 「不可播放」；请求异常或超时归到「错误」；平台未给出有效状态则是「未知」。
SourceCheckCategory sourceCheckCategoryOf(SourceCheckRoomResult result) {
  if (result.playable) return SourceCheckCategory.playable;
  return switch (result.reason) {
    SourceCheckReason.offline => SourceCheckCategory.offline,
    SourceCheckReason.replay ||
    SourceCheckReason.banned ||
    SourceCheckReason.noQuality ||
    SourceCheckReason.noUrl ||
    SourceCheckReason.probeFailed => SourceCheckCategory.unplayable,
    SourceCheckReason.error || SourceCheckReason.timeout => SourceCheckCategory.error,
    SourceCheckReason.none || SourceCheckReason.unknown => SourceCheckCategory.unknown,
  };
}
