import 'dart:io';
import 'dart:async';
import 'dart:developer';

import 'danmaku_manager.dart';
import 'iptv_programme_policy.dart';
import 'split_region.dart';

import 'package:livepool/core/perf/trace_log.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/platform_utils.dart' as pure_platform;
import 'package:media_core/media_core.dart';
import 'package:battery_plus/battery_plus.dart';
import 'package:flame_barrage/flame_barrage.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:volume_controller/volume_controller.dart';
import 'package:media_core_avplayer/media_core_avplayer.dart';
import 'package:livepool/core/player/core/playback_source.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/iptv/data/local/db_service.dart';
import 'package:livepool/domains/live/domain/live_player_facade.dart';
import 'package:livepool/core/player/core/portrait_stream_support.dart';
import 'package:livepool/core/player/presentation/split_layout_detector.dart';
import 'package:livepool/core/player/presentation/split_layout_probe.dart';
import 'package:livepool/domains/live/domain/global_player_service.dart';
import 'package:livepool/core/player/presentation/fullscreen_window.dart';
import 'package:livepool/domains/iptv/data/iptv_settings_controller.dart';
import 'package:livepool/domains/iptv/data/local/database.dart' as database;
import 'package:livepool/core/player/presentation/player_ui_controller.dart';
import 'package:livepool/domains/live/presentation/playback/states/ui_state.dart';
import 'package:livepool/domains/live/presentation/playback/states/player_state.dart';
import 'package:livepool/core/player/presentation/danmaku/player_danmaku_surface.dart';
import 'package:screen_brightness_platform_interface/screen_brightness_platform_interface.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/live_play_controller.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/danmaku/danmaku_settings_source.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/layout/portrait_fullscreen_interaction.dart';
import 'package:livepool/core/config/danmaku_settings_controller.dart';

typedef AudioOnlyCallback = Future<void> Function(bool value);

typedef EpgProgrammeLoader = Future<List<database.EpgProgramme>> Function({
  required String sourceId,
  required String epgId,
  required DateTime start,
  required DateTime end,
});

enum PlayerStatus { idle, loading, playing, error, disposed }

class PlatformHelper {
  static bool get isMobile => Platform.isAndroid || Platform.isIOS;
  static bool get isDesktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  static bool get supportsBrightness => Platform.isAndroid || Platform.isIOS;
  static bool get supportsVolumeController => Platform.isAndroid || Platform.isIOS;
  static bool get supportsBatteryMonitoring => Platform.isAndroid || Platform.isIOS;
}

/// One-shot orientation ownership for a fullscreen presentation.
///
/// An explicit landscape action entered from a portrait room must restore the
/// portrait normal room when fullscreen closes. Ordinary fullscreen entries
/// replace any unfinished request so an earlier presentation cannot affect a
/// later one.
class FullscreenOrientationRestoreState {
  bool _restorePortrait = false;

  void begin({required bool restorePortraitOnExit}) {
    _restorePortrait = restorePortraitOnExit;
  }

  bool takePortraitRestore() {
    final restore = _restorePortrait;
    _restorePortrait = false;
    return restore;
  }
}

Future<void> exitFullscreenWithOrientationRestore({
  required FullscreenOrientationRestoreState state,
  required Future<void> Function() exitFullscreen,
  required Future<void> Function() restorePortrait,
  required Future<void> Function() releaseOrientation,
  Duration portraitSettleDelay = const Duration(milliseconds: 350),
}) async {
  final shouldRestorePortrait = state.takePortraitRestore();
  await exitFullscreen();
  if (!shouldRestorePortrait) return;
  await restorePortrait();
  if (portraitSettleDelay > Duration.zero) {
    await Future<void>.delayed(portraitSettleDelay);
  }
  await releaseOrientation();
}

/// 选区在新旧两套格子几何之间的归属。
///
/// 布局换了以后，选区的归一化坐标还是原来那个数，但它对应的画面已经不是
/// 同一个人了：人数从 4 变 2、大格换了位置、PK 结束回到底部小条 —— 这些都会
/// 让旧矩形落在半格上，裁出来的画面只放大到半个身位（用户看到的就是「切换
/// 之后被放大拉伸、还糊」）。
///
/// 处理顺序：
/// 1. 用户手动选的通用分区（左半/右下……）不动 —— 它本身就是几何，不依附格子；
/// 2. 原来那块正好是新布局里的某一格 → 保留；
/// 3. 否则按「旧选区的中心点现在落在哪一格」重新落位；
/// 4. 中心点落在分隔带或布局已经消失 → 恢复整幅画面（宁可退出单人视角，也不
///    留一个用户不知道怎么退出来的局部）。
///
/// 抽成顶层函数是为了让这条规则能被单测盯住：它写错不会抛异常，只表现为
/// 「切换之后画面停在一块奇怪的位置」。
SplitRegion? reconcileSplitRegion({
  required SplitRegion? selected,
  required SplitLayout? previous,
  required SplitLayout? next,
}) {
  if (selected == null) return null;
  final bool fromCell = previous != null && previous.cells.any((cell) => _matchesSplitCell(cell, selected));
  if (!fromCell) return selected;
  if (next == null) return null;
  for (final SplitCell cell in next.cells) {
    if (_matchesSplitCell(cell, selected)) return selected;
  }
  final SplitCell? hit = next.cellAt(selected.left + selected.width / 2, selected.top + selected.height / 2);
  if (hit == null) return null;
  return SplitRegion(left: hit.left, top: hit.top, width: hit.width, height: hit.height);
}

/// 一块矩形和一格画面是不是同一块。容差和 [sameSplitGeometry] 一致。
const double kSplitGeometryTolerance = 0.02;

bool _matchesSplitCell(SplitCell cell, SplitRegion region) =>
    (cell.left - region.left).abs() <= kSplitGeometryTolerance &&
    (cell.top - region.top).abs() <= kSplitGeometryTolerance &&
    (cell.width - region.width).abs() <= kSplitGeometryTolerance &&
    (cell.height - region.height).abs() <= kSplitGeometryTolerance;

class VideoController with ChangeNotifier implements DanmakuSettingsSource, PlayerUiController {
  // 两秒曾短于转屏动画加无障碍扫描，控制栏会在用户够到全屏/字幕按钮之前消失；
  // 五秒又刚好卡在「手指刚离开屏幕」的边界上。八秒是移动端视频应用的常见档位，
  // 配合 [_controllerRevealGrace] 保证「点屏幕叫出控制栏」之后一定留足操作时间。
  static const _controllerHideDelay = Duration(seconds: 8);

  /// 控制栏刚出现的这段时间内，再点画面只续期，不当作「收回」。
  ///
  /// 没有这个宽限期时，进入直播间自动亮起的控制栏会在用户第一次点屏幕时被
  /// 当成"第二次点击"直接收起 —— 表现就是"点一下刚出来就没了"。
  static const _controllerRevealGrace = Duration(milliseconds: 1500);
  static const _fullscreenDelay = Duration(milliseconds: 1000);
  static const _volumeHideDelay = Duration(seconds: 1);
  static const _epgLookBackDays = 2;
  static const _epgLookForwardDays = 1;

  final LiveRoom room;
  final String datasource;
  final List<String> playUrs;
  final bool allowScreenKeepOn;
  final bool allowFullScreen;
  final Map<String, String> headers;
  final String qualiteName;
  final int currentLineIndex;
  final int currentQuality;
  final RxBool audioOnlyState;
  bool get isAudioOnly => audioOnlyState.value;

  /// 「只看一个主播」当前保留的画面区域。null 表示整幅画面。
  ///
  /// 这不是平台数据，是用户的一眼之选：虎牙多人 PK 是「队长在中间大画面、
  /// 队员在两侧小画面」，斗鱼是「2/4/8 人六种连麦场景」，布局没有统一规律，
  /// 也没法从一路混流里反解出分区。所以做成可点选的分区，而不是自动猜。
  final Rx<SplitRegion?> splitRegion = Rx<SplitRegion?>(null);

  /// 切换保留区域。传 null 恢复整幅画面。
  void setSplitRegion(SplitRegion? region) {
    splitRegion.value = (region == null || !region.isValid) ? null : region;
  }

  /// 进房时从画面上数出来的「有几个主播、各占哪块」。
  ///
  /// 平台接口里没有这个信息（虎牙、斗鱼的详情响应连 PK 字段都没有，解码器
  /// 拿到的也只是服务端拼好的一路混合流），只能看画面本身。识别结果有两个
  /// 用途：决定「只看一位」按钮是否出现，以及让面板直接列出真实格子，而不是
  /// 让用户对着九个通用预设去猜自己看到的是哪一块。
  ///
  /// 失败或低置信度时保持 null，面板退回通用预设 —— 识别是加速器，不是前提。
  final Rx<SplitProbeResult> splitProbe = Rx<SplitProbeResult>(const SplitProbeResult.idle());

  /// 画面里识别出的格子。null 表示还没认出来（或确认是单人画面）。
  ///
  /// 只取 [SplitLayout.isTrustworthy] 的结果：低置信度的矩形拿去裁剪会切歪，
  /// 而切歪比不给结果更糟 —— 用户会以为自己点错了。
  List<SplitCell>? get splitCells {
    final result = splitProbe.value;
    if (!result.isSplit) return null;
    final layout = result.layout;
    if (layout == null || !layout.isTrustworthy) return null;
    return layout.cells;
  }

