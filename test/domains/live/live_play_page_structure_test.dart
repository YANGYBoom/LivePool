import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/player/core/portrait_stream_support.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/layout/live_play_content.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/layout/web_fullscreen_button.dart';

/// 播放详情页结构回归。
///
/// 用户报的两个问题都落在这里：
/// 1. 花椒这类竖屏源以前在视频下方有一条可拖拽的弹幕面板，和虎牙的详情页
///    完全不像；
/// 2. 网页播放（小心心）以前直接整屏铺网页，没有信息块、控制行和弹幕列表。
///
/// 这两条都必须靠结构断言盯死：只看「能播」是看不出差别的。
const Key _videoKey = Key('probe-video');
const Key _infoKey = Key('probe-info');
const Key _controlsKey = Key('probe-controls');
const Key _danmakuKey = Key('probe-danmaku');

/// 数挂载次数的探针：网页全屏只该改变布局尺寸，绝不能让视频区重新挂载 ——
/// 重新挂载意味着内嵌 WebView 的 State 被销毁，直播网页要重新加载。
class _MountProbe extends StatefulWidget {
  const _MountProbe();

  static int mounts = 0;

  @override
  State<_MountProbe> createState() => _MountProbeState();
}

class _MountProbeState extends State<_MountProbe> {
  @override
  void initState() {
    super.initState();
    _MountProbe.mounts += 1;
  }

  @override
  Widget build(BuildContext context) => const ColoredBox(color: Color(0xFF101820));
}

void _useViewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}

Widget _page({
  required bool isPortraitSource,
  required double sourceAspectRatio,
  bool expandVideo = false,
  PortraitLayoutMode mode = PortraitLayoutMode.balanced,
  bool showInfo = true,
  bool showDanmaku = true,
  bool webFullscreen = false,
}) {
  return MaterialApp(
    home: Scaffold(
      body: LivePlayNormalLayout(
        video: expandVideo
            ? const SizedBox.expand(key: _videoKey, child: ColoredBox(color: Color(0xFF101820)))
            : const AspectRatio(
                key: _videoKey,
                aspectRatio: 16 / 9,
                child: ColoredBox(color: Color(0xFF101820)),
              ),
        info: showInfo ? const SizedBox(key: _infoKey, height: 72) : null,
        resolution: const SizedBox(key: _controlsKey, height: 48),
        danmaku: const SizedBox.expand(key: _danmakuKey, child: ColoredBox(color: Color(0xFF1C2530))),
        showDanmaku: showDanmaku,
        webFullscreen: webFullscreen,
        isPortraitSource: isPortraitSource,
        sourceAspectRatio: sourceAspectRatio,
        portraitLayoutMode: mode,
      ),
    ),
  );
}

