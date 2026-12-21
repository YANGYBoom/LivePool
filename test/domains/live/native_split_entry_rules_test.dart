import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/split_region.dart';

/// 原生流房间「PK 分屏」入口的判定规则（画面侧：分区几何与合法性）。
///
/// 显隐规则本身（什么时候给入口）由 `control_bar_entry_rules_test.dart` 和
/// `shouldShowSplitRegionEntry` 固定。这里守的是另一半：**一旦给了入口，
/// 点下去必须真能裁出东西**。这两半分开守，是因为它们坏掉的表现不同 ——
/// 显隐错表现为「没有按钮」（用户看得见），几何错表现为「点了没反应」
/// （用户只会以为功能坏了，连报错都没有）。
///
/// 几何这半边曾经踩过的坑：
/// 1. 预设只覆盖左右分屏，而识别打开面板时列的是「认出的格子」。识别没跑完
///    或置信度不够时退回预设，此时上下分屏的房间拿到的是一个左右分屏面板，
///    点左半只会裁到上半格的一条边。
/// 2. 归一化坐标 `left + width` 写超 1 —— 越界的矩形被 `setSplitRegion`
///    静默丢弃，同样是「点了没反应」。
///
/// 现在的规则：左右、上下、四宫格三种预设都要合法、互不重叠、拼满整幅；
/// 任何预设面积退化成 0 也算不合法。
void main() {
  group('分区几何 · 面板退到通用预设时仍然可用', () {
    // 识别打开面板时列的是认出的格子；识别没跑完或置信度不够时退回这几个
    // 预设。它们必须覆盖最常见的多人布局，否则入口在后一种情况下等于空面板。
    test('左右分屏（1v1 PK）：左右两块完整贴合，中间不留缝', () {
      final left = splitRegionPresets.firstWhere((p) => p.labelKey == 'split_region_left').region;
      final right = splitRegionPresets.firstWhere((p) => p.labelKey == 'split_region_right').region;

      expect(left.left, 0);
      expect(left.width, 0.5);
      expect(left.height, 1, reason: '左右分屏的两格都占满全高，裁一半高会切掉人');
      expect(right.right, 1, reason: '右半必须贴到画面右边，留缝会裁进邻区');
      expect(left.right, right.left, reason: '两块之间不能有间隙，否则谁也盖不住中间');
    });

    test('上下分屏：上下两块', () {
      final top = splitRegionPresets.firstWhere((p) => p.labelKey == 'split_region_top').region;
      final bottom = splitRegionPresets.firstWhere((p) => p.labelKey == 'split_region_bottom').region;

      expect(top.top, 0);
      expect(top.height, 0.5);
      expect(bottom.bottom, 1);
      expect(top.bottom, bottom.top);
    });

    test('四宫格：四角互不重叠、拼起来不留缝', () {
      final quadrants = splitRegionPresets
          .where((p) => p.labelKey.startsWith('split_region_top_') || p.labelKey.startsWith('split_region_bottom_'))
          .toList();
      expect(quadrants.length, 4, reason: '四宫格布局应有且只有四块');

      // 每一块都必须是合法矩形，否则 setSplitRegion 会静默丢弃。
      for (final preset in quadrants) {
        expect(preset.region.isValid, isTrue, reason: '${preset.labelKey} 不是合法矩形');
      }

      // 面积之和 = 整幅画面，说明四块平铺无重叠。
      final area = quadrants.fold<double>(0, (sum, p) => sum + p.region.width * p.region.height);
      expect(area, closeTo(1.0, 1e-9));
    });

    test('全部预设都在画面内且面积严格为正', () {
      // 这条是兜底：任何一个预设越界或退化成零面积，用户点下去都不生效，
      // 表现为「点了没反应」—— 比没有这个按钮更糟。
      for (final preset in splitRegionPresets) {
        expect(preset.region.isValid, isTrue, reason: '${preset.labelKey} 越界或面积为 0');
        expect(preset.region.width > 0, isTrue);
        expect(preset.region.height > 0, isTrue);
      }
    });
  });

  group('SplitRegion 合法性 · 决定点下去有没有反应', () {
    test('整幅画面是合法的', () {
      expect(const SplitRegion(left: 0, top: 0, width: 1, height: 1).isValid, isTrue);
    });

    test('零面积不合法', () {
      expect(const SplitRegion(left: 0, top: 0, width: 0, height: 1).isValid, isFalse);
      expect(const SplitRegion(left: 0, top: 0, width: 1, height: 0).isValid, isFalse);
    });

    test('超出画面右/下边界不合法', () {
      // 归一化坐标最容易写出的 bug：left + width 大于 1。这种区域裁出来
      // 会把画面推到视口外，只剩一片黑。
      expect(const SplitRegion(left: 0.6, top: 0, width: 0.5, height: 1).isValid, isFalse);
      expect(const SplitRegion(left: 0, top: 0.6, width: 1, height: 0.5).isValid, isFalse);
    });

    test('负原点不合法', () {
      expect(const SplitRegion(left: -0.1, top: 0, width: 0.5, height: 1).isValid, isFalse);
    });

    test('浮点误差范围内贴边仍算合法', () {
      // 从识别结果推出来的矩形可能带着 1e-17 级的抖动，0.9999999 + 微小值
      // 不应该被判成越界。
      expect(const SplitRegion(left: 0, top: 0, width: 1.00000001, height: 1).isValid, isTrue);
    });
  });
}