  /// 是否确认是多主播画面。这是「按 PK 房处理」的唯一依据。
  bool get hasDetectedSplit => splitProbe.value.isSplit;

  Future<void> _runSplitProbe() async {
    if (_status == PlayerStatus.disposed || splitProbe.value.status != SplitProbeStatus.idle) return;
    if (_splitProbeRunning) return;
    _splitProbeRunning = true;
    SplitProbeResult result;
    try {
      result = await _probeWithRetry();
    } on Object catch (error) {
      // 取帧链路跨平台差异很大（引擎帧、表面帧、纹理渲染三条路），任何一条
      // 抛出来都不能让进房流程带上未捕获异常。失败就是「没认出来」。
      result = SplitProbeResult.failed('probe: ${error.runtimeType}');
    } finally {
      _splitProbeRunning = false;
    }
    if (_status == PlayerStatus.disposed) return;
    splitProbe.value = result;
    // 「多人房没有分屏入口」这类问题在设备上只能靠这一行定位：结果里带了
    // 状态、帧尺寸、取帧路由和布局，四种失败模式（没取到帧 / 解码不出像素 /
    // 认成单人 / 抛异常）一眼能分开。
    _diag('splitProbe $result');
    // 识别出多人画面时顺手记下主格（面积最大的那格）。虎牙队长居中、斗鱼
    // 多人连麦都一样：最大格就是主位。这里只影响面板的默认高亮，不主动裁剪。
    final layout = result.layout;
    if (result.isSplit) {
      _splitSingleChecks = 0;
      if (layout != null && layout.isTrustworthy) {
        _detectedPrimaryCell.value = layout.largest;
      }
      _startSplitRecheckTimer();
    } else {
      _stopSplitRecheckTimer();
    }
  }

  Timer? _splitRecheckTimer;
  bool _splitRecheckRunning = false;
  int _splitSingleChecks = 0;

  /// 上一次复查里「和当前几何不一致」的候选。它要连续出现两次才被采纳。
  ///
  /// 复查是每 2 秒一帧的低成本采样，比进房那次弱得多：单帧会把连麦房的大格
  /// 切成两格、把礼物横幅当成一条格子、把暗场认成整幅（360 宽时八人连麦的
  /// 小格只剩六十来像素高，线索被缩放抹得比分析帧的阈值还弱）。直接拿单帧
  /// 结果替换几何的后果是：分屏入口和格子缩略图两秒一变（「时好时坏」），
  /// 用户正看着的那个人也会在两秒后变成另一块区域。
  ///
  /// 只采纳两种情况：格数变多（信息更细，只会更准），或者同一套几何连续
  /// 两帧都出现（画面真的重排了）。几何没变时连置信度都不刷新 —— 单帧的
  /// 置信度更低，刷新只会让面板从「真格子」退回「通用预设」。
  SplitLayout? _pendingRecheckLayout;

