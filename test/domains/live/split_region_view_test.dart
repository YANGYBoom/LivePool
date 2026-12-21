import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/split_region.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/split_region_view.dart';

/// 一个尺寸固定、能被变换的替身画面。
///
/// 用 `SizedBox` 而不是真实播放器：这里要验的是「裁剪层把画面放到哪、裁了多少」，
/// 跟解码无关。真实播放器在测试环境里是平台视图，拿它的尺寸反而不可靠。
Widget stubVideo({double width = 400, double height = 300}) {
  return SizedBox(width: width, height: height, child: const ColoredBox(color: Color(0xFF00FF00)));
}

void main() {
  group('SplitRegionView', () {
    testWidgets('没选区域时原样返回，不插 ClipRect', (WidgetTester tester) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SplitRegionView(
            region: null,
            videoWidget: stubVideo(),
            videoWidth: 1600,
            videoHeight: 900,
          ),
        ),
      );
      // 没有 ClipRect 就是没有裁剪层：弹幕和画面之间不该多出任何东西。
      expect(find.byType(ClipRect), findsNothing);
      expect(find.byType(Transform), findsNothing);
    });

    testWidgets('区域非法时同样不裁', (WidgetTester tester) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SplitRegionView(
            region: const SplitRegion(left: 0.8, top: 0, width: 0.5, height: 1),
            videoWidget: stubVideo(),
            videoWidth: 1600,
            videoHeight: 900,
          ),
        ),
      );
      expect(find.byType(ClipRect), findsNothing);
    });

    testWidgets('尺寸没到（宽高为 0）时不裁，也不猜 16:9', (WidgetTester tester) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: 400,
              height: 300,
              child: SplitRegionView(
                region: const SplitRegion(left: 0, top: 0, width: 0.5, height: 1),
                videoWidget: stubVideo(),
                videoWidth: 0,
                videoHeight: 0,
              ),
            ),
          ),
        ),
      );
      expect(find.byType(ClipRect), findsNothing);
    });

    testWidgets('选中左半区后插入 ClipRect，并按 2 倍放大', (WidgetTester tester) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: 400,
              height: 400,
              child: SplitRegionView(
                region: const SplitRegion(left: 0, top: 0, width: 0.5, height: 0.5),
                videoWidget: stubVideo(width: 400, height: 400),
                videoWidth: 400,
                videoHeight: 400,
              ),
            ),
          ),
        ),
      );

      // 400×400 视口，画面也是 400×400（显示区等于视口），
      // 左半区 200×200 → cover 需要 scale = 400/200 = 2。
      final Transform transform = tester.widget<Transform>(find.byType(Transform));
      final Matrix4 matrix = transform.transform;
      expect(matrix.getMaxScaleOnAxis(), closeTo(2, 0.0001));
    });

    testWidgets('裁剪层只包画面，外层控件尺寸不被改变', (WidgetTester tester) async {
      // 这是这个功能最容易破的约束：裁剪必须局限在画面这一层。
      // 如果从小往外套了 Stack，会把弹幕、控制条一起放大裁掉。
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: 400,
              height: 400,
              child: Stack(
                children: <Widget>[
                  SplitRegionView(
                    region: const SplitRegion(left: 0, top: 0, width: 0.5, height: 1),
                    videoWidget: stubVideo(width: 400, height: 400),
                    videoWidth: 400,
                    videoHeight: 400,
                  ),
                  // 弹幕 / 控制条的替身，必须是画面的兄弟节点。
                  const Positioned(left: 0, right: 0, bottom: 0, child: SizedBox(height: 40)),
                ],
              ),
            ),
          ),
        ),
      );

      // ClipRect 只包含画面，不该包含那个 40 高的兄弟节点。
      final Finder clip = find.byType(ClipRect);
      expect(clip, findsOneWidget);
      final Rect clipRect = tester.getRect(clip);
      final Rect siblingRect = tester.getRect(find.byType(SizedBox).last);
      expect(clipRect.height, 400);
      expect(clipRect.overlaps(siblingRect), isTrue, reason: '兄弟节点叠在画面上，不是被裁进去');
      // 裁剪层的祖先里没有把它放大：ClipRect 自身尺寸仍是视口尺寸。
      expect(clipRect.width, closeTo(400, 0.001));
    });
  });

  group('splitRegionFor', () {
    test('没在播放时不裁', () {
      expect(
        splitRegionFor(
          requested: const SplitRegion(left: 0, top: 0, width: 0.5, height: 1),
          isPlaying: false,
          videoWidth: 1600,
          videoHeight: 900,
        ),
        isNull,
      );
    });

    test('尺寸缺失时不裁', () {
      expect(
        splitRegionFor(
          requested: const SplitRegion(left: 0, top: 0, width: 0.5, height: 1),
          isPlaying: true,
          videoWidth: 0,
          videoHeight: 900,
        ),
        isNull,
      );
    });

    test('请求为空时返回 null', () {
      expect(splitRegionFor(requested: null, isPlaying: true, videoWidth: 1600, videoHeight: 900), isNull);
    });

    test('条件齐备时原样返回请求的区域', () {
      const SplitRegion region = SplitRegion(left: 0.5, top: 0, width: 0.5, height: 1);
      expect(splitRegionFor(requested: region, isPlaying: true, videoWidth: 1600, videoHeight: 900), region);
    });
  });
}