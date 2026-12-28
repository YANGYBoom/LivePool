import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/player/presentation/split_layout_detector.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/split_region.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/video_controller.dart';

/// 「换了一套格子以后，用户正看着的那个人还算不算同一个人」。
///
/// 这条规则写错不会抛异常：选区留在原地，画面停在一块半格上 —— 用户看到的
/// 就是「切过去以后被放大拉伸、还糊」。所以逐条钉住。
void main() {
  SplitLayout twoCells() => SplitLayout(
    columns: 2,
    rows: 1,
    cells: const <SplitCell>[
      SplitCell(index: 0, row: 0, column: 0, left: 0, top: 0, width: 0.5, height: 1),
      SplitCell(index: 1, row: 0, column: 1, left: 0.5, top: 0, width: 0.5, height: 1),
    ],
    confidence: 0.9,
  );

  SplitLayout fourCells() => SplitLayout(
    columns: 2,
    rows: 2,
    cells: const <SplitCell>[
      SplitCell(index: 0, row: 0, column: 0, left: 0, top: 0, width: 0.5, height: 0.5),
      SplitCell(index: 1, row: 0, column: 1, left: 0.5, top: 0, width: 0.5, height: 0.5),
      SplitCell(index: 2, row: 1, column: 0, left: 0, top: 0.5, width: 0.5, height: 0.5),
      SplitCell(index: 3, row: 1, column: 1, left: 0.5, top: 0.5, width: 0.5, height: 0.5),
    ],
    confidence: 0.9,
  );

  test('没选区就没有可跟的东西', () {
    expect(reconcileSplitRegion(selected: null, previous: twoCells(), next: fourCells()), isNull);
  });

  test('手动选的通用分区不依附格子，布局变了也原样保留', () {
    const SplitRegion manual = SplitRegion(left: 0.25, top: 0, width: 0.5, height: 1);
    expect(
      reconcileSplitRegion(selected: manual, previous: twoCells(), next: fourCells()),
      same(manual),
      reason: '「中间」「右下」这类分区是几何选择，不是某一格',
    );
  });

  test('同一格还在新布局里 → 原样保留（不跟着微调抖动）', () {
    const SplitRegion left = SplitRegion(left: 0, top: 0, width: 0.5, height: 0.5);
    expect(reconcileSplitRegion(selected: left, previous: fourCells(), next: fourCells()), same(left));
  });

  test('格子换了位置 → 按旧中心点重新落位', () {
    // 2 格 → 4 格：原来的右半幅（中心 0.75, 0.5）在新布局里正好落在右下格。
    const SplitRegion right = SplitRegion(left: 0.5, top: 0, width: 0.5, height: 1);
    final SplitRegion? next = reconcileSplitRegion(selected: right, previous: twoCells(), next: fourCells());
    expect(next, isNotNull);
    expect(next!.left, 0.5);
    expect(next.top, 0.5);
    expect(next.width, 0.5);
    expect(next.height, 0.5);
  });

  test('中心点落在分隔带上 → 恢复整幅画面', () {
    // 上一套是左右两半；新布局把左半切成上下两格，中间留了一道缝。
    // 原来选的左半幅既不是新布局里的某一格，中心点也正好落在缝上。
    final SplitLayout seamed = SplitLayout(
      columns: 2,
      rows: 2,
      cells: const <SplitCell>[
        SplitCell(index: 0, row: 0, column: 0, left: 0, top: 0, width: 0.5, height: 0.46),
        SplitCell(index: 1, row: 0, column: 1, left: 0.5, top: 0, width: 0.5, height: 0.46),
        SplitCell(index: 2, row: 1, column: 0, left: 0, top: 0.54, width: 0.5, height: 0.46),
        SplitCell(index: 3, row: 1, column: 1, left: 0.5, top: 0.54, width: 0.5, height: 0.46),
      ],
      confidence: 0.9,
    );
    const SplitRegion leftHalf = SplitRegion(left: 0, top: 0, width: 0.5, height: 1);
    expect(
      reconcileSplitRegion(selected: leftHalf, previous: twoCells(), next: seamed),
      isNull,
      reason: '接不住就退出单人视角，别把用户留在一块奇怪的局部里',
    );
  });

  test('新布局解析失败（null）→ 恢复整幅画面', () {
    const SplitRegion left = SplitRegion(left: 0, top: 0, width: 0.5, height: 1);
    expect(reconcileSplitRegion(selected: left, previous: twoCells(), next: null), isNull);
  });
}
