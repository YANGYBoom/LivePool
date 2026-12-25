import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/platform_utils.dart';
import 'package:livepool/domains/live/presentation/playback/states/ui_state.dart';
import 'package:livepool/core/player/core/portrait_stream_support.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/danmaku/danmaku_tab.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/layout/live_play_video.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/picture_cover.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/layout/live_play_header.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/layout/live_play_room_info.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/layout/web_fullscreen_button.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/live_play_controller.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/resolution_selector/resolutions_row.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/layout/portrait_fullscreen_interaction.dart';
import 'package:livepool/domains/live/domain/global_player_service.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';

enum LivePlayNormalLayoutKind { portraitStack, landscapeStack, desktopSplit }

/// Width up to which the room stacks video above the danmaku panel.
const double livePlayPortraitStackMaxWidth = 680;

/// Picks the page split topology from the current window state together with
/// the live source's own orientation.
///
/// A phone-sized window always keeps the single stacked column. A large window
/// keeps the side-by-side panel only for a portrait programme: a landscape
/// programme leaves most of that panel's height unused, so it stacks the same
/// way a folded phone does. The orientation comes from the decoded frame size,
/// never from the device's physical rotation, and the window width is the only
/// window-state signal available (the repository has no hinge/fold API).
LivePlayNormalLayoutKind resolveLivePlayNormalLayout({
  required double width,
  required bool isPortraitSource,
  bool splitBySourceOrientation = false,
}) {
  if (width <= livePlayPortraitStackMaxWidth) return LivePlayNormalLayoutKind.portraitStack;
  if (splitBySourceOrientation && !isPortraitSource) return LivePlayNormalLayoutKind.landscapeStack;
  return LivePlayNormalLayoutKind.desktopSplit;
}

/// Height of the video area in「兼容 16:9」mode.
///
/// v3.1.2 computed `min(width / sourceAspectRatio, 0.6 * availableHeight)`:
/// the source's own aspect decides the height while the danmaku list keeps at
/// least 40% of the page. The "约 6:4" in Issue #927 is that 0.6 ceiling, not a
/// fixed container ratio — a landscape source therefore still gets its plain
/// 16:9 box, and the picture is never cropped to fill the area.
@visibleForTesting
double resolveCompatibilityVideoHeight({
  required double availableWidth,
  required double availableHeight,
  required double sourceAspectRatio,
  double danmakuShare = 0.4,
  double resolutionReserve = 56,
  double fallbackAspectRatio = 16 / 9,
}) {
  if (!availableWidth.isFinite || availableWidth <= 0) return 0;
  final ratio = sourceAspectRatio.isFinite && sourceAspectRatio > 0 ? sourceAspectRatio : fallbackAspectRatio;
  final preferred = availableWidth / ratio;
  if (!availableHeight.isFinite || availableHeight <= 0) return preferred;
  final cap = availableHeight * (1 - danmakuShare.clamp(0.0, 1.0));
  // Degenerate bounds must not push the quality row and the danmaku list out
  // of the page: the fixed siblings always keep their reserve.
  final ceiling = (availableHeight - resolutionReserve).clamp(0.0, availableHeight);
  return preferred < cap ? preferred.clamp(0.0, ceiling) : cap.clamp(0.0, ceiling);
}

/// Height of the video area in the stacked phone layout for [mode].
///
/// The room no longer exposes a draggable danmaku sheet, so the share of the
/// page each part owns is decided once, here:
/// - the video is laid out from the source's own aspect (a 9:16 programme is
///   never cropped into a 16:9 letterbox), and
/// - the danmaku list keeps a guaranteed floor, so a tall video can never
///   starve it.
///
/// `兼容 16:9` keeps its own rule ([resolveCompatibilityVideoHeight]); it never
/// reaches this function.
@visibleForTesting
double resolvePortraitStackVideoHeight({
  required double availableWidth,
  required double availableHeight,
  required double sourceAspectRatio,
  required PortraitLayoutMode mode,
  double resolutionReserve = 0,
  double minimumDanmakuHeight = 140,
  double fallbackAspectRatio = 16 / 9,
}) {
  if (!availableWidth.isFinite || availableWidth <= 0) return 0;
  final ratio = sourceAspectRatio.isFinite && sourceAspectRatio > 0 ? sourceAspectRatio : fallbackAspectRatio;
  final preferred = availableWidth / ratio;
  if (!availableHeight.isFinite || availableHeight <= 0) return preferred;

  // 沉浸模式把画面铺得更满，均衡模式给弹幕列表留得更多。
  final share = mode == PortraitLayoutMode.immersive ? 0.62 : 0.50;
  final cap = availableHeight * share;
  final usable = (availableHeight - (resolutionReserve.isFinite ? resolutionReserve : 0)).clamp(0.0, availableHeight);
  final listFloor = minimumDanmakuHeight.clamp(0.0, usable);
  final ceiling = (usable - listFloor).clamp(0.0, usable);
  return math.min(preferred, cap).clamp(0.0, ceiling).toDouble();
}