void main() {
  group('竖屏原生源（花椒这类）', () {
    testWidgets('页面里没有任何可拖拽的底部面板或拖拽手柄', (tester) async {
      _useViewport(tester, const Size(393, 852));
      await tester.pumpWidget(_page(isPortraitSource: true, sourceAspectRatio: 9 / 16));
      expect(tester.takeException(), isNull);

      // 这三个 Key 就是旧的可拖拽三档面板。它们必须一个都不剩 —— 只要还剩
      // 手柄，用户就还能把弹幕区拖到视频上面去。
      expect(find.byKey(const ValueKey('live-play-portrait-sheet')), findsNothing);
      expect(find.byKey(const ValueKey('live-play-portrait-sheet-handle')), findsNothing);
      expect(find.byKey(const ValueKey('live-play-portrait-sheet-scroll')), findsNothing);
      expect(find.byKey(const ValueKey('portrait-fullscreen-enter-hint')), findsNothing);
    });

    testWidgets('结构是视频区 → 信息块 → 控制行 → 弹幕列表，四段不重叠', (tester) async {
      _useViewport(tester, const Size(393, 852));
      await tester.pumpWidget(_page(isPortraitSource: true, sourceAspectRatio: 9 / 16));

      final video = tester.getRect(find.byKey(_videoKey));
      final info = tester.getRect(find.byKey(_infoKey));
      final controls = tester.getRect(find.byKey(_controlsKey));
      final danmaku = tester.getRect(find.byKey(_danmakuKey));

      expect(info.top, greaterThanOrEqualTo(video.bottom - 0.01));
      expect(controls.top, greaterThanOrEqualTo(info.bottom - 0.01));
      expect(danmaku.top, greaterThanOrEqualTo(controls.bottom - 0.01));
      expect(danmaku.height, greaterThan(0));
    });

    testWidgets('竖屏画面不被裁进 16:9 的横条里', (tester) async {
      _useViewport(tester, const Size(393, 852));
      await tester.pumpWidget(_page(isPortraitSource: true, sourceAspectRatio: 9 / 16));

      final video = tester.getSize(find.byKey(_videoKey));
      // 393 宽的 9:16 画面是 698 高；页面放不下时按比例收，但绝不能压回 221
      //（= 393/16*9）那种横条高度。
      expect(video.height, greaterThan(393 / (16 / 9)));
      expect(video.width, closeTo(393, 0.01));
    });
  });

  group('网页播放页结构与原生源一致', () {
    testWidgets('网页播放不是整屏：视频区、信息块、控制行、弹幕列表都在', (tester) async {
      _useViewport(tester, const Size(393, 852));
      // 网页播放的视频区是 16:9 的框（网页内容自己决定里面怎么排），
      // 但它只是页面的一段，不再占满整屏。
      await tester.pumpWidget(_page(isPortraitSource: false, sourceAspectRatio: 16 / 9));

      expect(find.byKey(_videoKey), findsOneWidget);
      expect(find.byKey(_infoKey), findsOneWidget);
      expect(find.byKey(_controlsKey), findsOneWidget);
      expect(find.byKey(_danmakuKey), findsOneWidget);

      final video = tester.getRect(find.byKey(_videoKey));
      final danmaku = tester.getRect(find.byKey(_danmakuKey));
      // 视频区不占满整页高度 —— 占满就意味着信息块和弹幕列表被挤走了。
      expect(video.height, lessThan(852 - 60));
      expect(danmaku.height, greaterThan(0));
    });

    testWidgets('信息块紧贴视频下方，不会掉到控制行下面', (tester) async {
      _useViewport(tester, const Size(393, 852));
      await tester.pumpWidget(_page(isPortraitSource: false, sourceAspectRatio: 16 / 9));

      final video = tester.getRect(find.byKey(_videoKey));
      final info = tester.getRect(find.byKey(_infoKey));
      final controls = tester.getRect(find.byKey(_controlsKey));
      expect(info.top, closeTo(video.bottom, 0.01));
      expect(controls.top, closeTo(info.bottom, 0.01));
    });

    testWidgets('网页播放不排弹幕面板，剩余高度全部给画面', (tester) async {
      // 网页播放（小心心这类）没有弹幕源：面板里只有一张「这个平台在网页里播，
      // 不提供弹幕」的空态卡片，白占下半屏。用户要求去掉这块，把空间还给画面。
      _useViewport(tester, const Size(393, 852));
      await tester.pumpWidget(
        _page(isPortraitSource: true, sourceAspectRatio: 9 / 16, expandVideo: true, showDanmaku: false),
      );

      expect(tester.takeException(), isNull);
      expect(find.byKey(_danmakuKey), findsNothing, reason: '没有弹幕源的房间不该再建弹幕面板');
      expect(find.byKey(const ValueKey('live-play-filled-video-stack')), findsOneWidget);
      expect(find.byKey(const ValueKey('live-play-portrait-danmaku')), findsNothing);

      final video = tester.getRect(find.byKey(_videoKey));
      final info = tester.getRect(find.byKey(_infoKey));
      final controls = tester.getRect(find.byKey(_controlsKey));
      // 页面结构没变：画面在上，信息块、控制行依次在下方且互不重叠。
      expect(info.top, closeTo(video.bottom, 0.01));
      expect(controls.top, closeTo(info.bottom, 0.01));
      // 画面拿走除信息块和控制行以外的全部高度（852 - 72 - 48）。
      expect(video.height, closeTo(852 - 72 - 48, 0.5));
      expect(video.width, closeTo(393, 0.5));
    });

    testWidgets('网页播放的宽窗口不左右分屏，画面独占整行', (tester) async {
      // 弹幕面板没有了，左右分屏的右半屏就没有任何东西可放 —— 网页播放的宽
      // 窗口必须仍然是一条竖向堆叠。
      _useViewport(tester, const Size(900, 700));
      await tester.pumpWidget(
        _page(isPortraitSource: false, sourceAspectRatio: 16 / 9, expandVideo: true, showDanmaku: false),
      );

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('live-play-desktop-split')), findsNothing);
      expect(find.byKey(const ValueKey('live-play-landscape-stack')), findsNothing);
      final video = tester.getRect(find.byKey(_videoKey));
      expect(video.width, closeTo(900, 0.5), reason: '画面必须占满整行宽度');
      expect(video.height, greaterThan(400), reason: '宽窗口里画面仍然是页面的主体');
    });
  });

  group('网页全屏（网页播放房间）', () {
    test('全屏按钮避开圆角安全区，普通模式保持固定留白', () {
      const media = EdgeInsets.only(right: 21, bottom: 34);
      final fullscreen = webFullscreenButtonInset(media, webFullscreen: true);
      expect(fullscreen.right, 37);
      expect(fullscreen.bottom, 52);

      final normal = webFullscreenButtonInset(media, webFullscreen: false);
      expect(normal.right, 16);
      expect(normal.bottom, 18);
    });

    testWidgets('全屏时信息块与清晰度行都收掉，画面独占整页', (tester) async {
      _useViewport(tester, const Size(393, 852));
      await tester.pumpWidget(
        _page(
          isPortraitSource: true,
          sourceAspectRatio: 9 / 16,
          expandVideo: true,
          showDanmaku: false,
          webFullscreen: true,
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byKey(_infoKey), findsNothing);
      expect(find.byKey(_controlsKey), findsNothing);
      expect(find.byKey(const ValueKey('live-play-filled-video-stack')), findsOneWidget);

      final video = tester.getRect(find.byKey(_videoKey));
      expect(video.width, closeTo(393, 0.5));
      expect(video.height, closeTo(852, 0.5));
    });

    testWidgets('切换网页全屏不重建视频区（内嵌网页不会重新加载）', (tester) async {
      _useViewport(tester, const Size(393, 852));
      _MountProbe.mounts = 0;

      Widget build(bool webFullscreen) => MaterialApp(
        home: Scaffold(
          body: LivePlayNormalLayout(
            video: const SizedBox.expand(child: _MountProbe()),
            info: const SizedBox(key: _infoKey, height: 72),
            resolution: const SizedBox(key: _controlsKey, height: 48),
            danmaku: const SizedBox.shrink(),
            showDanmaku: false,
            webFullscreen: webFullscreen,
          ),
        ),
      );

      await tester.pumpWidget(build(false));
      expect(_MountProbe.mounts, 1);
      expect(find.byKey(_infoKey), findsOneWidget);

      await tester.pumpWidget(build(true));
      expect(tester.takeException(), isNull);
      expect(_MountProbe.mounts, 1, reason: '进入网页全屏不能让视频区重新挂载');
      expect(find.byKey(_infoKey), findsNothing);
      expect(find.byKey(_controlsKey), findsNothing);
      expect(tester.getRect(find.byType(_MountProbe)).height, closeTo(852, 0.5));

      await tester.pumpWidget(build(false));
      expect(_MountProbe.mounts, 1, reason: '退出网页全屏同样不能重建视频区');
      expect(find.byKey(_infoKey), findsOneWidget);
      expect(find.byKey(_controlsKey), findsOneWidget);
    });
  });

  group('resolvePortraitStackVideoHeight', () {
    test('沉浸模式给画面更多高度，均衡模式给列表更多', () {
      double h(PortraitLayoutMode mode) => resolvePortraitStackVideoHeight(
        availableWidth: 393,
        availableHeight: 852,
        sourceAspectRatio: 9 / 16,
        mode: mode,
      );
      expect(h(PortraitLayoutMode.immersive), greaterThan(h(PortraitLayoutMode.balanced)));
    });

    test('再高的画面也留出弹幕保底高度', () {
      final height = resolvePortraitStackVideoHeight(
        availableWidth: 400,
        availableHeight: 700,
        sourceAspectRatio: 9 / 16,
        mode: PortraitLayoutMode.immersive,
        resolutionReserve: 56,
        minimumDanmakuHeight: 140,
      );
      // 700 - 56 - 140 = 504 是画面能用的上限。
      expect(height, lessThanOrEqualTo(504 + 0.01));
    });

    test('退化输入不返回 NaN，源比例未知时退回 16:9', () {
      expect(
        resolvePortraitStackVideoHeight(
          availableWidth: 393,
          availableHeight: 852,
          sourceAspectRatio: double.nan,
          mode: PortraitLayoutMode.balanced,
        ),
        closeTo(393 / (16 / 9), 0.01),
      );
      expect(
        resolvePortraitStackVideoHeight(
          availableWidth: 0,
          availableHeight: 852,
          sourceAspectRatio: 9 / 16,
          mode: PortraitLayoutMode.balanced,
        ),
        0,
      );
      expect(
        resolvePortraitStackVideoHeight(
          availableWidth: 393,
          availableHeight: 0,
          sourceAspectRatio: 9 / 16,
          mode: PortraitLayoutMode.balanced,
        ),
        393 / (9 / 16),
      );
    });
  });
}