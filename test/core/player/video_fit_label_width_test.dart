import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/player/presentation/danmaku/player_danmaku_actions.dart';

/// 控制条画幅按钮的文字标签宽度策略。
///
/// 用户报的现象：「这几个控制按钮感觉有点挤压」，截图里画幅按钮显示成
/// 「默认比亻」—— 最后一个字被裁掉了。不是审美问题，是横向溢出后
/// `SingleChildScrollView` 的 hardEdge 把内容切了。
///
/// 宽度账（393dp 手机，容器左右各 8dp）：
/// - 可用 377dp
/// - 滚动区外钉住的全屏按钮：48dp + 8dp 间隔 = 56dp
/// - 滚动区内：8dp 左内边距 + 左组 4 按钮 × 48dp + 右组「分屏(48) + 画幅(72)」
///   = 8 + 192 + 120 = 320dp
/// - 合计 376dp ≈ 377dp，任何额外像素都会溢出。而实际右组还有 tooltip 内边距，
///   于是「例」字被切。
///
/// 所以窄窗口必须只画图标。这组测试盯住阈值和边界。
void main() {
  group('画幅按钮标签的宽度策略', () {
    test('手机竖屏宽度下一律用图标，不再画文字', () {
      // 主流手机逻辑宽度：360dp（小屏）到 430dp（大屏 Pro Max）。
      for (final width in <double>[320, 360, 375, 393, 412, 430, 440]) {
        expect(
          shouldUseCompactVideoFitLabel(width),
          isTrue,
          reason: '$width dp 的手机内联控制条放不下四个汉字的标签',
        );
      }
    });

    test('宽窗口保留文字标签', () {
      // 平板 / 折叠屏展开 / 桌面窗口有横向空间，直接显示「默认比例」更好认。
      for (final width in <double>[480, 600, 760, 1024, 1440]) {
        expect(shouldUseCompactVideoFitLabel(width), isFalse, reason: '$width dp 空间足够');
      }
    });

    test('阈值本身落在跨界点上，取「够宽」那一侧', () {
      // 480 是策略声明的阈值。等于阈值时按宽窗口处理，避免边界抖动。
      expect(shouldUseCompactVideoFitLabel(479.9), isTrue);
      expect(shouldUseCompactVideoFitLabel(480), isFalse);
    });

    test('尺寸尚未测量时按窄窗口处理', () {
      // LayoutBuilder 首帧可能给出 Infinity（无约束父级），此时不能赌自己够宽：
      // 赌错的代价是标签被裁，画图标只损失一点文字信息。
      for (final width in <double>[double.infinity, double.nan]) {
        expect(shouldUseCompactVideoFitLabel(width), isTrue, reason: 'width=$width');
      }
    });
  });
}