/// Stable normal-room composition shared by production and widget tests.
///
/// The video, quality selector and danmaku list must remain simultaneously
/// visible on a phone. Hiding them behind a full-surface flip/drawer makes a
/// normal room indistinguishable from fullscreen and leaves no discoverable
/// interaction surface.
class LivePlayNormalLayout extends StatelessWidget {
  const LivePlayNormalLayout({
    super.key,
    required this.video,
    required this.resolution,
    required this.danmaku,
    this.info,
    this.showPanel = true,
    this.showDanmaku = true,
    this.isPortraitSource = false,
    this.sourceAspectRatio = 16 / 9,
    this.portraitLayoutMode = PortraitLayoutMode.balanced,
    this.splitBySourceOrientation = false,
    this.landscapeDanmakuHeight = defaultLandscapeDanmakuHeight,
    this.webFullscreen = false,
  });

  /// Default floor for the danmaku list in the stacked landscape topology.
  static const double defaultLandscapeDanmakuHeight = 220;

  /// Smallest list the stacked landscape topology will leave usable, even when
  /// the configured floor is smaller or the page is very short.
  static const double minimumLandscapeDanmakuHeight = 96;

  /// Width the side panel keeps in the portrait-source split.
  static const double minimumDesktopSplitPanelWidth = 240;

  final Widget video;
  final Widget resolution;
  final Widget danmaku;

  /// Optional title/introduction block shown between the video and the
  /// controls in the stacked phone layout.
  final Widget? info;
  final bool showPanel;

  /// 是否给弹幕面板留位置。
  ///
  /// 网页播放（小心心这类只有自建 RTC 播放器的平台）没有原生弹幕源：面板里
  /// 只能画一张「这个平台在网页里播，不提供弹幕」的空态卡片，白占下半屏，
  /// 用户要的是一块能看又能点的画面。此时直接把整个面板从页面里去掉，腾出
  /// 来的高度全部交给视频区 —— 空态提示换成了画面本身，比一张卡片有用。
  final bool showDanmaku;

  final bool isPortraitSource;
  final double sourceAspectRatio;
  final PortraitLayoutMode portraitLayoutMode;

  /// Whether a large window may choose its split topology from the source
  /// orientation. Enabled on Android only, so the desktop player keeps its
  /// long-standing side panel.
  final bool splitBySourceOrientation;

  /// Height reserved for the danmaku list under a stacked landscape source.
  ///
  /// The video keeps the remaining height, so a wide-and-short window (an
  /// unfolded foldable rotated 90°) can no longer push the list to nothing.
  final double landscapeDanmakuHeight;

  /// 网页全屏：页面外壳全部让位给画面。
  ///
  /// 为 true 时只保留视频区：信息块、清晰度行（以及可能存在的弹幕面板）都不
  /// 再排。结构必须与常态完全一致（同一个 Column、同一个 Expanded），只靠
  /// 省略尾部的兄弟节点来腾空间 —— 视频区的 Element 位置不变，内嵌 WebView
  /// 的 State 才能保住，网页不会因为切一次全屏而重新加载。
  final bool webFullscreen;

