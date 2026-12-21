import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/player/core/portrait_stream_support.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/layout/live_play_content.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/resolution_selector/resolutions_row.dart';

/// Issue #927 的几何回归。
///
/// 断言只看布局约束与尺寸关系，不依赖播放器、网络或设备：
/// - 需求 A：`兼容 16:9` 下视频区高度由源宽高比决定，上限为可用高度的 0.6；
///   「约 6:4」是这个上限，不是固定的容器比例或固定区域切分。
/// - 需求 B：`均衡模式` 下弹幕区高度变化时，视频区必须用剩余空间重算，
///   而不是被弹幕面板盖住。
/// - 需求 C：宽窗口按直播源方向选择左右 / 上下分屏。
///
/// 生产代码传入的视频组件有两种形态，测试必须与之对齐，否则约束本身就不可比：
/// `expandToParent` 为真时是撑满父级的 surface（兼容模式 / 自适应竖屏面板），
/// 为假时是自带宽高比的 16:9 画面（普通堆叠 / 宽窗口左右分屏）。
const Key _videoKey = Key('probe-video');
const Key _danmakuKey = Key('probe-danmaku');

const double _resolutionHeight = 48;

Widget _probe(Key key) => SizedBox.expand(
  key: key,
  child: const ColoredBox(color: Color(0xFF102030)),
);

Widget _videoProbe({required bool expand}) => expand
    ? SizedBox.expand(
        key: _videoKey,
        child: const ColoredBox(color: Color(0xFF102030)),
      )
    : AspectRatio(
        key: _videoKey,
        aspectRatio: 16 / 9,
        child: const ColoredBox(color: Color(0xFF102030)),
      );

Widget _layout({
  required bool isPortraitSource,
  required double sourceAspectRatio,
  PortraitLayoutMode mode = PortraitLayoutMode.balanced,
  bool splitBySourceOrientation = false,
  double landscapeDanmakuHeight = LivePlayNormalLayout.defaultLandscapeDanmakuHeight,
  // 生产代码里 expandToParent 由 `!narrowWindow` 决定，宽窗口的两种拓扑都自己
  // 控制视频框（源比例 + 弹幕保底高度）。默认跟随窗口宽度，个别窄窗口场景显式覆盖。
  bool? expandVideo,
}) {
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) {
          final wide = MediaQuery.sizeOf(context).width > livePlayPortraitStackMaxWidth;
          return LivePlayNormalLayout(
            video: _videoProbe(expand: expandVideo ?? wide),
            resolution: const SizedBox(height: _resolutionHeight, key: ValueKey('probe-controls')),
            danmaku: _probe(_danmakuKey),
            isPortraitSource: isPortraitSource,
            sourceAspectRatio: sourceAspectRatio,
            portraitLayoutMode: mode,
            splitBySourceOrientation: splitBySourceOrientation,
            landscapeDanmakuHeight: landscapeDanmakuHeight,
          );
        },
      ),
    ),
  );
}

/// 固定测试视口，避免默认 800×600 窗口把请求的尺寸截断。
void _useViewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}