  /// 已识别为多人画面后定期复查画面布局。
  ///
  /// 进房时只探一次的话，主播退出连麦/PK 后混流画面已经变回单人，入口却还
  /// 一直挂着。这里仅在两格以上画面存在时做低频复查（单帧、缩小分辨率），
  /// 连续三次都判为单人后才收起入口 —— 连麦房里一格暗画面、一条横幅都能让
  /// 单帧判成单人，次数少了会把真连麦房的按钮误隐藏。
  void _startSplitRecheckTimer() {
    _splitRecheckTimer?.cancel();
    _splitRecheckTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      unawaited(_recheckSplitLayout());
    });
  }

  void _stopSplitRecheckTimer() {
    _splitRecheckTimer?.cancel();
    _splitRecheckTimer = null;
    _splitSingleChecks = 0;
    _pendingRecheckLayout = null;
  }

  Future<void> _recheckSplitLayout() async {
    if (_isDisposed || _splitRecheckRunning) return;
    if (splitProbe.value.status != SplitProbeStatus.split) {
      _stopSplitRecheckTimer();
      return;
    }
    if (_status != PlayerStatus.playing || _playerManager.isBuffering) return;
    _splitRecheckRunning = true;
    try {
      // 分析宽度和进房那次保持一致（480）。缩到 360 时八人连麦的小格只剩
      // 六十来像素高，亮细线在缩放里被抹平，复查会把一个九格画面认成单人，
      // 连着两次就把入口收起来了。
      final probe = SplitLayoutProbe(capture: _captureSplitFrame, maxAnalysisWidth: 480);
      final result = await probe.run();
      _diag('splitRecheck $result');
      if (_isDisposed || splitProbe.value.status != SplitProbeStatus.split) return;
      if (result.isSplit) {
        _splitSingleChecks = 0;
        final SplitLayout? next = result.layout;
        if (next == null) return;
        final SplitLayout? current = splitProbe.value.layout;
        if (current == null) {
          splitProbe.value = result;
          return;
        }
        // 几何没变：保持现有结论。不要用这一帧的置信度覆盖 —— 复查帧更粗，
        // 覆盖之后 `splitCells` 可能因为置信度掉下 0.7 而消失。
        if (sameSplitGeometry(current, next)) {
          _pendingRecheckLayout = null;
          return;
        }
        final bool upgrade = next.cellCount > current.cellCount;
        final SplitLayout? pending = _pendingRecheckLayout;
        final bool confirmed = pending != null && sameSplitGeometry(pending, next);
        _pendingRecheckLayout = next;
        if (!upgrade && !confirmed) return;
        _applyRecheckLayout(current: current, next: next, result: result);
        return;
      }
      _pendingRecheckLayout = null;
      if (result.status != SplitProbeStatus.single) return;
      _splitSingleChecks++;
      if (_splitSingleChecks < 3) return;
      _stopSplitRecheckTimer();
      // 画面已经回到单人：此前为单人视角保留的裁剪也一并恢复整幅，
      // 否则入口隐藏后用户会卡在一块局部画面里出不来。
      splitRegion.value = null;
      _detectedPrimaryCell.value = null;
      splitProbe.value = result;
    } finally {
      _splitRecheckRunning = false;
    }
  }

  /// 采纳一套新的格子几何，并让当前选区跟着走。
  void _applyRecheckLayout({
    required SplitLayout current,
    required SplitLayout next,
    required SplitProbeResult result,
  }) {
    final SplitRegion? before = splitRegion.value;
    final SplitRegion? after = reconcileSplitRegion(selected: before, previous: current, next: next);
    if (after != before) splitRegion.value = after;
    _pendingRecheckLayout = null;
    splitProbe.value = result;
    if (next.isTrustworthy) {
      _detectedPrimaryCell.value = next.largest;
    }
  }

  /// 认出这是不是多人画面。
  ///
  /// 三个阶段，每个阶段都对应一次设备实测的失败：
  ///
  /// 1. **等画面稳定** — 起播那几百毫秒里布局还在重排（游戏窗口从半屏铺满），
  ///    那时抓到的帧会把「深色桌面 / 亮色窗口」当成两位主播的分界。
  /// 2. **等帧到手** — `onPlaying` 触发时 `RepaintBoundary` 可能还没完成首次
  ///    布局，`capture()` 两条路由都返回 null。
  /// 3. **多帧投票** — 判据本身分不出「两位主播的分界」和「镜头里一道门框」，
  ///    但时间上分得出：真分屏的几何由排版决定，帧间一个像素都不动；画面
  ///    内部的边会随镜头推拉漂移。
  ///
  /// 三段的理由分别写在 [waitForStableFrame]、[probeSplitWithRetry]、
  /// [probeSplitByVote] 的文档里。
  Future<SplitProbeResult> _probeWithRetry() async {
    await waitForStableFrame(
      capture: _captureSplitFrame,
      decode: decodeRgba,
      isCancelled: () => _status == PlayerStatus.disposed,
      onCheck: (message) => _diag('splitProbe $message'),
    );
    if (_status == PlayerStatus.disposed) {
      return const SplitProbeResult.undecodable('disposed');
    }
    return probeSplitByVote(
      probe: SplitLayoutProbe(capture: _captureSplitFrame),
      isCancelled: () => _status == PlayerStatus.disposed,
      onSample: (sample, result) => _diag('splitProbe vote #$sample: $result'),
    );
  }

  /// 取一帧给探测用。拿不到就返回 null，不抛。
  Future<PlayerScreenshot?> _captureSplitFrame() async {
    final PlayerHandle? handle = _playerManager.handle;
    if (handle == null || handle.disposed) return null;
    try {
      return await handle.captureScreenshot(options: kSplitProbeCaptureOptions);
    } on Object {
      return null;
    }
  }

  /// 识别出的主格（画面里最大的那一格），给面板做默认高亮用。
  final Rx<SplitCell?> _detectedPrimaryCell = Rx<SplitCell?>(null);
  SplitCell? get detectedPrimaryCell => _detectedPrimaryCell.value;
  bool _splitProbeRunning = false;
  bool get hasPlaybackError => _playerManager.hasError.value;
  final AudioOnlyCallback? onAudioOnlyChanged;
  final bool reuseCurrentSession;
  final PlaybackSourceResolver? sourceResolver;
  final DateTime? sourceRefreshAt;
  final PlaybackSourceQualitySelection? sourceSelection;
  final OwnedPlaybackSource? ownedSource;
  final ValueChanged<PlaybackSourceCommitSnapshot>? onSourceCommitted;
  int _lastSourceCommitRevision = 0;
  bool _acceptSourceCommits = false;

  final Battery _battery;
  final SettingsService _settingsService;
  final DbService? _dbService;
  final LivePlayerFacade _playerManager;
  final LivePlayController _livePlayController;
  final EpgProgrammeLoader? _loadEpgProgrammes;

  final List<StreamSubscription> _subscriptions = [];

  PlayerStatus _status = PlayerStatus.idle;
  PlayerStatus get status => _status;
  bool _playerListenerBound = false;
  String? _lastPlayerErrorSignature;
  DateTime? _lastPlayerErrorAt;
  final isVertical = false.obs;
  final showController = true.obs;
  final showLocked = false.obs;
  final isMenuOpen = false.obs;
  final showVolume = false.obs;
  final audioModeSwitching = false.obs;
  final catchUpSwitching = false.obs;
  final batteryLevel = 100.obs;
  final currentVolume = 1.0.obs;
  final FullscreenOrientationRestoreState _fullscreenOrientationRestore = FullscreenOrientationRestoreState();

  final hideDanmaku = false.obs;
  @override
  RxBool get danmakuHidden => hideDanmaku;
  @override
  final noEmojiMode = false.obs;
  @override
  final danmakuArea = 1.0.obs;
  @override
  final danmakuTopArea = 0.0.obs;
  @override
  final danmakuBottomArea = 0.0.obs;
  @override
  final danmakuSpeed = 120.0.obs;
  @override
  final danmakuFontSize = 16.0.obs;
  @override
  final danmakuFontWeight = FontWeight.w500.value.obs;
  @override
  final danmakuFontBorder = 1.5.obs;
  @override
  final danmakuMassMode = false.obs;
  @override
  final danmakuLetterSpacing = 0.0.obs;
  @override
  final danmakuOpacity = 1.0.obs;
  @override
  RxBool get pipDanmakuScaleAuto => SettingsService.to.danmaku.pipDanmakuScaleAuto;
  @override
  RxDouble get pipDanmakuScaleValue => SettingsService.to.danmaku.pipDanmakuScaleValue;
  @override
  @override
  RxInt get danmakuMaxVisibleCount => SettingsService.to.danmaku.danmakuMaxVisibleCount;
  @override
  final enableDanmakuStroke = true.obs;
  @override
  final danmakuFps = 60.obs;

  /// The room's own font override, if it has one.
  ///
  /// Named for the room rather than for the interface's `danmakuFontFamilyName`
  /// because the two answer different questions: this is "what did this room ask
  /// for", the interface member is "what should the shared renderer draw".
  final roomDanmakuFontFamily = ''.obs;

  @override
  String? get danmakuFontFamilyName => roomDanmakuFontFamily.value;

  final RxList<database.EpgProgramme> currentChannelSchedule = <database.EpgProgramme>[].obs;
  final scheduleLoading = false.obs;
  final scheduleLoadFailed = false.obs;
  final ScrollController scheduleScrollController = createLivePoolScrollController();
  bool hasScrolledToLive = false;
  int _epgLoadEpoch = 0;

  late final VolumeController _volumeController;
  final VolumeController? _injectedVolumeController;
  static const _volumeOperationTimeout = Duration(seconds: 2);
  int _volumeRevision = 0;
  bool _muteLockBound = false;
  bool get _usesSystemVolume => PlatformHelper.supportsVolumeController || _injectedVolumeController != null;
  bool get _ownsVolume => !_isDisposed && _playerManager.ownsVideoController(this);
  late final BarrageController danmakuController;
  late final BarrageController pipDanmakuController;
  late final DanmakuManager _danmakuManager;

  // Keys
  final danmuKey = GlobalKey();
  GlobalKey playerKey = GlobalKey();

  ScreenBrightnessPlatform? _brightnessController;
  ScreenBrightnessPlatform? get brightnessController {
    if (!PlatformHelper.supportsBrightness) return null;
    _brightnessController ??= ScreenBrightnessPlatform.instance;
    return _brightnessController;
  }

  bool get supportWindowFull => Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  late final Future<void> initialization;

  LivePlayController get livePlayController => _livePlayController;

  VideoController({
    required this.room,
    required this.datasource,
    required this.headers,
    required this.playUrs,
    required this.qualiteName,
    required this.currentLineIndex,
    required this.currentQuality,
    required bool isAudioOnly,
    this.sourceResolver,
    this.sourceRefreshAt,
    this.sourceSelection,
    this.ownedSource,
    this.onSourceCommitted,
    this.reuseCurrentSession = false,
    this.allowScreenKeepOn = false,
    this.allowFullScreen = true,
    this.onAudioOnlyChanged,
    BoxFit fitMode = BoxFit.contain,
    Battery? battery,
    VolumeController? systemVolumeController,
    LivePlayerFacade? playerManager,
    SettingsService? settingsService,
    DbService? dbService,
    LivePlayController? livePlayController,
    EpgProgrammeLoader? epgProgrammeLoader,
  }) : audioOnlyState = isAudioOnly.obs,
       _battery = battery ?? Battery(),
       _injectedVolumeController = systemVolumeController,
       _playerManager = playerManager ?? GlobalPlayerService.instance.player,
       _settingsService = settingsService ?? SettingsService.to,
       _dbService = dbService ?? (Get.isRegistered<DbService>() ? Get.find<DbService>() : null),
       _livePlayController = livePlayController ?? Get.find<LivePlayController>(),
       _loadEpgProgrammes = epgProgrammeLoader {
    currentVolume.value = _settingsService.vol.forceMute ? 0.0 : room.getSavedVolume();
    _initControllers();
    _initPagesConfig();
  }

  void _initControllers() {
    danmakuController = BarrageController();
    // The small window renders the facade's pool: it outlives this controller, so a
    // pool created here disappeared with the room's route and left the window with
    // a picture and no danmaku.
    pipDanmakuController = _playerManager.floatingDanmaku;
    _danmakuManager = DanmakuManager(
      controller: danmakuController,
      pipController: pipDanmakuController,
      settingsService: _settingsService,
      videoController: this,
    );
  }

  void _initPagesConfig() {
    _danmakuManager.setupWorkers();

    if (allowScreenKeepOn) WakelockPlus.enable();

    _playerManager.attachVideoController(this);

    initialization = initVideoController();
    unawaited(
      initialization.catchError((Object error, StackTrace stack) {
        _diag('room init FAILED: $error');
        throw error;
      }),
    );
    initBattery();
  }

  void _diag(String message) => AvPlayerChannel.instance.log('[room] $message');

  Future<void> initVideoController() async {
    _diag('room init: status=loading owns=$_ownsVolume reuse=$reuseCurrentSession');
    _setStatus(PlayerStatus.loading);
    // Bind before opening the source. Native open/decode failures can arrive
    // synchronously while LivePlayerFacade.play is still awaiting the adapter;
    // binding afterwards silently lost that only terminal event and then
    // overwrote the page with a false `playing` state.
    initPlayerListener();

    // 固定静音在播放中翻转时，界面音量必须跟着回到 / 离开 0，但真正的
    // 静音由播放门面执行（它不会去改系统媒体音量）。
    if (!_muteLockBound) {
      _muteLockBound = true;
      _addSubscription(_settingsService.vol.globalVolumeMute.stream.listen((_) => _onForcedMuteChanged()));
    }

    await _initVolumeController();
    _diag('room init: volume ok owns=$_ownsVolume '.trim());
    if (!_ownsVolume) return;

    if (reuseCurrentSession) {
      if (_playerManager.currentPlayer == null || _playerManager.currentFloatRoom != room) {
        throw PlayerException(
          code: PlayerErrorCode.invalidState,
          message: 'Retained room session is no longer available',
        );
      }
      audioOnlyState.value = _playerManager.desiredAudioOnlyMode;
    } else {
      await _playVideo();
    }
    if (_isDisposed) return;

    _setupDefaultFullscreen();

    if (Sites.supportsIptv && room.platform == Sites.iptvSite) {
      await loadFullChannelSchedule(room.epgId);
    }

    if (_playerManager.hasError.value) {
      _setStatus(PlayerStatus.error);
    } else if (_playerManager.isPlayingNow) {
      _setStatus(PlayerStatus.playing);
    } else {
      _setStatus(PlayerStatus.loading);
    }
  }

  Future<void> _initVolumeController() async {
    if (!_usesSystemVolume || !_ownsVolume) return;
    _volumeController = _injectedVolumeController ?? VolumeController.instance;
    _volumeController.showSystemUI = false;
    try {
      registerVolumeListener();
      final revision = _volumeRevision;
      final observed = await _volumeController.getVolume().timeout(_volumeOperationTimeout);
      if (!_ownsVolume || revision != _volumeRevision || !observed.isFinite) return;
      if (_settingsService.vol.forceMute) {
        // 固定静音只作用于本应用：开播时播放器已按 0 打开，这里把界面
        // 同步到 0，但绝不去写共享的系统媒体音量（那会静音其它应用）。
        currentVolume.value = 0.0;
        return;
      }
      // Android/iOS media volume belongs to the device, not to an individual
      // room. A room-level snapshot can outlive this route while the user
      // changes media volume elsewhere; replaying it here would unexpectedly
      // overwrite that newer device choice (most visibly when the stale value
      // is zero). Adopt the current native level without writing it back or
      // erasing the desktop/multiview room preference.
      currentVolume.value = observed.clamp(0.0, 1.0).toDouble();
    } catch (error, stack) {
      // An optional volume plugin must not prevent the room from opening.
      log('Initialize system volume failed', name: 'VideoController.Volume', error: error, stackTrace: stack);
    }
  }

  /// 固定静音开关翻转后只同步界面音量。
  ///
  /// 播放器输出由 [LivePlayerFacade] 锁定 / 放开，这里既不写系统媒体音量，
  /// 也不重复下发播放器音量，避免两处同时写同一个播放器。
  Future<void> _onForcedMuteChanged() async {
    if (!_ownsVolume) return;
    _volumeRevision++;
    if (_settingsService.vol.forceMute) {
      currentVolume.value = 0.0;
      return;
    }
    if (!_usesSystemVolume) {
      final saved = room.getSavedVolume();
      currentVolume.value = saved.isFinite ? saved.clamp(0.0, 1.0).toDouble() : 0.0;
      return;
    }
    try {
      final observed = await _volumeController.getVolume().timeout(_volumeOperationTimeout);
      if (!_ownsVolume || !observed.isFinite) return;
      currentVolume.value = observed.clamp(0.0, 1.0).toDouble();
    } catch (error, stack) {
      log('Refresh volume after mute change failed', name: 'VideoController.Volume', error: error, stackTrace: stack);
    }
  }

  Future<void> _playVideo() async {
    _diag(
      'playVideo: datasource=${datasource.isEmpty ? '<empty>' : datasource} lines=${playUrs.length} owned=${ownedSource != null}',
    );
    // play() invalidates the previous intent synchronously before it queues
    // native work. Only from this point may a newly constructed route consume
    // events; its volume initialization must not replay the old same-room URL.
    _acceptSourceCommits = true;
    final owned = ownedSource;
    if (owned != null) {
      await _playerManager.playSource(
        owned,
        liveroom: room,
        audioOnly: isAudioOnly,
        sourceResolver: sourceResolver,
        sourceRefreshAt: sourceRefreshAt,
        sourceSelection: sourceSelection,
      );
      return;
    }
    await _playerManager.play(
      datasource,
      playUrs,
      headers,
      liveroom: room,
      audioOnly: isAudioOnly,
      sourceResolver: sourceResolver,
      sourceRefreshAt: sourceRefreshAt,
      sourceSelection: sourceSelection,
    );
  }

  Future<void> changeAudioOnlyMode(bool value) async {
    if (_isDisposed || isAudioOnly == value) return;
    final previous = isAudioOnly;
    final enteringAudioMode = value && !previous;
    if (enteringAudioMode) {
      audioOnlyState.value = true;
    }
    try {
      await _playerManager.setAudioOnlyMode(value);
      // A newer request may have superseded this one while the native command
      // was pending (for example, returning through the floating window).
      if (!_isDisposed) audioOnlyState.value = _playerManager.isAudioOnlyMode;
    } catch (_) {
      if (!_isDisposed) audioOnlyState.value = previous;
      rethrow;
    }
  }

  void _setupDefaultFullscreen() {
    _defaultFullscreenTimer?.cancel();
    _defaultFullscreenTimer = Timer(_fullscreenDelay, () {
      _defaultFullscreenTimer = null;
      if (_isDisposed) return;
      if (_settingsService.app.enableFullScreenDefault.v) {
        _enterFullscreenMode();
      }
    });
  }

  void _enterFullscreenMode() {
    _livePlayController.setFullScreen();
    enterFullScreen();
    GlobalPlayerService.instance.player.isSystemFullscreen.value = true;
    enableController();
  }

  void _addSubscription(StreamSubscription subscription) {
    _subscriptions.add(subscription);
  }

  Future<void> _cancelAllSubscriptions() async {
    _acceptSourceCommits = false;
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
    _playerListenerBound = false;
  }

  void _cancelAllTimers() {
    _stopSplitRecheckTimer();
    _defaultFullscreenTimer?.cancel();
    _controllerTransitionTimer?.cancel();
    _hideVolumeTimer?.cancel();
    _debounceTimer?.cancel();
    showControllerTimer?.cancel();
    _controllerHideDeadlineMs = null;
    _defaultFullscreenTimer = null;
    _controllerTransitionTimer = null;
    _hideVolumeTimer = null;
    _debounceTimer = null;
    showControllerTimer = null;
  }

  bool get _isDisposed => _status == PlayerStatus.disposed;

  void _setStatus(PlayerStatus newStatus) {
    if (_status == newStatus) return;
    _status = newStatus;
    notifyListeners();
  }

  void initPlayerListener() {
    if (_playerListenerBound || _isDisposed) return;
    _playerListenerBound = true;
    _acceptSourceCommits = reuseCurrentSession;
    // Subscribe before replaying the canonical snapshot: a retained native
    // session may commit a new source while the old room route is gone.
    _addSubscription(_playerManager.onSourceCommitted.listen(_handleSourceCommit));
    final sourceCommit = _playerManager.currentSourceCommit;
    if (reuseCurrentSession && sourceCommit != null) _handleSourceCommit(sourceCommit);
    final errorSub = _playerManager.onError.listen((error) {
      log('error: ${error.toString()}', name: 'initPlayerListener');
      _handlePlayerError(error);
    });
    _addSubscription(errorSub);
    _addSubscription(
      _playerManager.onPlaying.distinct().listen((playing) {
        if (_isDisposed) return;
        _diag('onPlaying=$playing probeStatus=${splitProbe.value.status.name}');
        if (playing) {
          _setStatus(PlayerStatus.playing);
          // 首帧到了才有画面可分析。这里不阻塞播放路径：探测自己跑，
          // 结果回来前按钮不出现、面板退回预设，用户完全感知不到等待。
          unawaited(_runSplitProbe());
        } else if (_playerManager.hasError.value) {
          _setStatus(PlayerStatus.error);
        }
      }),
    );
    _addSubscription(
      _playerManager.onLoading.distinct().listen((loading) {
        if (_isDisposed || _playerManager.hasError.value) return;
        if (loading) {
          _setStatus(PlayerStatus.loading);
          return;
        }
        // 缓冲结束但「playing」这条边沿可能早就用掉了：平台的起播欠载在
        // playing 之后才报缓冲开始，恢复时又只发位置的进度、不再发 playing。
        // 这里补上回到播放态的这一步，否则状态会一直停在 loading，首帧探测
        // （PK 分屏识别）也永远不会跑。
        if (status == PlayerStatus.loading && _playerManager.isPlayingNow) {
          _setStatus(PlayerStatus.playing);
          unawaited(_runSplitProbe());
        }
      }),
    );
  }

  void _handleSourceCommit(PlaybackSourceCommitSnapshot commit) {
    if (_isDisposed ||
        !_acceptSourceCommits ||
        commit.revision <= _lastSourceCommitRevision ||
        commit.room.roomId != room.roomId ||
        commit.room.platform != room.platform ||
        !_playerManager.isSourceCommitCurrent(commit)) {
      return;
    }
    _lastSourceCommitRevision = commit.revision;
    try {
      onSourceCommitted?.call(commit);
    } catch (error, stackTrace) {
      // Presentation callbacks must not roll a successfully opened native
      // source back or leave a broadcast subscription with an unhandled error.
      log('Source commit presentation failed', name: 'VideoController', error: error, stackTrace: stackTrace);
    }
  }

  void _handlePlayerError(PlayerException error) {
    if (_isDisposed) return;
    _setStatus(PlayerStatus.error);

    final now = DateTime.now();
    final signature = error.toString();
    if (_lastPlayerErrorSignature == signature &&
        _lastPlayerErrorAt != null &&
        now.difference(_lastPlayerErrorAt!) < const Duration(seconds: 2)) {
      return;
    }
    _lastPlayerErrorSignature = signature;
    _lastPlayerErrorAt = now;

    final errorMessage = switch (ErrorClassifier.classify(error.code)) {
      PlayerErrorCategory.network ||
      PlayerErrorCategory.http ||
      PlayerErrorCategory.authentication ||
      PlayerErrorCategory.security ||
      PlayerErrorCategory.timeout => i18n("error_network"),
      PlayerErrorCategory.source => i18n("error_source"),
      PlayerErrorCategory.decoder || PlayerErrorCategory.demuxer || PlayerErrorCategory.media => i18n("error_codec"),
      PlayerErrorCategory.renderer ||
      PlayerErrorCategory.geometry ||
      PlayerErrorCategory.presentation => i18n("error_texture"),
      PlayerErrorCategory.adapter ||
      PlayerErrorCategory.backend ||
      PlayerErrorCategory.audio => i18n("error_initialization"),
      PlayerErrorCategory.lifecycle || PlayerErrorCategory.state => i18n("error_lifecycle"),
      PlayerErrorCategory.unknown => i18n("error_unknown"),
      _ => i18n("error_native"),
    };

    ToastUtil.show(errorMessage);
  }

  void initBattery() {
    if (!PlatformHelper.supportsBatteryMonitoring) return;

    _battery.batteryLevel.then((value) {
      if (!_isDisposed) batteryLevel.value = value;
    });

    final batterySub = _battery.onBatteryStateChanged.listen((BatteryState state) async {
      final value = await _battery.batteryLevel;
      if (!_isDisposed) batteryLevel.value = value;
    });
    _addSubscription(batterySub);
  }

  void registerVolumeListener() {
    if (!_ownsVolume) return;
    final volumeSub = _volumeController.addListener((volume) {
      if (!_ownsVolume || !volume.isFinite) return;
      _volumeRevision++;
      if (_settingsService.vol.forceMute) {
        // 硬件音量键改的是系统媒体音量，改不动本应用的输出；界面保持 0，
        // 也不把设备音量写回房间记忆，免得解除静音后莫名其妙变小。
        currentVolume.value = 0.0;
        return;
      }
      final resolved = volume.clamp(0.0, 1.0).toDouble();
      currentVolume.value = resolved;
      unawaited(room.saveCurrentVolume(resolved));
    }, fetchInitialVolume: false);
    volumeSub.onError((Object error, StackTrace stack) {
      log('Observe system volume failed', name: 'VideoController.Volume', error: error, stackTrace: stack);
    });
    _addSubscription(volumeSub);
  }

  void updateVolumn(double volume) {
    if (!_ownsVolume) return;
    _hideVolumeTimer?.cancel();
    showVolume.value = true;
    _hideVolumeTimer = Timer(_volumeHideDelay, () {
      _hideVolumeTimer = null;
      if (!_isDisposed) showVolume.value = false;
    });
  }

  Future<double?> volume() async {
    if (!_ownsVolume) return null;
    // 固定静音期间可听音量恒为 0，界面不该显示出实际听不到的数值。
    if (_settingsService.vol.forceMute) return 0.0;
    if (!_usesSystemVolume) return room.getSavedVolume();
    final revision = _volumeRevision;
    try {
      final observed = await _volumeController.getVolume().timeout(_volumeOperationTimeout);
      if (!_ownsVolume) return null;
      if (revision != _volumeRevision || !observed.isFinite) return currentVolume.value;
      return observed.clamp(0.0, 1.0).toDouble();
    } catch (error, stack) {
      log('Read system volume failed', name: 'VideoController.Volume', error: error, stackTrace: stack);
      return _ownsVolume ? currentVolume.value : null;
    }
  }

  Future<void> setVolume(double value) async {
    await trySetVolume(value);
  }

  /// Applies a user-requested volume and reports whether the active room still
  /// owned the operation. Ordinary controls keep using [setVolume], while
  /// transactional UI can retain its draft when the platform write fails.
  Future<bool> trySetVolume(double value) async {
    if (!_ownsVolume || !value.isFinite) return false;
    if (_settingsService.vol.forceMute) {
      // 固定静音期间任何来源的音量请求（播放页静音键、滑杆、键盘快捷键、
      // 房间音量弹窗）都不生效：既不动系统媒体音量，也不把 0 写回房间。
      _volumeRevision++;
      currentVolume.value = 0.0;
      await _playerManager.setVolume(0.0);
      return true;
    }
    final revision = ++_volumeRevision;
    final resolved = value.clamp(0.0, 1.0).toDouble();
    try {
      if (_usesSystemVolume) {
        await _volumeController.setVolume(resolved).timeout(_volumeOperationTimeout);
      } else {
        await _playerManager.setVolume(resolved).timeout(_volumeOperationTimeout);
      }
      // A system event can report the actual, quantized device level before
      // the setter completes. Never replace that event or a newer room's state.
      if (!_ownsVolume) return false;
      if (revision != _volumeRevision) return true;
      currentVolume.value = resolved;
      await room.saveCurrentVolume(resolved);
      return true;
    } catch (error, stack) {
      log('Set volume failed', name: 'VideoController.Volume', error: error, stackTrace: stack);
      return false;
    }
  }

  Future<double> brightness() async {
    if (PlatformHelper.supportsBrightness) {
      return await brightnessController!.application;
    }
    throw Exception('Brightness not supported on this platform');
  }

  Future<void> setBrightness(double value) async {
    if (!PlatformHelper.supportsBrightness || !value.isFinite) return;
    try {
      await brightnessController!.setApplicationScreenBrightness(value.clamp(0.0, 1.0).toDouble());
    } catch (error, stackTrace) {
      log('Set brightness failed', name: 'VideoController.Brightness', error: error, stackTrace: stackTrace);
    }
  }

  void enableController() {
    if (_isDisposed) return;
    // 只从隐藏态呼出时重新起算宽限期。不能在每次调用都重置：鼠标悬停 /
    // 触摸事件会高频调用这里，重置后 `canTapToHideController` 永远为 false，
    // 表现就是点画面再也收不起控制栏，只能等 8 秒自动隐藏。
    if (!showController.value) {
      _controllerShownAtMs = _controllerIdleClock.elapsedMilliseconds;
    }
    showController.value = true;
    _armControllerHide();
  }

  /// 退出全屏展示态时解除控制栏锁定。
  ///
  /// 锁定按钮只在全屏可见；如果带着锁定状态退出全屏，顶栏和底栏会一直被
  /// `showLocked` 压住，而解锁入口已经隐藏，表现就是「怎么点画面都不出控制栏」。
  void resetControllerLock() {
    if (_isDisposed) return;
    if (showLocked.value) showLocked.value = false;
  }

  /// 控制栏这一次已经亮了多久。用于区分「叫出控制栏的第一次点击」和
  /// 「控制栏稳定显示时收回它的第二次点击」。
  Duration get controllerVisibleFor {
    if (!showController.value) return Duration.zero;
    final int? shownAt = _controllerShownAtMs;
    if (shownAt == null) return _controllerRevealGrace;
    return Duration(milliseconds: _controllerIdleClock.elapsedMilliseconds - shownAt);
  }

  /// 控制栏是否稳定显示到可以响应「点画面收回」。
  bool get canTapToHideController => showController.value && controllerVisibleFor >= _controllerRevealGrace;

  void _armControllerHide() {
    if (_isDisposed) return;
    if (!_isMouseOverController && !_isMouseOverPlayer) {
      _controllerIdleClock.start();
      _controllerHideDeadlineMs = _controllerIdleClock.elapsedMilliseconds + _controllerHideDelay.inMilliseconds;
      showControllerTimer ??= Timer(_controllerHideDelay, _handleControllerHideDeadline);
    }
  }

  void _handleControllerHideDeadline() {
    showControllerTimer = null;
    if (_isDisposed || _isMouseOverController || _isMouseOverPlayer) return;
    final deadline = _controllerHideDeadlineMs;
    if (deadline == null) return;
    final remainingMs = deadline - _controllerIdleClock.elapsedMilliseconds;
    if (remainingMs > 0) {
      showControllerTimer = Timer(Duration(milliseconds: remainingMs), _handleControllerHideDeadline);
      return;
    }
    _controllerHideDeadlineMs = null;
    _controllerShownAtMs = null;
    showController.value = false;
  }

  void stopHideController() {
    showControllerTimer?.cancel();
    showControllerTimer = null;
    _controllerHideDeadlineMs = null;
  }

  void onMouseEnterController([Object? owner]) {
    if (_isDisposed || !_controlHoverOwners.add(owner ?? _legacyControlHoverOwner)) return;
    stopHideController();
    showController.value = true;
  }

  void onMouseExitController([Object? owner]) {
    if (_isDisposed || !_controlHoverOwners.remove(owner ?? _legacyControlHoverOwner)) return;
    // Unmount can occur during build. Re-arm without publishing Rx changes,
    // and never release another mounted control bar's hover ownership.
    _armControllerHide();
  }

  void onMouseEnterPlayer() {
    _isMouseOverPlayer = true;
    showController.value = true;
    stopHideController();
  }

  void onMouseHoverPlayer() {
    _isMouseOverPlayer = false;
    // Pointer hover can fire hundreds of times per second on high polling-rate
    // mice. Extend one monotonic deadline instead of cancelling and allocating
    // a Timer for every event.
    enableController();
  }

  void onMouseExitPlayer() {
    _isMouseOverPlayer = false;
    enableController();
  }

  void toggleController() {
    if (showController.value) {
      showController.value = false;
      _controllerShownAtMs = null;
      stopHideController();
    } else {
      enableController();
    }
  }

  void updateDanmaku() {
    final settings = SettingsService.to.danmaku;
    final resolvedFps = settings.danmakuAutoFps.v
        ? settings.resolvedDanmakuFps(refreshRateMode: SettingsService.to.app.refreshRateMode)
        : danmakuFps.value.clamp(30, 240).toInt();
    danmakuController.updateConfig(
      BarrageConfig(
        // Dispatching at 16 ms allowed up to 60 new paragraphs per second on
        // busy rooms. A 50 ms admission interval plus the adaptive renderer
        // cap bounds paragraph layout, paint pressure and heat.
        emitInterval: 0.05,
        fontSize: danmakuFontSize.value,
        area: danmakuArea.value,
        topAreaDistance: danmakuTopArea.value,
        bottomAreaDistance: danmakuBottomArea.value,
        baseSpeed: danmakuSpeed.value,
        opacity: danmakuOpacity.value,
        fontWeight: FontWeight(danmakuFontWeight.value),
        strokeWidth: danmakuFontBorder.value,
        showStroke: enableDanmakuStroke.value,
        noEmojiMode: noEmojiMode.value,
        fps: resolvedFps,
        realtimeMode: danmakuMassMode.value,
        maxVisibleCount: settings.maxVisibleCountForCap(DanmakuSettingsController.mainMaxVisibleCount),
        maxPendingCount: 120,
        maxPendingAge: const Duration(seconds: 5),
        barragePoolMaxSize: 72,
        pictureCacheMaxSize: 96,
        textCacheMaxSize: 320,
        trackHeight: (danmakuFontSize.value * 1.55).clamp(24.0, 64.0).toDouble(),
        emojiSize: (danmakuFontSize.value * 1.3).clamp(16.0, 48.0).toDouble(),
      ),
    );
  }

  void sendDanmaku(LiveMessage msg) {
    _danmakuManager.sendDanmaku(msg, _playerManager.isPlayingNow, _playerManager.isCompactModeActive);
  }

  int retractDanmaku(bool Function(LiveMessage message) predicate) {
    return _danmakuManager.controller.retractWhere(
      (item) => predicate(
        LiveMessage(
          type: LiveMessageType.chat,
          userName: item.userName ?? '',
          userId: item.userId ?? '',
          messageId: item.id ?? '',
          message: item.content,
          color: LiveMessageColor.white,
        ),
      ),
    );
  }

  bool handleDanmakuPointer(Offset globalPosition, {required bool longPress}) {
    final renderObject = danmuKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return false;
    final localPosition = renderObject.globalToLocal(globalPosition);
    if (localPosition.dx < 0 ||
        localPosition.dy < 0 ||
        localPosition.dx > renderObject.size.width ||
        localPosition.dy > renderObject.size.height) {
      return false;
    }
    return _danmakuManager.handlePointer(localPosition, longPress: longPress);
  }

  /// Tap-and-hold on a barrage pins it in place. Called from the long-press
  /// start; the matching end/cancel releases every held message.
  void pauseDanmakuAt(Offset globalPosition) {
    final renderObject = danmuKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return;
    final localPosition = renderObject.globalToLocal(globalPosition);
    if (localPosition.dx < 0 ||
        localPosition.dy < 0 ||
        localPosition.dx > renderObject.size.width ||
        localPosition.dy > renderObject.size.height) {
      return;
    }
    _danmakuHeld = _danmakuManager.pauseDanmakuAt(localPosition) != null;
  }

  /// Releases messages pinned by [pauseDanmakuAt].
  void resumeHeldDanmaku() {
    if (!_danmakuHeld) return;
    _danmakuHeld = false;
    _danmakuManager.resumeHeldDanmaku();
  }

  bool _danmakuHeld = false;

  void clearPipDanmaku() => pipDanmakuController.clear();

  void clearDanmaku() {
    danmakuController.resume();
    pipDanmakuController.resume();
    danmakuController.clear();
    pipDanmakuController.clear();
  }

  Future<void> loadFullChannelSchedule(String? epgId) async {
    final loadEpoch = ++_epgLoadEpoch;
    if (_isDisposed) return;
    final normalizedEpgId = epgId?.trim() ?? '';
    final sourceId = IptvSettingsController.to.selectedSourceId.v.trim();
    scheduleLoadFailed.value = false;
    if (normalizedEpgId.isEmpty || sourceId.isEmpty) {
      scheduleLoading.value = false;
      currentChannelSchedule.clear();
      hasScrolledToLive = false;
      return;
    }
    scheduleLoading.value = true;
    currentChannelSchedule.clear();
    hasScrolledToLive = false;

    final now = DateTime.now();
    final startTime = now.subtract(const Duration(days: _epgLookBackDays));
    final endTime = now.add(const Duration(days: _epgLookForwardDays));

    try {
      final loader = _loadEpgProgrammes;
      final programmes = loader == null
          ? await _fetchEpgProgrammes(sourceId: sourceId, epgId: normalizedEpgId, start: startTime, end: endTime)
          : await loader(sourceId: sourceId, epgId: normalizedEpgId, start: startTime, end: endTime);
      if (!_isEpgLoadCurrent(loadEpoch, sourceId)) return;
      currentChannelSchedule.value = programmes;
      _logEpgLoadSuccess(programmes.length);
    } catch (e, stackTrace) {
      if (!_isEpgLoadCurrent(loadEpoch, sourceId)) return;
      scheduleLoadFailed.value = true;
      _logEpgLoadError(e, stackTrace);
    } finally {
      if (!_isDisposed && loadEpoch == _epgLoadEpoch) {
        scheduleLoading.value = false;
      }
    }
  }

  bool claimInitialScheduleScroll(int liveIndex) {
    if (liveIndex < 0 || hasScrolledToLive) return false;
    hasScrolledToLive = true;
    return true;
  }

  bool _isEpgLoadCurrent(int loadEpoch, String sourceId) {
    return !_isDisposed &&
        loadEpoch == _epgLoadEpoch &&
        IptvSettingsController.to.selectedSourceId.v.trim() == sourceId;
  }

  Future<List<database.EpgProgramme>> _fetchEpgProgrammes({
    required String sourceId,
    required String epgId,
    required DateTime start,
    required DateTime end,
  }) async {
    final db = _dbService?.db;
    if (db == null) return [];
    final resolved = await db.resolveEpgChannelId(sourceId, epgId);
    if (resolved == null) return [];
    return db.getProgrammes(epgChannelId: resolved, start: start, end: end);
  }

  void _logEpgLoadSuccess(int count) {
    debugPrint(
      "📅 [EPG Matrix] Loaded $count total program rows spanning the (-${_epgLookBackDays}d to +${_epgLookForwardDays}d) timeline.",
    );
  }

  void _logEpgLoadError(Object error, StackTrace stackTrace) {
    debugPrint("❌ EPG Schedule Loading Failure: $error");
    log('EPG load error', error: error, stackTrace: stackTrace);
  }

  String generateCatchupUrl({
    required String originalUrl,
    required database.EpgProgramme programme,
    CatchupUrlType type = CatchupUrlType.default_,
    DateTime? now,
  }) {
    return buildIptvCatchupUrl(
      originalUrl: originalUrl,
      start: programme.start,
      stop: programme.stop,
      type: type,
      now: now,
      mode: room.catchUpMode,
      source: room.catchUpSource,
      correctionHours: room.catchUpCorrectionHours,
      catchupId: programme.catchupId,
    );
  }

  Future<IptvProgrammeSelectionResult> onProgrammeTapped(
    database.EpgProgramme programme, {
    DateTime? now,
    VoidCallback? closeSchedule,
    ValueChanged<String>? showMessage,
  }) async {
    if (catchUpSwitching.value) return IptvProgrammeSelectionResult.busy;
    final actionTime = now ?? DateTime.now();
    final phase = classifyIptvProgramme(start: programme.start, stop: programme.stop, now: actionTime);
    final notify = showMessage ?? ToastUtil.show;

    if (phase == IptvProgrammePhase.scheduled) {
      notify(i18n('program_scheduled_hint'));
      return IptvProgrammeSelectionResult.scheduled;
    }

    if (phase == IptvProgrammePhase.live) {
      return returnToLive(closeSchedule: closeSchedule, showMessage: showMessage);
    }

    final availability = evaluateIptvCatchupAvailability(
      programmeStop: programme.stop,
      now: actionTime,
      mode: room.catchUpMode,
      source: room.catchUpSource,
      days: room.catchUpDays,
      catchupId: programme.catchupId,
    );
    if (availability != IptvCatchupAvailability.available) {
      notify(i18n('catchup_unavailable'));
      return IptvProgrammeSelectionResult.catchupUnavailable;
    }

    final originalUrl = room.link?.trim() ?? '';
    if (originalUrl.isEmpty) {
      notify(i18n('invalid_play_url'));
      return IptvProgrammeSelectionResult.invalidUrl;
    }

    late final String catchupUrl;
    try {
      catchupUrl = generateCatchupUrl(
        originalUrl: originalUrl,
        programme: programme,
        type: CatchupUrlType.playseek,
        now: actionTime,
      );
    } on FormatException {
      notify(i18n('invalid_play_url'));
      return IptvProgrammeSelectionResult.invalidUrl;
    } on ArgumentError {
      notify(i18n('invalid_play_url'));
      return IptvProgrammeSelectionResult.invalidUrl;
    } on UnsupportedError {
      notify(i18n('catchup_unavailable'));
      return IptvProgrammeSelectionResult.catchupUnavailable;
    }

    catchUpSwitching.value = true;
    _closeSchedule(closeSchedule);
    try {
      final switchResult = await _reloadWithCatchup(catchupUrl, programme);
      if (switchResult == IptvPlaybackSwitchResult.superseded) {
        return IptvProgrammeSelectionResult.superseded;
      }
      if (switchResult == IptvPlaybackSwitchResult.failed) {
        notify(i18n('play_video_failed'));
        return IptvProgrammeSelectionResult.failed;
      }
      notify('${i18n('playing_catchup')}: ${programme.title}');
      return IptvProgrammeSelectionResult.catchupStarted;
    } catch (error, stackTrace) {
      log('IPTV catch-up switch failed', name: 'VideoController', error: error, stackTrace: stackTrace);
      notify(i18n('play_video_failed'));
      return IptvProgrammeSelectionResult.failed;
    } finally {
      catchUpSwitching.value = false;
    }
  }

  Future<IptvProgrammeSelectionResult> returnToLive({
    VoidCallback? closeSchedule,
    ValueChanged<String>? showMessage,
  }) async {
    if (catchUpSwitching.value) return IptvProgrammeSelectionResult.busy;
    if (!room.isCatchUpActive) {
      _closeSchedule(closeSchedule);
      return IptvProgrammeSelectionResult.live;
    }
    if ((room.link?.trim() ?? '').isEmpty) {
      (showMessage ?? ToastUtil.show)(i18n('invalid_play_url'));
      return IptvProgrammeSelectionResult.invalidUrl;
    }

    catchUpSwitching.value = true;
    _closeSchedule(closeSchedule);
    final notify = showMessage ?? ToastUtil.show;
    try {
      final switchResult = await _reloadWithLive();
      if (switchResult == IptvPlaybackSwitchResult.superseded) {
        return IptvProgrammeSelectionResult.superseded;
      }
      if (switchResult == IptvPlaybackSwitchResult.failed) {
        notify(i18n('play_video_failed'));
        return IptvProgrammeSelectionResult.failed;
      }
      notify(i18n('returned_to_live'));
      return IptvProgrammeSelectionResult.live;
    } catch (error, stackTrace) {
      log('IPTV return-to-live switch failed', name: 'VideoController', error: error, stackTrace: stackTrace);
      notify(i18n('play_video_failed'));
      return IptvProgrammeSelectionResult.failed;
    } finally {
      catchUpSwitching.value = false;
    }
  }

  void _closeSchedule(VoidCallback? closeSchedule) {
    if (closeSchedule != null) {
      closeSchedule();
      return;
    }
    final context = Get.context;
    if (context != null && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  Future<IptvPlaybackSwitchResult> _reloadWithCatchup(String catchupUrl, database.EpgProgramme programme) async {
    clearListener();
    await _playerManager.close();
    await destory();
    return _livePlayController.startCatchUp(
      catchUpUrl: catchupUrl,
      startTime: programme.start.millisecondsSinceEpoch,
      endTime: programme.stop.millisecondsSinceEpoch,
    );
  }

  Future<IptvPlaybackSwitchResult> _reloadWithLive() async {
    clearListener();
    await _playerManager.close();
    await destory();
    return _livePlayController.returnToLive();
  }

  Future<void> toggleAudioOnly() async {
    if (audioModeSwitching.value) return;
    audioModeSwitching.value = true;
    try {
      // The controls can become visible while the room's native open Future is
      // still finishing. Let that initial source/track selection settle first,
      // otherwise its stale `audioOnly` argument can overwrite this tap.
      final activeSession = _playerManager.hasActivePlaybackSession(room);
      if (!activeSession) {
        await initialization.timeout(_playerManager.audioModeSwitchTimeout);
      }
      if (_isDisposed) return;
      await onAudioOnlyChanged?.call(!isAudioOnly);
    } catch (error, stackTrace) {
      log('Audio mode action failed: $error', name: 'VideoController', error: error, stackTrace: stackTrace);
      if (!_isDisposed) {
        ToastUtil.show(i18n('error_lifecycle'));
      }
    } finally {
      audioModeSwitching.value = false;
    }
  }

  Future<void> refresh() async {
    _livePlayController.invalidateRoomLoad();
    clearListener();
    await _playerManager.close();
    await destory();
    await _livePlayController.onInitPlayerState(reloadDataType: ReloadDataType.refresh);
  }

  Future<void> changeLine() async {
    _livePlayController.invalidateRoomLoad();
    clearListener();
    await _playerManager.close();
    await destory();
    await _livePlayController.onInitPlayerState(reloadDataType: ReloadDataType.changeLine, line: currentLineIndex);
  }

  void clearListener() {
    _acceptSourceCommits = false;
    final listenersToRemove = _subscriptions
        .where(
          (s) =>
              s is StreamSubscription<PlayerException> ||
              s is StreamSubscription<bool> ||
              s is StreamSubscription<PlaybackSourceCommitSnapshot>,
        )
        .toList();

    for (final sub in listenersToRemove) {
      sub.cancel();
      _subscriptions.remove(sub);
    }
  }

  void debounceListen(Function? func, [int delay = 1000]) {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(Duration(milliseconds: delay), () {
      _debounceTimer = null;
      func?.call();
    });
  }

  Future<void> exitFullScreen() async {
    resetControllerLock();
    await exitFullscreenWithOrientationRestore(
      state: _fullscreenOrientationRestore,
      exitFullscreen: WindowService().doExitFullScreen,
      restorePortrait: WindowService().verticalScreen,
      releaseOrientation: WindowService().followSystemOrientation,
    );
    GlobalPlayerService.instance.player.isSystemFullscreen.value = false;
  }

  bool _fullscreenTransitioning = false;

  Future<void> toggleFullScreen() async {
    plTrace(
      '[fullscreen] toggle transitioning=$_fullscreenTransitioning '
      'system=${GlobalPlayerService.instance.player.isSystemFullscreen.value} mode=${_livePlayController.state.value.ui.screenMode}',
    );
    if (_fullscreenTransitioning) return;
    _fullscreenTransitioning = true;
    showLocked.value = false;
    stopHideController();

    _controllerTransitionTimer?.cancel();
    _controllerTransitionTimer = Timer(_controllerHideDelay, () {
      _controllerTransitionTimer = null;
      enableController();
    });

    GlobalPlayerService.instance.player.isWindowFullscreen.value = false;

    try {
      if (GlobalPlayerService.instance.player.isSystemFullscreen.value) {
        _livePlayController.setNormalScreen();
        await exitFullScreen();
      } else {
        _livePlayController.setFullScreen();
        await enterFullScreen();
      }
      enableController();
    } finally {
      _fullscreenTransitioning = false;
    }
  }

  /// Double-tap on the video. A portrait live source that qualifies for the
  /// portrait panel fullscreen enters (and leaves) that mode, like the
  /// downward swipe; entering the regular fullscreen squeezed the landscape
  /// control row into the portrait width (upstream #886).
  Future<void> toggleFullScreenFromGesture() async {
    if (_livePlayController.state.value.ui.screenMode == VideoMode.portraitFullscreen) {
      return exitPortraitFullScreen();
    }
    final settings = _settingsService.player;
    if (!GlobalPlayerService.instance.player.isSystemFullscreen.value &&
        _livePlayController.state.value.ui.screenMode == VideoMode.normal &&
        canEnterPortraitPanelFullscreen(
          isPortraitSource: _playerManager.isVerticalVideo.value,
          adaptationEnabled: settings.enablePortraitStreamAdaptation.v,
          adaptiveHeightEnabled: settings.portraitAdaptiveHeight.v,
          compatibilityLayout: settings.portraitLayoutMode == PortraitLayoutMode.compatibility,
          mobilePlatform: Platform.isAndroid,
        )) {
      return enterPortraitFullScreen();
    }
    return toggleFullScreen();
  }

  Future<void> enterFullScreen({bool forceLandscape = false}) async {
    // HarmonyOS 也是移动端：方向锁与退出回竖屏都要参与，否则点全屏只进
    // 沉浸模式而不旋转（WindowService 已按 PlatformUtils.isMobile 处理 ohos）。
    final isMobile = pure_platform.PlatformUtils.isMobile;
    _fullscreenOrientationRestore.begin(restorePortraitOnExit: isMobile && forceLandscape);
    // 沉浸式切换失败（例如内核未注册对应平台驱动）不应连带吞掉方向锁：
    // 布局已经切进全屏，方向不转正是用户看到"点全屏不横屏"的直接原因。
    try {
      await WindowService().doEnterFullScreen();
    } catch (error, stackTrace) {
      log('enterFullScreen: system fullscreen failed', name: 'VideoController', error: error, stackTrace: stackTrace);
    }
    GlobalPlayerService.instance.player.isSystemFullscreen.value = true;

    // Desktop full screen is already handled by window_manager above. Calling
    // landScape there issued a second setFullScreen(true) while the first
    // native transition was still running, producing inconsistent work-area
    // bounds on Windows systems with a side taskbar.
    if (pure_platform.PlatformUtils.isMobile) {
      if (forceLandscape) {
        await WindowService().landScape();
      } else {
        await applyFullscreenOrientationPolicy();
      }
    }
  }

  /// Explicit landscape-fullscreen action for a portrait live room.
  ///
  /// This is intentionally a one-shot presentation action rather than a
  /// settings mutation: users keep their preferred automatic policy while the
  /// visible room control can always request a conventional landscape view.
  Future<void> enterLandscapeFullScreen() async {
    if (_fullscreenTransitioning) return;
    _fullscreenTransitioning = true;
    showLocked.value = false;
    stopHideController();
    GlobalPlayerService.instance.player.isWindowFullscreen.value = false;
    try {
      _livePlayController.setFullScreen();
      await enterFullScreen(forceLandscape: true);
      enableController();
    } finally {
      _fullscreenTransitioning = false;
    }
  }

  /// Enters the panel-dismiss fullscreen used only by a trusted portrait live
  /// source on Android phones. It bypasses the user's ordinary fullscreen
  /// orientation preference because the downward gesture explicitly requests
  /// a portrait presentation rather than the conventional landscape action.
  Future<void> enterPortraitFullScreen() async {
    final settings = _settingsService.player;
    if (_fullscreenTransitioning ||
        _livePlayController.state.value.ui.screenMode != VideoMode.normal ||
        GlobalPlayerService.instance.player.isSystemFullscreen.value ||
        !canEnterPortraitPanelFullscreen(
          isPortraitSource: _playerManager.isVerticalVideo.value,
          adaptationEnabled: settings.enablePortraitStreamAdaptation.v,
          adaptiveHeightEnabled: settings.portraitAdaptiveHeight.v,
          compatibilityLayout: settings.portraitLayoutMode == PortraitLayoutMode.compatibility,
          mobilePlatform: Platform.isAndroid,
        )) {
      return;
    }
    _fullscreenTransitioning = true;
    showLocked.value = false;
    stopHideController();
    GlobalPlayerService.instance.player.isWindowFullscreen.value = false;
    try {
      _livePlayController.setPortraitFullScreen();
      await WindowService().doEnterFullScreen();
      final stillEligible = canEnterPortraitPanelFullscreen(
        isPortraitSource: _playerManager.isVerticalVideo.value,
        adaptationEnabled: settings.enablePortraitStreamAdaptation.v,
        adaptiveHeightEnabled: settings.portraitAdaptiveHeight.v,
        compatibilityLayout: settings.portraitLayoutMode == PortraitLayoutMode.compatibility,
        mobilePlatform: Platform.isAndroid,
      );
      if (_livePlayController.state.value.ui.screenMode != VideoMode.portraitFullscreen || !stillEligible) {
        _livePlayController.setNormalScreen();
        await exitFullScreen();
        return;
      }
      GlobalPlayerService.instance.player.isSystemFullscreen.value = true;
      await WindowService().verticalScreen();
      enableController();
    } finally {
      _fullscreenTransitioning = false;
    }
  }

  Future<void> exitPortraitFullScreen() async {
    if (_fullscreenTransitioning || _livePlayController.state.value.ui.screenMode != VideoMode.portraitFullscreen) {
      return;
    }
    _fullscreenTransitioning = true;
    try {
      _livePlayController.setNormalScreen();
      await exitFullScreen();
      enableController();
    } finally {
      _fullscreenTransitioning = false;
    }
  }

  Future<void> applyFullscreenOrientationPolicy() async {
    if (_isDisposed ||
        !GlobalPlayerService.instance.player.isSystemFullscreen.value ||
        !pure_platform.PlatformUtils.isMobile) {
      return;
    }
    if (_livePlayController.state.value.ui.screenMode == VideoMode.portraitFullscreen) {
      if (!_playerManager.isVerticalVideo.value) {
        await exitPortraitFullScreen();
      } else {
        await WindowService().verticalScreen();
      }
      return;
    }
    switch (_settingsService.player.portraitFullscreenPolicy) {
      case PortraitFullscreenPolicy.followSource:
        if (_playerManager.isVerticalVideo.value) {
          await WindowService().verticalScreen();
        } else {
          await WindowService().landScape();
        }
      case PortraitFullscreenPolicy.followSystem:
        await WindowService().followSystemOrientation();
      case PortraitFullscreenPolicy.landscape:
        await WindowService().landScape();
    }
  }

  void toggleWindowFullScreen() {
    showLocked.value = false;
    stopHideController();

    _controllerTransitionTimer?.cancel();
    _controllerTransitionTimer = Timer(_controllerHideDelay, () {
      _controllerTransitionTimer = null;
      enableController();
    });

    if (GlobalPlayerService.instance.player.isWindowFullscreen.value) {
      _livePlayController.setNormalScreen();
      GlobalPlayerService.instance.player.isWindowFullscreen.value = false;
    } else {
      _livePlayController.setWidescreen();
      GlobalPlayerService.instance.player.isWindowFullscreen.value = true;
    }
    GlobalPlayerService.instance.player.isSystemFullscreen.value = false;
    enableController();
  }

  void setVideoFit(int index) {
    _playerManager.changeVideoFit(index);
  }

  Future<void> destory() async {
    if (_resourcesDestroyed) return;
    _resourcesDestroyed = true;

    if (allowScreenKeepOn) await WakelockPlus.disable();
  }

  bool _resourcesDestroyed = false;

  // ---------------------------------------------------------------------------
  // PlayerUiController: what the shared Core player surface drives.
  //
  // The room has no transport of its own to invent here — a live stream has no
  // duration and no speed — so these forward to the facade that already owns
  // playback and to the platform brightness/volume the room already used. The
  // point of the interface is that the gesture layer, the progress bar and the
  // "leave the picture" control live once, in Core, instead of twice.
  // ---------------------------------------------------------------------------

  PlayerHandle? get _uiHandle => _playerManager.handle;

  @override
  bool get uiIsPlaying => _playerManager.isPlayingNow;

  @override
  Duration get uiPosition => _uiHandle?.position ?? Duration.zero;

  /// A live stream reports no length, which is what makes a shared progress bar
  /// fall back to "live" instead of drawing an empty track.
  @override
  Duration get uiDuration => Duration.zero;

  @override
  double get uiRate => _uiHandle?.rate ?? 1;

  @override
  Future<void> uiPlay() async {
    if (!_playerManager.isPlayingNow) await _playerManager.togglePlayPause();
  }

  @override
  Future<void> uiPause() async {
    if (_playerManager.isPlayingNow) await _playerManager.togglePlayPause();
  }

  /// Seeking a live stream is a reconnect, not a scrub; the room's own quality
  /// and line controls are the supported way to change what is playing.
  @override
  Future<void> uiSeekTo(Duration position) async {}

  @override
  Future<void> uiSetRate(double rate) async {}

  @override
  Future<bool> uiRequestExit() async {
    if (GlobalPlayerService.instance.player.isWindowFullscreen.value) {
      toggleWindowFullScreen();
      return true;
    }
    await toggleFullScreen();
    return true;
  }

  @override
  Future<double?> uiVolume() => volume();

  @override
  Future<void> uiSetVolume(double value) async {
    if (_settingsService.vol.forceMute) {
      // 固定静音下音量手势不改变任何状态：既不动系统媒体音量，
      // 也不让手势 HUD 显示一个实际听不到的数值。
      currentVolume.value = 0.0;
      return;
    }
    await setVolume(value);
  }

  @override
  Future<double?> uiBrightness() async {
    if (!PlatformHelper.supportsBrightness) return null;
    try {
      return await brightness();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> uiSetBrightness(double value) => setBrightness(value);

  @override
  bool get uiSupportsBrightnessGesture => PlatformHelper.supportsBrightness;

  /// The room's own danmaku surface: the pool this controller owns, drawn by the
  /// shared renderer with the room's overrides.
  @override
  Widget? buildDanmakuSurface(BuildContext context) => PlayerDanmakuSurface(
    key: danmuKey,
    controller: danmakuController,
    settings: this,
    isVerticalVideo: _playerManager.isVerticalVideo.value,
  );

  @override
  void dispose() {
    if (_isDisposed) return;
    _epgLoadEpoch++;
    _setStatus(PlayerStatus.disposed);

    _playerManager.detachVideoController(this);
    _danmakuManager.dispose();
    _cancelAllTimers();
    scheduleScrollController.dispose();
    _controlHoverOwners.clear();
    _isMouseOverPlayer = false;
    unawaited(_disposeAsync());

    super.dispose();
  }

  Future<void> _disposeAsync() async {
    await _cancelAllSubscriptions();
    await destory();
  }

  Timer? showControllerTimer;
  final Stopwatch _controllerIdleClock = Stopwatch();
  int? _controllerHideDeadlineMs;

  /// 控制栏本轮的亮起时刻（与 [_controllerIdleClock] 同一时间基）。
  ///
  /// 进房时 [showController] 默认就是显示态，这里给 0 让它从第一帧开始正常
  /// 走 1.5 秒宽限期；否则 null 会被当成整段宽限期，第一次点画面反而先收起。
  int? _controllerShownAtMs = 0;
  final _controlHoverOwners = <Object>{};
  final _legacyControlHoverOwner = Object();
  bool get _isMouseOverController => _controlHoverOwners.isNotEmpty;
  bool _isMouseOverPlayer = false;
  Timer? _defaultFullscreenTimer;
  Timer? _controllerTransitionTimer;
  Timer? _debounceTimer;
  Timer? _hideVolumeTimer;
}