  /// Source aspect with a safe fallback for unknown or degenerate values.
  double get _sourceAspectRatio => sourceAspectRatio.isFinite && sourceAspectRatio > 0 ? sourceAspectRatio : 16 / 9;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!showPanel) {
          return Align(
            key: const ValueKey('live-play-video-only-layout'),
            alignment: Alignment.topCenter,
            child: video,
          );
        }
        // 没有弹幕源的房间（网页播放）不排弹幕面板，也就没有「视频切成多高、
        // 列表留多少」这道计算：剩下多少高度就是画面多少高度。
        if (!showDanmaku || webFullscreen) return _buildFilledVideoStack(context, constraints);
        switch (resolveLivePlayNormalLayout(
          width: constraints.maxWidth,
          isPortraitSource: isPortraitSource,
          splitBySourceOrientation: splitBySourceOrientation,
        )) {
          case LivePlayNormalLayoutKind.portraitStack:
            return _buildPortraitStack(context, constraints);
          case LivePlayNormalLayoutKind.landscapeStack:
            // A landscape programme in a large window stacks like a folded
            // phone, but the list keeps a guaranteed floor so a rotated
            // unfolded window cannot starve it.
            return _buildLandscapeStack(context, constraints);
          case LivePlayNormalLayoutKind.desktopSplit:
            return _buildDesktopSplit(context, constraints);
        }
      },
    );
  }

  /// 网页播放的房间：没有弹幕面板，画面就是页面主体。
  ///
  /// 这里不给视频区算高度，也不套 16:9 框 —— 信息块和控制行占完各自那份之后，
  /// 剩下的高度整块交给画面。页面内的网页已经按 `object-fit: cover` 铺满它自己
  /// 的视口，把视口拉高就是把画面放大到铺满，于是屏幕上不再有一块「没有弹幕」
  /// 的空白卡片。
  ///
  /// 宽窗口同样不左右分屏：面板没有了，右边那半屏没有任何东西可放。
  Widget _buildFilledVideoStack(BuildContext context, BoxConstraints constraints) {
    return Column(
      key: const ValueKey('live-play-filled-video-stack'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          key: const ValueKey('live-play-filled-video'),
          child: ColoredBox(color: Colors.black, child: video),
        ),
        // 网页全屏只收掉视频下方的兄弟节点，视频区本身留在原位置不动。
        if (!webFullscreen) ...[
          if (info case final infoWidget?) _buildInfoBlock(context, infoWidget, constraints.maxHeight),
          resolution,
        ],
      ],
    );
  }

  /// 信息块 + 它的高度上限与横向约束。
  ///
  /// 两条堆叠路径（有弹幕面板 / 网页播放没有面板）共用这一份：上限按
  /// [maxExpandedRoomInfoHeight] 算，超出部分在块内滚动，永远不把相邻区域挤爆；
  /// 内层 `ConstrainedBox(minWidth == maxWidth)` 补回 `SingleChildScrollView`
  /// 纵向滚动时放弃的横向紧约束，否则整块会收缩到内容宽度被居中。
  Widget _buildInfoBlock(BuildContext context, Widget infoWidget, double availableHeight) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: maxExpandedRoomInfoHeight(
          reserve: livePlayRoomInfoReserve(context),
          availableHeight: availableHeight.isFinite ? availableHeight : 0,
        ),
      ),
      child: LayoutBuilder(
        builder: (context, inner) => SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: inner.maxWidth.isFinite ? inner.maxWidth : 0,
              maxWidth: inner.maxWidth,
            ),
            child: infoWidget,
          ),
        ),
      ),
    );
  }

  Widget _buildPortraitStack(BuildContext context, BoxConstraints constraints) {
    final controlsReserve = playbackControlsReserveForWidth(context, constraints.maxWidth, showAudience: true);
    final infoReserve = info == null ? 0.0 : livePlayRoomInfoReserve(context);
    if (portraitLayoutMode == PortraitLayoutMode.compatibility) {
      // 「兼容 16:9」owns the video height itself instead of falling back to a
      // fixed 16:9 box, which is what shrank a portrait programme into a
      // letterboxed strip after v3.1.3.
      return _buildStackedColumn(
        context,
        key: 'live-play-portrait-stack',
        videoArea: SizedBox(
          key: const ValueKey('live-play-compatibility-video'),
          width: constraints.maxWidth,
          height: resolveCompatibilityVideoHeight(
            availableWidth: constraints.maxWidth,
            availableHeight: constraints.maxHeight,
            sourceAspectRatio: sourceAspectRatio,
            resolutionReserve: controlsReserve + infoReserve,
          ),
          child: ColoredBox(color: Colors.black, child: video),
        ),
        // 展开后的高度上限按整页可用高度算，不能只看这一块自己的字号。
        availableHeight: constraints.maxHeight,
      );
    }
    // 竖屏源走同一条竖向堆叠：视频区 + 信息块 + 控制行 + 弹幕列表。这里没有
    // 任何可拖拽面板，也没有拖到底进全屏的手柄 —— 各兄弟组件的高度只由一次
    // 布局算定，用户不能把一个区域拖到另一个区域上面去，页面结构因此与虎牙
    // 一致。
    final rawHeight = resolvePortraitStackVideoHeight(
      availableWidth: constraints.maxWidth,
      availableHeight: constraints.maxHeight,
      sourceAspectRatio: sourceAspectRatio,
      mode: portraitLayoutMode,
      resolutionReserve: controlsReserve + infoReserve,
    );
    // 极端窗口（宽而极矮、或 2 倍字号撑高固定兄弟）下，跟着列表保底算出来的
    // 高度仍可能吃光整页。这里按可用高度再收一次，让 Column 里的 Expanded
    // 永远拿到正向空间，不出现溢出条纹。
    final videoHeight = constraints.maxHeight.isFinite
        ? rawHeight.clamp(0.0, math.max(0.0, constraints.maxHeight - controlsReserve - infoReserve)).toDouble()
        : rawHeight;
    return _buildStackedColumn(
      context,
      key: 'live-play-portrait-stack',
      videoArea: SizedBox(
        key: const ValueKey('live-play-portrait-video'),
        width: constraints.maxWidth,
        height: videoHeight,
        child: ColoredBox(color: Colors.black, child: video),
      ),
      availableHeight: constraints.maxHeight,
    );
  }

  Widget _buildStackedColumn(
    BuildContext context, {
    required String key,
    required Widget videoArea,
    required double availableHeight,
  }) {
    return Column(
      key: ValueKey(key),
      // stretch 而不是默认的 center。
      //
      // 默认 crossAxisAlignment 是 center：信息块内部用 MainAxisSize.min 收缩
      // 到内容宽度，比页面窄，于是整块被水平居中 —— 标题看着居中，「热度」那
      // 一行也跟着往里缩，和上方 16dp 内缩的视频、下方同内缩的标签栏对不齐。
      // 用户截图里那行标题明显没有贴左，根因就在这一行。
      //
      // stretch 让每个子项都拿到整行宽度，信息块内部的 CrossAxisAlignment.start
      // 才真正生效。视频区是定宽 SizedBox，不受影响。
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        videoArea,
        if (info case final infoWidget?) _buildInfoBlock(context, infoWidget, availableHeight),
        resolution,
        const Divider(height: 1),
        Expanded(
          key: const ValueKey('live-play-portrait-danmaku'),
          child: ColoredBox(color: Theme.of(context).colorScheme.surface, child: danmaku),
        ),
      ],
    );
  }

  /// 用户点「展开」后信息块会长高多少。
  ///
  /// 正文完整摊开时高度是未知的（取决于字数、字体缩放、可用宽度），所以这里
  /// 不假装能算准，只给一个上限。真正的约束由 [_buildInfoBlock] 里的
  /// ConstrainedBox + 内部滚动兜住 —— 页面上永远有一块可滚动的正文，而不是
  /// 一个把弹幕列表挤爆的溢出条纹。
  ///
  /// 取 1.8 倍：默认两行标题 + 两行简介之外，再留约「标题一整屏 + 简介几行」
  /// 的余量，手机竖屏下够读完绝大多数房间文案，同时不会让弹幕列表消失。
  static const double expandedRoomInfoHeightFactor = 1.8;

  /// Conservative height reserved for [LivePlayRoomInfo] when the video area
  /// derives its height from the available space (「兼容 16:9」).
  ///
  /// [withIdentity] must match the value handed to [LivePlayRoomInfo]: the
  /// stacked phone layout renders the block without its identity row (the app
  /// bar owns the nickname there), so reserving for an avatar line that is not
  /// drawn would shorten the video by ~44dp for nothing.
  @visibleForTesting
  static double livePlayRoomInfoReserve(BuildContext context, {bool withIdentity = false}) {
    final scaler = MediaQuery.textScalerOf(context);
    final identity = withIdentity ? math.max(44.0, scaler.scale(14) * 1.3 + scaler.scale(11) * 1.3 + 6) : 0.0;
    final title = scaler.scale(16) * 1.35 * 2;
    final introduction = scaler.scale(12) * 1.4 * 2;
    final gap = withIdentity ? 8.0 : 0.0;
    return identity + gap + title + introduction + 16;
  }

  /// 展开后允许信息块占用的最大高度。
  ///
  /// 上限同时受「预留值的 1.8 倍」和「页面高度的一半」双重约束：后者是保命
  /// 线 —— 极端窄高窗口里，按字算出来的 1.8 倍仍可能吃掉整页，把弹幕列表
  /// 挤成 0 高（Column 会直接报 overflow）。取一半意味着视频、控制行、弹幕
  /// 永远还剩下容身之处，超出的正文在块内滚动。
  @visibleForTesting
  static double maxExpandedRoomInfoHeight({
    required double reserve,
    required double availableHeight,
  }) {
    final double byText = reserve * expandedRoomInfoHeightFactor;
    if (!availableHeight.isFinite || availableHeight <= 0) return byText;
    return math.min(byText, availableHeight * 0.5);
  }

  Widget _buildLandscapeStack(BuildContext context, BoxConstraints constraints) {
    final availableHeight = constraints.maxHeight.isFinite ? constraints.maxHeight : 0.0;
    final configured = landscapeDanmakuHeight.isFinite ? landscapeDanmakuHeight : defaultLandscapeDanmakuHeight;
    // Keep the list readable, but never take more than 60% of a short page:
    // a rotated unfolded window is wide and shallow, so an unclamped floor
    // would invert the problem and starve the video instead.
    final upperBound = math.max(minimumLandscapeDanmakuHeight, availableHeight * 0.6);
    final reserved = configured.clamp(minimumLandscapeDanmakuHeight, upperBound);
    return Column(
      key: const ValueKey('live-play-landscape-stack'),
      children: [
        // The video keeps the leftover height and is laid out from the source
        // aspect, so a wide window no longer lets the 16:9 box claim the page.
        Expanded(
          child: Center(
            child: AspectRatio(aspectRatio: _sourceAspectRatio, child: video),
          ),
        ),
        resolution,
        const Divider(height: 1),
        SizedBox(
          key: const ValueKey('live-play-landscape-danmaku'),
          height: reserved,
          child: ColoredBox(color: Theme.of(context).colorScheme.surface, child: danmaku),
        ),
      ],
    );
  }

  Widget _buildDesktopSplit(BuildContext context, BoxConstraints constraints) {
    final maxWidth = constraints.maxWidth;
    final maxHeight = constraints.maxHeight.isFinite ? constraints.maxHeight : 0.0;
    final panelWidth = (maxWidth * 0.34).clamp(300.0, 400.0);
    final double videoWidth;
    if (_sourceAspectRatio < 1) {
      // A portrait programme is taller than it is wide. Deriving the video
      // column from the source aspect keeps the picture edge-to-edge instead
      // of centring a 9:16 strip inside a 16:9 letterbox, and the width it
      // frees up goes to the danmaku list.
      final byHeight = maxHeight * _sourceAspectRatio;
      final ceiling = math.max(minimumDesktopSplitPanelWidth, maxWidth - minimumDesktopSplitPanelWidth);
      videoWidth = byHeight.clamp(0.0, ceiling);
    } else {
      videoWidth = math.max(0.0, maxWidth - panelWidth);
    }
    return Row(
      key: const ValueKey('live-play-desktop-split'),
      children: [
        SizedBox(
          key: const ValueKey('live-play-desktop-video'),
          width: videoWidth,
          child: Center(
            child: AspectRatio(aspectRatio: _sourceAspectRatio, child: video),
          ),
        ),
        Expanded(
          child: SizedBox(
            key: const ValueKey('live-play-desktop-panel'),
            child: Column(
              children: [
                resolution,
                const Divider(height: 1),
                Expanded(child: danmaku),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class LivePlayContent extends StatefulWidget {
  const LivePlayContent({super.key, required this.controller, required this.isInPip, required this.mode});

  final LivePlayController controller;
  final bool isInPip;
  final VideoMode mode;

  @override
  State<LivePlayContent> createState() => _LivePlayContentState();
}

class _LivePlayContentState extends State<LivePlayContent> {
  /// 普通页与全屏页共用同一个视频子树。
  ///
  /// 切换全屏时外层布局会整体换掉；没有 GlobalKey 的话 LivePlayVideo /
  /// VideoPlayer 会被卸载重建，原生播放 Surface 重新挂载，表现就是画面重新
  /// 缓冲一次。挂上同一个 GlobalKey 让 Flutter 把已有 Element 搬到新布局里，
  /// 播放器和解码画面都不中断。
  final GlobalKey _videoKey = GlobalKey(debugLabel: 'live-play-video');

  LivePlayController get controller => widget.controller;
  bool get isInPip => widget.isInPip;
  VideoMode get mode => widget.mode;

  @override
  Widget build(BuildContext context) {
    final manager = GlobalPlayerService.instance.player;

    if (isInPip) {
      // 网页播放房间没有原生画面可以交给 PiP 覆盖层：系统小窗缩的是整个应用
      // 窗口，内嵌网页会跟着缩进去。这里必须继续挂同一个视频区（同一个
      // GlobalKey），否则每次进出小窗都会重建 WebView —— 网页重载、直播断流、
      // 分屏状态也一起丢。Android 的自动小窗只有这条路才画得出网页房间。
      if (controller.hasWebPlayback) {
        return ColoredBox(
          key: const ValueKey('pip-web'),
          color: Colors.black,
          child: LivePlayVideo(key: _videoKey, controller: controller, expandToParent: true),
        );
      }
      return Theme(
        data: ThemeData.dark(),
        child: Container(
          key: const ValueKey('pip'),
          color: Colors.transparent,
          child: manager.buildPiPOverlay(
            pictureCover: Obx(
              () =>
                  pictureCoverFor(
                    audioOnly: manager.isAudioOnlyMode,
                    dummyVideo: manager.isDummyVideo.value,
                    room: controller.state.value.room.detail,
                  ) ??
                  const SizedBox.shrink(),
            ),
          ),
        ),
      );
    }

    if (mode == VideoMode.normal) {
      return ColoredBox(
        key: const ValueKey('normal'),
        color: Theme.of(context).scaffoldBackgroundColor,
        child: _buildNormalView(context),
      );
    }

    return Obx(() {
      final settings = SettingsService.to.player;
      manager.videoPresentationRevision.value;
      final isPortrait = manager.isVerticalVideo.value && settings.enablePortraitStreamAdaptation.v;
      Widget presentation;
      if (!isPortrait) {
        presentation = Container(
          key: const ValueKey('fullscreen-standard-video'),
          color: Colors.black,
          child: LivePlayVideo(
            key: _videoKey,
            controller: controller,
            expandToParent: true,
          ),
        );
      } else {
        final detail = controller.state.value.room.detail;
        final fullscreenDisplayMode = mode == VideoMode.portraitFullscreen
            ? settings.portraitFullscreenDisplayMode
            : PortraitFullscreenDisplayMode.ambient;
        final cover = resolvePortraitFullscreenBackgroundUrl(
          detailCover: detail?.cover,
          roomCover: controller.room.cover,
          detailAvatar: detail?.avatar,
          roomAvatar: controller.room.avatar,
        );
        presentation = PortraitFullscreenPresentation(
          coverUrl: cover,
          mode: fullscreenDisplayMode,
          child: LivePlayVideo(
            key: _videoKey,
            controller: controller,
            expandToParent: true,
            transparentSurface: true,
            videoViewportAspectRatio: manager.currentPresentationAspectRatio,
            portraitFullscreenDisplayMode: mode == VideoMode.portraitFullscreen ? fullscreenDisplayMode : null,
          ),
        );
      }
      if (mode != VideoMode.portraitFullscreen) return presentation;
      return Stack(
        key: const ValueKey('portrait-panel-fullscreen'),
        fit: StackFit.expand,
        children: [presentation, const PortraitFullscreenEntryHint()],
      );
    });
  }

  Widget _buildNormalView(BuildContext context) {
    final manager = GlobalPlayerService.instance.player;
    // 网页全屏标志挂在全局播放器门面上，这里必须用 Obx 订阅它：点右下角按钮
    // 之后外壳要立刻收起来，退出时也要立刻还原。
    return Obx(() {
      final webFullscreen = manager.isWebFullscreen.value && controller.canWebFullscreen;
      final width = MediaQuery.sizeOf(context).width;
      final compactHeader = width < 600;
      // 手机宽度的普通播放页一律使用「视频区 + 信息块 + 控制行 + 弹幕列表」，
      // 网页播放（小心心这类只能内嵌网页的平台）与原生取流的平台共用同一套结构，
      // 因此信息块在两者里都出现；宽窗口靠左右分屏，信息块结构放不下。
      final showRoomInfoPanel = width <= livePlayPortraitStackMaxWidth;

      return Scaffold(
        backgroundColor: webFullscreen ? Colors.black : Theme.of(context).scaffoldBackgroundColor,
        // 网页全屏时顶栏直接不建：标题栏、导航栏都让位给画面。Scaffold 把 body
        // 固定放在第一个子槽位（GlobalKey 包着），appBar 消失不会让 body 重新
        // 挂载 —— 内嵌 WebPlaybackView 的 State 保持，网页不重载。
        //
        // 常态下标题栏**始终**带上主播身份。以前这里写的是 `showRoomIdentity:
        // !showRoomInfoPanel`：手机竖屏把昵称交给下方信息块，顶栏只留「直播间」
        // 三个字。滚到弹幕区之后就看不出自己在谁的房间，而且那几个字本身也不
        // 携带任何信息。现在顶栏总是显示头像 + 昵称 + 平台/分区，信息块只负责
        // 标题与简介 —— 两者不再各印一遍昵称。
        appBar: webFullscreen ? null : LivePlayHeader(controller: controller, compactHeader: compactHeader),
        body: SafeArea(
          // 网页全屏时画面要顶到屏幕边缘，四边都不再留安全区。
          top: !webFullscreen,
          bottom: !webFullscreen,
          left: !webFullscreen,
          right: !webFullscreen,
          child: _buildPlayerSurface(
            context,
            showRoomInfoPanel: showRoomInfoPanel,
            webFullscreen: webFullscreen,
          ),
        ),
      );
    });
  }

  Widget _buildPlayerSurface(
    BuildContext context, {
    required bool showRoomInfoPanel,
    required bool webFullscreen,
  }) {
    // 网页上报的画面比例挂在 WebSplitController（ChangeNotifier）上，Obx 追踪
    // 不到；必须显式监听，否则页面报来 9:16 之后视频区不会重新按新比例算高度，
    // 竖屏主播仍然卡在 16:9 的扁框里。
    //
    // 这里**不能**在 AnimatedBuilder 外面再套一层 Obx：GetX 要求 Obx 闭包里
    // 至少读一个 Rx，而这个闭包只返回 AnimatedBuilder，一个 Rx 都不碰，运行时
    // 直接抛 "the improper use of a GetX has been detected"。Rx 相关的读取
    // 本来就在 _buildPlayerSurfaceBody 内部的 Obx 里，职责不要叠。
    return AnimatedBuilder(
      animation: controller.webSplit,
      builder: (context, _) => _buildPlayerSurfaceBody(
        context,
        showRoomInfoPanel: showRoomInfoPanel,
        webFullscreen: webFullscreen,
      ),
    );
  }

  Widget _buildPlayerSurfaceBody(
    BuildContext context, {
    required bool showRoomInfoPanel,
    required bool webFullscreen,
  }) {
    final manager = GlobalPlayerService.instance.player;
    final settings = SettingsService.to.player;
    final isPortrait = manager.isVerticalVideo.value;
    final layoutMode = settings.portraitLayoutMode;
    final narrowWindow = MediaQuery.sizeOf(context).width <= livePlayPortraitStackMaxWidth;
    // 网页播放没有原生流：视频区是一个框，框里跑内嵌网页。它不整屏铺网页 ——
    // 信息块和控制行仍然在页面里，页面结构才能和虎牙的详情页对上。
    final webPlayback = controller.hasWebPlayback;
    final useAdaptivePortraitFrame =
        !webPlayback &&
        narrowWindow &&
        isPortrait &&
        settings.enablePortraitStreamAdaptation.v &&
        settings.portraitAdaptiveHeight.v &&
        layoutMode != PortraitLayoutMode.compatibility;
    // 「兼容 16:9」derives the video area from the source aspect, so the
    // surface has to fill that box instead of adding its own 16:9 frame.
    final useCompatibilityFrame = !webPlayback && narrowWindow && layoutMode == PortraitLayoutMode.compatibility;
    // A wide window owns its video box too: both topologies lay the
    // surface out from the source aspect (side split) or inside a
    // reserved-height column (stacked landscape).
    final useWideWindowFrame = !webPlayback && !narrowWindow;
    // 网页播放没有原生解码帧，但网页自己会上报画面比例（竖屏主播 9:16 /
    // 横屏主播 16:9）。原来这里一律写死 16:9：竖屏主播的网页被塞进扁框，
    // 注入的 `object-fit: cover` 只能把画面放大到铺满，于是裁掉上下、只剩
    // 一张放大的人脸 —— 用户看到的「网页全屏」正是这个。
    // 拿不到上报值时退回 16:9：那是网页直播间最常见的一档。
    final reportedAspect = controller.webSplit.aspectRatio;
    final videoAspectRatio = webPlayback
        ? (reportedAspect > 0 ? reportedAspect : 16 / 9)
        : manager.currentPresentationAspectRatio;
    final expandVideo = webPlayback || useAdaptivePortraitFrame || useCompatibilityFrame || useWideWindowFrame;
    // 网页播放的画面区右下角叠一个「网页全屏」按钮（虎牙同款）。按钮和画面在
    // 同一个 Stack 里：切全屏只是这个 Stack 变大，WebPlaybackView 的 Element
    // 位置不变，网页不会被重新加载。
    final EdgeInsets fullscreenInset = webFullscreenButtonInset(
      MediaQuery.paddingOf(context),
      webFullscreen: webFullscreen,
    );
    final video = webPlayback
        ? Stack(
            fit: StackFit.expand,
            children: [
              LivePlayVideo(
                key: _videoKey,
                controller: controller,
                expandToParent: expandVideo,
                webFullscreen: webFullscreen,
              ),
              Positioned(
                right: fullscreenInset.right,
                bottom: fullscreenInset.bottom,
                child: WebFullscreenButton(controller: controller),
              ),
            ],
          )
        : LivePlayVideo(
            key: _videoKey,
            controller: controller,
            expandToParent: expandVideo,
          );
    return LivePlayNormalLayout(
      video: video,
      resolution: ResolutionsRow(controller: controller),
      // 顶栏已经显示头像、昵称和平台/分区，这里不再重复一遍身份行：
      // 只放标题与简介，省下的高度给画面。
      info: showRoomInfoPanel ? LivePlayRoomInfo(controller: controller, showIdentity: false) : null,
      danmaku: _buildDanmaku(),
      showPanel: controller.site != Sites.iptvSite,
      // 网页播放没有弹幕源，面板里只能画一张「不提供弹幕」的空态卡片。整块
      // 去掉，高度还给画面。
      showDanmaku: !webPlayback,
      webFullscreen: webFullscreen,
      isPortraitSource: webPlayback ? videoAspectRatio < 1 : isPortrait,
      sourceAspectRatio: videoAspectRatio,
      portraitLayoutMode: layoutMode,
      splitBySourceOrientation: PlatformUtils.isAndroid,
      landscapeDanmakuHeight: settings.landscapeDanmakuHeight.v,
    );
  }

  Widget _buildDanmaku() {
    return Obx(() {
      final state = controller.state.value;
      if (!state.room.success || controller.site == Sites.iptvSite) {
        return const SizedBox.shrink();
      }
      // 网页播放没有弹幕源：面板位在布局层已经整个去掉了（`showDanmaku`），
      // 这里连组件都不建，免得再排出一个空的标签栏。
      if (controller.hasWebPlayback) return const SizedBox.shrink();
      final player = GlobalPlayerService.instance.player;
      if (player.isSystemFullscreen.value || player.isWindowFullscreen.value) {
        return const SizedBox.shrink();
      }
      return const DanmakuTabView();
    });
  }
}

@visibleForTesting
String resolvePortraitFullscreenBackgroundUrl({
  String? detailCover,
  String? roomCover,
  String? detailAvatar,
  String? roomAvatar,
}) {
  for (final value in [detailCover, roomCover, detailAvatar, roomAvatar]) {
    final candidate = value?.trim() ?? '';
    if (candidate.isNotEmpty) return candidate;
  }
  return '';
}

/// Fullscreen presentation for a portrait programme on a landscape display.
/// Controls still own the complete screen, while only the video texture is
/// fitted to its trusted portrait geometry. A dim cached cover replaces harsh
/// empty side columns without duplicating or continuously sampling video.
class PortraitFullscreenPresentation extends StatelessWidget {
  const PortraitFullscreenPresentation({
    super.key,
    required this.coverUrl,
    required this.child,
    this.mode = PortraitFullscreenDisplayMode.ambient,
  });

  final String coverUrl;
  final Widget child;
  final PortraitFullscreenDisplayMode mode;

  @override
  Widget build(BuildContext context) {
    final showAmbient = mode == PortraitFullscreenDisplayMode.ambient || mode == PortraitFullscreenDisplayMode.balanced;
    return ColoredBox(
      key: const ValueKey('fullscreen-portrait-presentation'),
      color: Colors.black,
      child: Stack(
        key: ValueKey('fullscreen-portrait-mode-${mode.name}'),
        fit: StackFit.expand,
        children: [
          if (showAmbient) ...[
            const DecoratedBox(
              key: ValueKey('fullscreen-portrait-ambient-fallback'),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF342B3A), Color(0xFF171B27), Color(0xFF2A202B)],
                ),
              ),
            ),
            if (coverUrl.isNotEmpty)
              ImageFiltered(
                key: const ValueKey('fullscreen-portrait-ambient-image'),
                imageFilter: ui.ImageFilter.blur(sigmaX: 28, sigmaY: 28, tileMode: TileMode.mirror),
                child: Transform.scale(
                  scale: 1.14,
                  child: CachedNetworkImage(
                    imageUrl: coverUrl,
                    fit: BoxFit.cover,
                    fadeInDuration: Duration.zero,
                    filterQuality: FilterQuality.low,
                    placeholder: (_, _) => const SizedBox.expand(),
                    errorWidget: (_, _, _) => const SizedBox.expand(),
                  ),
                ),
              ),
            const ColoredBox(key: ValueKey('fullscreen-portrait-ambient-veil'), color: Color(0x26000000)),
          ],
          RepaintBoundary(child: child),
        ],
      ),
    );
  }
}