void main() {
  group('PlaybackControlsLayout', () {
    test('meta row keeps one line until the width or the text forces a stack', () {
      // 393dp 手机、常字号：一行放得下热度 + 两个 chip，不再拆成两行。
      expect(shouldStackPlaybackControls(width: 393, textScale: 1), isFalse);
      expect(shouldStackPlaybackControls(width: 600, textScale: 2), isTrue);
      expect(shouldStackPlaybackControls(width: 600, textScale: 1), isFalse);
      expect(shouldStackPlaybackControls(width: 800, textScale: 1), isFalse);
      // 320dp 窄窗口放不下一行，退回「热度在上、chip 在下」。
      expect(shouldStackPlaybackControls(width: 320, textScale: 1), isTrue);
      expect(playbackControlsRowHeight(contentHeight: 20, stacked: true, showAudience: true), 70);
      expect(playbackControlsRowHeight(contentHeight: 40, stacked: true, showAudience: true), 98);
      expect(playbackControlsRowHeight(contentHeight: 80, stacked: true, showAudience: true), 178);
      expect(playbackControlsRowHeight(contentHeight: 80, stacked: false, showAudience: true), 96);
      expect(playbackControlsRowHeight(contentHeight: 80, stacked: true, showAudience: false), 96);
      // 2 倍字体下 chip 自身更高，行高随之增长，避免底部被标签栏遮住。
      expect(playbackControlsRowHeight(contentHeight: 40, stacked: true, showAudience: true, textScale: 2), 98);
      // 一个 chip 都没有（网页播放：清晰度/线路为 null、未 PK 时也没有分屏）：
      // 48dp 的触控下限不再适用，只剩文字 + 8 的呼吸空间。48 → 36 省下的
      // 12dp 是页脚白卡变矮的那一截。
      expect(playbackControlsRowHeight(contentHeight: 28, stacked: false, showAudience: true, hasChips: false), 36);
      // 热度缺失 + 没有 chip：整行没有东西可画，不能还占着高度。
      expect(playbackControlsRowHeight(contentHeight: 28, stacked: false, showAudience: false, hasChips: false), 0);
      // 有 chip 时仍然受 48dp 触控下限约束，收窄不能漏到普通房间。
      expect(playbackControlsRowHeight(contentHeight: 28, stacked: false, showAudience: true), 48);
    });

    test('窄窗口或无 chip 时不再硬拆两行', () {
      // 320dp 窄窗 + 有 chip：仍然按「热度在上、chip 在下」拆两行。
      expect(resolvePlaybackControlsStacked(width: 320, textScale: 1, showAudience: true, hasChips: true), isTrue);
      // 同样窄，但没有 chip（网页播放）：拆出来的下半行是空的，不许拆。
      expect(resolvePlaybackControlsStacked(width: 320, textScale: 1, showAudience: true, hasChips: false), isFalse);
      // 2 倍字号 + 有 chip：拆。
      expect(resolvePlaybackControlsStacked(width: 600, textScale: 2, showAudience: true, hasChips: true), isTrue);
      // IPTV 不显示热度，行里没有可画的东西，连堆叠都不该发生。
      expect(resolvePlaybackControlsStacked(width: 320, textScale: 1, showAudience: false, hasChips: true), isFalse);
      // 宽窗口 + 有 chip：一行放得下，不拆。
      expect(resolvePlaybackControlsStacked(width: 393, textScale: 1, showAudience: true, hasChips: true), isFalse);
    });

    testWidgets('phone-width meta row fits quality and line on one line', (tester) async {
      _useViewport(tester, const Size(393, 800));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 393,
                height: 48,
                child: PlaybackControlsLayout(
                  audience: const Text('热度 183.1万'),
                  quality: const Text('超清 ↓'),
                  line: const Text('线路1 ↓'),
                  showAudience: true,
                  stacked: false,
                  audienceHeight: 20,
                  selectorHeight: 48,
                ),
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      final quality = tester.getRect(find.text('超清 ↓'));
      final line = tester.getRect(find.text('线路1 ↓'));
      final audience = tester.getRect(find.text('热度 183.1万'));
      // 同一行：三者中心线一致，热度和它右侧的分隔线排在 chip 之前。
      expect(audience.center.dy, closeTo(quality.center.dy, 1));
      expect(quality.center.dy, closeTo(line.center.dy, 1));
      expect(quality.left, lessThan(line.left));
      // chip 之间只留 8dp，不再各自撑满半行。
      expect(line.left - quality.right, closeTo(8, 1.5));
    });

    testWidgets('热度保持完整，不被中段的弹性空白挤成省略号', (tester) async {
      // 实测出来的真实缺陷：`Flexible` 和 `Spacer` 都是 flex 1 时平分剩余宽度，
      // 热度只拿到一半 —— 真机上显示成「热度 599....」，数字被吃掉，而中间
      // 还空着几十 dp。这条用例盯住它。
      _useViewport(tester, const Size(393, 800));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 393,
                height: 48,
                child: PlaybackControlsLayout(
                  audience: const Text('热度 599.3万'),
                  quality: const Text('蓝光4M'),
                  line: const Text('线路1'),
                  showAudience: true,
                  stacked: false,
                  audienceHeight: 20,
                  selectorHeight: 48,
                ),
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      // 文字被画家完整排出来时，Text 的 rect 就是它的自然宽度；被省略号截断时
      // 宽度会缩到 flex 给的那一份。两者差得很大，可以直接量。
      final audience = tester.getRect(find.text('热度 599.3万'));
      final quality = tester.getRect(find.text('蓝光4M'));
      expect(audience.width, greaterThan(80), reason: '热度文字被压窄就是被省略号截断的信号（实测截断时约 70dp 以内）');
      expect(quality.left - audience.right, greaterThan(20), reason: '热度完整之后，中间仍应留出可观的弹性空白');
      expect(quality.left, greaterThan(150), reason: 'chips 依然靠右');
    });

    testWidgets('网页播放：清晰度/线路缺省，分屏 chip 顶到最右', (tester) async {
      _useViewport(tester, const Size(393, 800));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 393,
                height: 48,
                child: PlaybackControlsLayout(
                  audience: const Text('热度 183.1万'),
                  // 网页播放没有原生流，这两个位置整个不参与布局。
                  split: const Text('PK 分屏'),
                  showAudience: true,
                  stacked: false,
                  audienceHeight: 20,
                  selectorHeight: 48,
                ),
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      final audience = tester.getRect(find.text('热度 183.1万'));
      final split = tester.getRect(find.text('PK 分屏'));
      // 新版式：热度贴左，chips 贴右，中间是一段弹性空白，没有分隔线。
      // 注意量的是**文字**的 rect，不是 chip 容器的边缘 —— 容器自带内边距，
      // 拿它去和父级边界比会差出十几 dp，断言就变成在测 padding 而不是对齐。
      expect(audience.left, closeTo(0, 1.5), reason: '热度必须左对齐');
      expect(split.right, greaterThan(330), reason: '分屏 chip 的文字必须落在行的右半侧');
      expect(split.left - audience.right, greaterThan(40), reason: '中间应留出弹性空白，而不是把三者挤在左边');
      expect(audience.center.dy, closeTo(split.center.dy, 1));
    });

    testWidgets('热度与清晰度之间不再有竖线分隔', (tester) async {
      _useViewport(tester, const Size(393, 800));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 393,
                height: 48,
                child: PlaybackControlsLayout(
                  audience: const Text('热度 183.1万'),
                  quality: const Text('蓝光4M'),
                  line: const Text('线路1'),
                  showAudience: true,
                  stacked: false,
                  audienceHeight: 20,
                  selectorHeight: 48,
                ),
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      // 用户明确要求「热度与清晰度之间的分割线去掉」。用「两段之间是否存在
      // 一条又窄又高的容器」来断言，比找类名更稳 —— 以后哪怕换成 Container
      // 手写，只要尺寸像分隔线就会被抓住。
      final Iterable<Rect> tallNarrow = tester
          .widgetList<Widget>(find.byType(Container))
          .map((w) => find.byWidget(w))
          .map((finder) => tester.getRect(finder))
          .where((r) => r.width <= 2 && r.height >= 8 && r.height <= 24);
      expect(tallNarrow, isEmpty, reason: '热度和清晰度之间不该再有竖线');
    });

    testWidgets('热度缺失时不占位：清晰度/线路直接靠右', (tester) async {
      _useViewport(tester, const Size(393, 800));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 393,
                height: 48,
                child: PlaybackControlsLayout(
                  // 热度没有值 → AudienceInfo 返回零尺寸，这里用同尺寸占位模拟。
                  audience: const SizedBox.shrink(),
                  quality: const Text('蓝光4M'),
                  line: const Text('线路1'),
                  showAudience: false,
                  stacked: false,
                  audienceHeight: 20,
                  selectorHeight: 48,
                ),
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      final quality = tester.getRect(find.text('蓝光4M'));
      final line = tester.getRect(find.text('线路1'));
      expect(quality.left, greaterThan(150), reason: '没有热度时，chips 仍应整体靠右而不是贴左');
      expect(line.left, greaterThan(quality.left), reason: '线路排在清晰度右边');
      expect(line.right, greaterThan(300), reason: '最后一个 chip 落在行的右半侧');
    });

    testWidgets('网页播放：没有任何 chip 时不画分隔线', (tester) async {
      _useViewport(tester, const Size(393, 800));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 393,
                height: 48,
                child: PlaybackControlsLayout(
                  audience: const Text('热度 183.1万'),
                  showAudience: true,
                  stacked: false,
                  audienceHeight: 20,
                  selectorHeight: 48,
                ),
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      // 没有任何 chip 时，行里只剩热度，右边界不该有任何东西吊在行尾 ——
      // 早先版本的「分隔线」在没有下文时会变成一根孤立的竖线。
      final audience = tester.getRect(find.text('热度 183.1万'));
      final Iterable<Rect> tallNarrow = tester
          .widgetList<Widget>(find.byType(Container))
          .map((w) => find.byWidget(w))
          .map((finder) => tester.getRect(finder))
          .where((r) => r.width <= 2 && r.height >= 8 && r.height <= 24);
      expect(tallNarrow, isEmpty, reason: '没有 chip 时行里不该有任何竖线');
      expect(audience.left, closeTo(0, 1.5), reason: '热度仍然贴左');
    });

    testWidgets('网页播放只剩热度：控制行收窄到文字高度，不留 48dp 的触控空白', (tester) async {
      _useViewport(tester, const Size(393, 800));
      // 20dp 文字 + 8dp 呼吸 = 28dp，正是 [playbackControlsRowHeight] 在
      // hasChips: false 下给出的高度。以前这里固定 48dp，上下各多出 10dp 死白。
      const double narrowed = 28;
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 393,
                height: narrowed,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 12, 0),
                  child: PlaybackControlsLayout(
                    audience: Text('观看 139'),
                    showAudience: true,
                    stacked: false,
                    audienceHeight: 20,
                    selectorHeight: 48,
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      // 收窄后不能溢出：布局层已经按「无 chip」算高，若这里再按 chip 的
      // selectorHeight 排就会顶出条纹。
      expect(tester.takeException(), isNull);
      final audience = tester.getRect(find.text('观看 139'));
      expect(audience.height, lessThanOrEqualTo(narrowed));
      expect(audience.center.dy, closeTo(narrowed / 2, 1), reason: '文字在收窄后的行里仍然垂直居中');
    });
  });

  group('resolveLivePlayNormalLayout', () {
    test('窄窗口始终上下堆叠', () {
      for (final portrait in [true, false]) {
        expect(
          resolveLivePlayNormalLayout(width: 360, isPortraitSource: portrait, splitBySourceOrientation: true),
          LivePlayNormalLayoutKind.portraitStack,
        );
      }
      expect(
        resolveLivePlayNormalLayout(
          width: livePlayPortraitStackMaxWidth,
          isPortraitSource: false,
          splitBySourceOrientation: true,
        ),
        LivePlayNormalLayoutKind.portraitStack,
      );
    });

    test('宽窗口按直播源方向选择分屏拓扑', () {
      expect(
        resolveLivePlayNormalLayout(width: 900, isPortraitSource: true, splitBySourceOrientation: true),
        LivePlayNormalLayoutKind.desktopSplit,
      );
      expect(
        resolveLivePlayNormalLayout(width: 900, isPortraitSource: false, splitBySourceOrientation: true),
        LivePlayNormalLayoutKind.landscapeStack,
      );
      expect(
        resolveLivePlayNormalLayout(
          width: livePlayPortraitStackMaxWidth + 0.5,
          isPortraitSource: false,
          splitBySourceOrientation: true,
        ),
        LivePlayNormalLayoutKind.landscapeStack,
      );
    });

    test('未开启源方向分屏的平台保持原有左右分屏', () {
      expect(resolveLivePlayNormalLayout(width: 900, isPortraitSource: false), LivePlayNormalLayoutKind.desktopSplit);
      expect(resolveLivePlayNormalLayout(width: 900, isPortraitSource: true), LivePlayNormalLayoutKind.desktopSplit);
    });
  });

  group('resolveCompatibilityVideoHeight', () {
    test('竖屏源受 0.6 上限约束，而不是按源比例拉满', () {
      // 360 / (9/16) = 640 > 700 * 0.6 = 420
      expect(
        resolveCompatibilityVideoHeight(availableWidth: 360, availableHeight: 700, sourceAspectRatio: 9 / 16),
        closeTo(420, 0.01),
      );
    });

    test('横屏源沿用自身 16:9 高度', () {
      // 360 / (16/9) = 202.5 < 420
      expect(
        resolveCompatibilityVideoHeight(availableWidth: 360, availableHeight: 700, sourceAspectRatio: 16 / 9),
        closeTo(202.5, 0.01),
      );
    });

    test('源比例未知或非法时退回 16:9', () {
      for (final ratio in [0.0, -1.0, double.nan, double.infinity]) {
        expect(
          resolveCompatibilityVideoHeight(availableWidth: 360, availableHeight: 700, sourceAspectRatio: ratio),
          closeTo(202.5, 0.01),
          reason: 'ratio=$ratio',
        );
      }
    });

    test('极端窄高约束不会挤掉画质栏与弹幕区', () {
      final height = resolveCompatibilityVideoHeight(
        availableWidth: 360,
        availableHeight: 100,
        sourceAspectRatio: 9 / 16,
      );
      expect(height, lessThanOrEqualTo(100 - 56));
      expect(height, greaterThanOrEqualTo(0));
    });

    test('零宽返回 0 而不是 NaN', () {
      expect(resolveCompatibilityVideoHeight(availableWidth: 0, availableHeight: 700, sourceAspectRatio: 9 / 16), 0);
    });
  });

  group('LivePlayNormalLayout · 兼容 16:9（需求 A）', () {
    testWidgets('T1 竖屏源：画面按源比例完整显示，弹幕区仍有可用高度', (tester) async {
      _useViewport(tester, const Size(360, 700));
      await tester.pumpWidget(
        _layout(
          isPortraitSource: true,
          sourceAspectRatio: 9 / 16,
          mode: PortraitLayoutMode.compatibility,
          expandVideo: true,
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('live-play-compatibility-video')), findsOneWidget);
      expect(find.byKey(const ValueKey('live-play-portrait-danmaku')), findsOneWidget);

      final video = tester.getSize(find.byKey(_videoKey));
      final danmaku = tester.getSize(find.byKey(_danmakuKey));

      // 视频区 = min(360/(9/16), 0.6*700) = 420，而不是固定的 16:9 高度 202.5。
      expect(video.width, closeTo(360, 0.01));
      expect(video.height, closeTo(420, 0.01));
      // 弹幕区拿到剩余空间，不会被压成一两条。
      expect(danmaku.height, closeTo(700 - 420 - _resolutionHeight - 1, 0.01));
      expect(danmaku.height, greaterThan(200));
    });

    testWidgets('T10 横屏源：兼容 16:9 不改变原有画面比例与弹幕布局', (tester) async {
      _useViewport(tester, const Size(360, 700));
      await tester.pumpWidget(
        _layout(
          isPortraitSource: false,
          sourceAspectRatio: 16 / 9,
          mode: PortraitLayoutMode.compatibility,
          expandVideo: true,
        ),
      );

      expect(tester.takeException(), isNull);
      final video = tester.getSize(find.byKey(_videoKey));
      expect(video.height, closeTo(202.5, 0.01));
      expect(tester.getSize(find.byKey(_danmakuKey)).height, closeTo(700 - 202.5 - _resolutionHeight - 1, 0.01));
    });

    testWidgets('T11 源尺寸未知：使用稳定回退且不溢出', (tester) async {
      _useViewport(tester, const Size(360, 700));
      await tester.pumpWidget(
        _layout(
          isPortraitSource: false,
          sourceAspectRatio: double.nan,
          mode: PortraitLayoutMode.compatibility,
          expandVideo: true,
        ),
      );
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byKey(_videoKey)).height, closeTo(202.5, 0.01));
    });

    testWidgets('T16 极端窗口尺寸不溢出', (tester) async {
      for (final size in const [Size(320, 240), Size(240, 180), Size(900, 260)]) {
        _useViewport(tester, size);
        await tester.pumpWidget(
          _layout(
            isPortraitSource: true,
            sourceAspectRatio: 9 / 16,
            mode: PortraitLayoutMode.compatibility,
            expandVideo: true,
          ),
        );
        expect(tester.takeException(), isNull, reason: 'size=$size');
      }
    });
  });

  group('LivePlayNormalLayout · 竖屏堆叠（需求 B）', () {
    testWidgets('T2 竖屏源不再出现可拖拽的弹幕面板，页面只有一条竖向堆叠', (tester) async {
      const size = Size(360, 700);
      _useViewport(tester, size);
      await tester.pumpWidget(_layout(isPortraitSource: true, sourceAspectRatio: 9 / 16));
      expect(tester.takeException(), isNull);

      // 花椒这类竖屏原生源以前会在视频下方长出一条三档可拖拽的 sheet。
      // 现在它必须完全不存在：没有面板、没有拖拽手柄、也没有「拖到底进全屏」。
      expect(find.byKey(const ValueKey('live-play-portrait-sheet')), findsNothing);
      expect(find.byKey(const ValueKey('live-play-portrait-sheet-handle')), findsNothing);
      expect(find.byKey(const ValueKey('portrait-fullscreen-enter-hint')), findsNothing);

      // 页面结构是视频区 → 控制行 → 弹幕列表，三段互不重叠。
      final videoRect = tester.getRect(find.byKey(_videoKey));
      final controlsRect = tester.getRect(find.byKey(const ValueKey('probe-controls')));
      final danmakuRect = tester.getRect(find.byKey(_danmakuKey));
      expect(controlsRect.top, greaterThanOrEqualTo(videoRect.bottom - 0.01));
      expect(danmakuRect.top, greaterThanOrEqualTo(controlsRect.bottom - 0.01));
      expect(danmakuRect.height, greaterThan(0));
    });

    testWidgets('T3 竖屏源视频区不覆盖弹幕列表，且列表拿到保底高度', (tester) async {
      const size = Size(360, 700);
      _useViewport(tester, size);
      await tester.pumpWidget(_layout(isPortraitSource: true, sourceAspectRatio: 9 / 16));

      final videoRect = tester.getRect(find.byKey(_videoKey));
      final danmakuRect = tester.getRect(find.byKey(_danmakuKey));
      expect(videoRect.bottom, lessThanOrEqualTo(danmakuRect.top + 0.01));
      expect(videoRect.height, greaterThan(0));
      // 弹幕列表不会被一个过高的竖屏画面挤没。
      expect(danmakuRect.height, greaterThanOrEqualTo(100));
    });

    testWidgets('T9 沉浸模式给画面更多空间，但列表仍在页面内', (tester) async {
      const size = Size(360, 700);
      _useViewport(tester, size);
      double videoHeightFor(PortraitLayoutMode mode) => resolvePortraitStackVideoHeight(
        availableWidth: size.width,
        availableHeight: size.height,
        sourceAspectRatio: 9 / 16,
        mode: mode,
      );
      expect(videoHeightFor(PortraitLayoutMode.immersive), greaterThan(videoHeightFor(PortraitLayoutMode.balanced)));

      await tester.pumpWidget(
        _layout(isPortraitSource: true, sourceAspectRatio: 9 / 16, mode: PortraitLayoutMode.immersive),
      );
      expect(tester.takeException(), isNull);
      final danmakuRect = tester.getRect(find.byKey(_danmakuKey));
      expect(danmakuRect.height, greaterThan(0));
      expect(danmakuRect.bottom, lessThanOrEqualTo(size.height + 0.01));
    });
  });

  group('LivePlayNormalLayout · 分屏拓扑（需求 C）', () {
    testWidgets('T4 展开 + 竖屏源：保持左右分屏，画面按竖屏比例撑满高度', (tester) async {
      _useViewport(tester, const Size(900, 700));
      await tester.pumpWidget(
        _layout(isPortraitSource: true, sourceAspectRatio: 9 / 16, splitBySourceOrientation: true),
      );
      expect(find.byKey(const ValueKey('live-play-desktop-split')), findsOneWidget);
      expect(find.byKey(const ValueKey('live-play-landscape-stack')), findsNothing);

      final videoRect = tester.getRect(find.byKey(_videoKey));
      final danmakuRect = tester.getRect(find.byKey(_danmakuKey));
      expect(videoRect.right, lessThanOrEqualTo(danmakuRect.left + 0.01));

      // 左区宽度由源比例决定（700 × 9/16 = 393.75），不再是把 9:16 塞进
      // 16:9 横框后剩下的中间一条；高度撑满整个可用高度。
      expect(videoRect.width, closeTo(700 * 9 / 16, 0.01));
      expect(videoRect.height, closeTo(700, 0.01));
      expect(videoRect.width / videoRect.height, closeTo(9 / 16, 0.001));
      // 省下来的宽度归弹幕区。
      expect(danmakuRect.width, closeTo(900 - 700 * 9 / 16, 0.01));
    });

    testWidgets('T14 展开 + 竖屏源 + 旋转成宽扁窗口：左区按比例收窄且不溢出', (tester) async {
      _useViewport(tester, const Size(1100, 450));
      await tester.pumpWidget(
        _layout(isPortraitSource: true, sourceAspectRatio: 9 / 16, splitBySourceOrientation: true),
      );
      expect(tester.takeException(), isNull);
      final videoRect = tester.getRect(find.byKey(_videoKey));
      expect(videoRect.height, closeTo(450, 0.01));
      expect(videoRect.width, closeTo(450 * 9 / 16, 0.01));
      // 弹幕区至少保留最小宽度。
      expect(
        tester.getRect(find.byKey(_danmakuKey)).width,
        greaterThanOrEqualTo(LivePlayNormalLayout.minimumDesktopSplitPanelWidth - 0.01),
      );
    });

    testWidgets('T5 展开 + 横屏源：改为上下分屏，弹幕区拿到保底高度', (tester) async {
      _useViewport(tester, const Size(900, 700));
      await tester.pumpWidget(
        _layout(isPortraitSource: false, sourceAspectRatio: 16 / 9, splitBySourceOrientation: true),
      );
      expect(find.byKey(const ValueKey('live-play-landscape-stack')), findsOneWidget);
      expect(find.byKey(const ValueKey('live-play-desktop-split')), findsNothing);

      final videoRect = tester.getRect(find.byKey(_videoKey));
      final danmakuRect = tester.getRect(find.byKey(_danmakuKey));
      expect(videoRect.bottom, lessThanOrEqualTo(danmakuRect.top + 0.01));
      // 默认保底 220，视频拿剩下的高度。
      expect(danmakuRect.height, closeTo(220, 0.01));
      expect(videoRect.height, closeTo(700 - 220 - _resolutionHeight - 1, 0.01));
      expect(tester.takeException(), isNull);
    });

    testWidgets('T15 展开 + 横屏源 + 旋转成宽扁窗口：弹幕区仍保留设置的高度', (tester) async {
      // 旋转后宽度暴涨：16:9 视频按宽度撑满会吃掉整页，这正是 Issue 里
      // 「视频挤占下方弹幕列表空间」的场景。
      _useViewport(tester, const Size(1100, 450));
      await tester.pumpWidget(
        _layout(
          isPortraitSource: false,
          sourceAspectRatio: 16 / 9,
          splitBySourceOrientation: true,
          landscapeDanmakuHeight: 240,
        ),
      );
      expect(tester.takeException(), isNull);
      final videoRect = tester.getRect(find.byKey(_videoKey));
      final danmakuRect = tester.getRect(find.byKey(_danmakuKey));
      expect(danmakuRect.height, closeTo(240, 0.01));
      expect(videoRect.bottom, lessThanOrEqualTo(danmakuRect.top + 0.01));
      expect(videoRect.height, closeTo(450 - 240 - _resolutionHeight - 1, 0.01));
      // 视频在剩余高度里按 16:9 内缩，宽度不再撑满整页。
      expect(videoRect.width, lessThanOrEqualTo(1100 + 0.01));
      expect(videoRect.width / videoRect.height, closeTo(16 / 9, 0.01));
    });

    testWidgets('T6 折叠状态：竖屏与横屏源都保持原有上下堆叠', (tester) async {
      _useViewport(tester, const Size(360, 700));
      for (final portrait in [true, false]) {
        await tester.pumpWidget(
          _layout(
            isPortraitSource: portrait,
            sourceAspectRatio: portrait ? 9 / 16 : 16 / 9,
            splitBySourceOrientation: true,
            // 竖屏源自适应面板时画面撑满，横屏源沿用 16:9 画面。
            expandVideo: portrait,
          ),
        );
        expect(find.byKey(const ValueKey('live-play-desktop-split')), findsNothing);
        expect(find.byKey(const ValueKey('live-play-landscape-stack')), findsNothing);
        expect(find.byKey(const ValueKey('live-play-portrait-stack')), findsOneWidget);
      }
    });

    testWidgets('T7 窗口尺寸变化后重新选择拓扑', (tester) async {
      // 折叠态（窄窗口）先建立上下堆叠，再展开成宽窗口，布局必须重算。
      _useViewport(tester, const Size(360, 700));
      await tester.pumpWidget(
        _layout(isPortraitSource: false, sourceAspectRatio: 16 / 9, splitBySourceOrientation: true),
      );
      expect(find.byKey(const ValueKey('live-play-portrait-stack')), findsOneWidget);

      tester.view.physicalSize = const Size(900, 700);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('live-play-landscape-stack')), findsOneWidget);
      expect(find.byKey(const ValueKey('live-play-portrait-stack')), findsNothing);
    });

    testWidgets('T8 直播源方向变化后重新选择拓扑', (tester) async {
      _useViewport(tester, const Size(900, 700));
      await tester.pumpWidget(
        _layout(isPortraitSource: false, sourceAspectRatio: 16 / 9, splitBySourceOrientation: true),
      );
      expect(find.byKey(const ValueKey('live-play-landscape-stack')), findsOneWidget);

      await tester.pumpWidget(
        _layout(isPortraitSource: true, sourceAspectRatio: 9 / 16, splitBySourceOrientation: true),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('live-play-desktop-split')), findsOneWidget);
      expect(find.byKey(const ValueKey('live-play-landscape-stack')), findsNothing);
    });

    testWidgets('T13 非 Android 宽窗口不受源方向分屏影响', (tester) async {
      _useViewport(tester, const Size(900, 700));
      await tester.pumpWidget(
        _layout(isPortraitSource: false, sourceAspectRatio: 16 / 9, splitBySourceOrientation: false),
      );
      expect(find.byKey(const ValueKey('live-play-desktop-split')), findsOneWidget);
    });
  });
}
