import 'dart:ui' show Rect;

import 'package:flutter/widgets.dart' show BoxFit;

/// 视频画面里的一块可裁剪区域，用**归一化坐标**表示（0~1，左上为原点）。
///
/// 归一化而不是像素，是因为移植性：同一个「左半画面」在网页层、原生播放器、
/// 任意分辨率下表达都一样，不需要每次拿真实画面宽高重算。
class SplitRegion {
  const SplitRegion({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  /// 左上角横坐标，0~1。
  final double left;

  /// 左上角纵坐标，0~1。
  final double top;

  /// 区域宽度占整幅画面的比例，0~1。
  final double width;

  /// 区域高度占整幅画面的比例，0~1。
  final double height;

  double get right => left + width;
  double get bottom => top + height;

  /// 区域必须是完整落在画面内的正面积矩形。
  bool get isValid => width > 0 && height > 0 && left >= 0 && top >= 0 && right <= 1.0001 && bottom <= 1.0001;

  @override
  bool operator ==(Object other) =>
      other is SplitRegion &&
      other.left == left &&
      other.top == top &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(left, top, width, height);

  @override
  String toString() =>
      'SplitRegion(${left.toStringAsFixed(3)}, ${top.toStringAsFixed(3)}, '
      '${width.toStringAsFixed(3)}, ${height.toStringAsFixed(3)})';
}

/// 视频在视口里的实际显示区域（旧签名，等价于 [BoxFit.contain]）。
///
/// 保留这个重载是为了已有的调用点和测试：`contain` 是最常见的档位，
/// 直接写 `videoDisplayRect(...)` 比每次都传一个 fit 更清楚。
Rect videoDisplayRect({
  required double viewportWidth,
  required double viewportHeight,
  required double videoWidth,
  required double videoHeight,
}) =>
    videoDisplayRectForFit(
      fit: BoxFit.contain,
      viewportWidth: viewportWidth,
      viewportHeight: viewportHeight,
      videoWidth: videoWidth,
      videoHeight: videoHeight,
    );

/// 按当前画面适配档位算「画面真正画出来的那块矩形」。
///
/// 这个函数存在的唯一原因：裁剪必须跟着播放器的适配模式走。用户把画面切成
/// `cover` 之后整块视口都已经是画面了（内容超出部分被适配层自己裁掉），这时
/// 再按 `contain` 减黑边，算出来的显示区比真实的小一圈，位移整体偏出去。
///
/// 各档位的语义：
/// - `contain`：等比缩放到装得下，长短边不同会留黑边，显示区比视口小。
/// - `cover` / `fill` / `fitHeight` / `fitWidth`：画面把视口铺满，显示区就是
///   整个视口（`fill` 是拉伸，另外三个超出部分被适配层自己裁掉）。
/// - `scaleDown`：同 `contain` 但**不放大**，小画面保持原始尺寸居中。
/// - `none`：完全不缩放，原始尺寸居中。
///
/// 后两档容易被顺手写成 `contain`，但它们在「画面比视口小」时结果差很远：
/// 按 `contain` 算会把一块原本只有 400 宽的画面当成铺满 1000，裁剪出来的
/// 放大倍数凭空多一倍多，画面糊成一团。
///
/// 注意这里只描述「画面占据哪块矩形」，不描述内部怎么缩放：具体的画面到矩形
/// 的映射由播放器的适配层负责，裁剪层只在这块矩形之上再做一次放大。
Rect videoDisplayRectForFit({
  required BoxFit fit,
  required double viewportWidth,
  required double viewportHeight,
  required double videoWidth,
  required double videoHeight,
}) {
  if (viewportWidth <= 0 || viewportHeight <= 0 || videoWidth <= 0 || videoHeight <= 0) {
    return Rect.zero;
  }
  switch (fit) {
    case BoxFit.cover:
    case BoxFit.fill:
    case BoxFit.fitHeight:
    case BoxFit.fitWidth:
      return Rect.fromLTWH(0, 0, viewportWidth, viewportHeight);
    case BoxFit.none:
      // 原始像素尺寸，居中，超出视口的部分被适配层裁掉。
      return Rect.fromLTWH(
        (viewportWidth - videoWidth) / 2,
        (viewportHeight - videoHeight) / 2,
        videoWidth,
        videoHeight,
      );
    case BoxFit.contain:
    case BoxFit.scaleDown:
      break;
  }
  final double viewportRatio = viewportWidth / viewportHeight;
  final double videoRatio = videoWidth / videoHeight;
  final double containScale = videoRatio > viewportRatio
      // 画面比视口更宽：宽度贴满，上下留黑边。
      ? viewportWidth / videoWidth
      // 画面比视口更高：高度贴满，左右留黑边。
      : viewportHeight / videoHeight;
  // scaleDown 只降不升：画面本来就比视口小的时候保持原尺寸。
  final double scale = fit == BoxFit.scaleDown && containScale > 1 ? 1 : containScale;
  final double width = videoWidth * scale;
  final double height = videoHeight * scale;
  return Rect.fromLTWH((viewportWidth - width) / 2, (viewportHeight - height) / 2, width, height);
}

/// 把一块归一化区域换算成「要放大多少、往哪平移」，使这块区域正好铺满视口。
///
/// 返回 null 表示尺寸数据还没到（视频流的首个尺寸事件之前），调用方应保持现状
/// 而不是先按 16:9 猜一个——猜出来的偏移量会让画面在尺寸到达的瞬间跳一下。
///
/// 两个量都是相对**显示区域**而言，不是相对视口：
/// - [scale] 会让区域铺满视口，所以取宽高两个方向里更大的那个（cover 语义），
///   用 `min` 会算成 `contain`，画面两侧留空但邻区从边上漏出来。
/// - [offset] 是放大后区域左上角相对显示区域左上角的位移，负值表示画面往左上
///   推向视口外。
SplitTransform? computeSplitTransform({
  required Rect displayRect,
  required SplitRegion region,
  required double viewportWidth,
  required double viewportHeight,
}) {
  if (displayRect.isEmpty || !region.isValid) return null;
  if (viewportWidth <= 0 || viewportHeight <= 0) return null;

  final double regionWidth = region.width * displayRect.width;
  final double regionHeight = region.height * displayRect.height;
  if (regionWidth <= 0 || regionHeight <= 0) return null;

  // cover：两个方向都要铺满，取更大的缩放比，长出来的那一边被裁掉。
  // 分母是「区域在显示区域里的像素尺寸」，不是视口尺寸——区域本身常常只占
  // 显示区域的一半，拿视口尺寸当分母会少算一半，切出来全是邻区的画面。
  final double scaleX = viewportWidth / regionWidth;
  final double scaleY = viewportHeight / regionHeight;
  final double scale = scaleX > scaleY ? scaleX : scaleY;
  if (!scale.isFinite || scale <= 0) return null;

  // 区域中心在**未缩放的显示区域**坐标系里的位置。
  final double regionCenterX = (region.left + region.width / 2) * displayRect.width;
  final double regionCenterY = (region.top + region.height / 2) * displayRect.height;

  // 这段容易写错的地方：显示区域本身可能不贴边（contain 档位上下或左右留黑边），
  // 那个黑边距离**也要跟着放大**。把区域中心先换算到视口坐标
  // （displayRect.left + regionCenterX），再乘 scale，才得到它放大后的落点。
  // 漏掉 scale * displayRect.left 这一项时，左右留黑边（left=0）看不出问题，
  // 上下留黑边（top>0）就会整体偏出去一段。
  final double dx = viewportWidth / 2 - scale * (displayRect.left + regionCenterX);
  final double dy = viewportHeight / 2 - scale * (displayRect.top + regionCenterY);

  return SplitTransform(scale: scale, dx: dx, dy: dy);
}

/// 让 [SplitRegion] 铺满视口的变换。
class SplitTransform {
  const SplitTransform({required this.scale, required this.dx, required this.dy});

  /// 放大倍数，恒 >= 1。等于 1 表示区域本身已经是整幅画面。
  final double scale;

  /// 放大后相对显示区域左上角的横向位移，负值把画面往左推。
  final double dx;

  /// 放大后相对显示区域左上角的纵向位移，负值把画面往上推。
  final double dy;

  @override
  bool operator ==(Object other) =>
      other is SplitTransform && other.scale == scale && other.dx == dx && other.dy == dy;

  @override
  int get hashCode => Object.hash(scale, dx, dy);

  @override
  String toString() =>
      'SplitTransform(scale: ${scale.toStringAsFixed(3)}, '
      'dx: ${dx.toStringAsFixed(1)}, dy: ${dy.toStringAsFixed(1)})';
}
/// 一个可选的裁剪区域预设。
///
/// 不按平台穷举布局：虎牙官方帮助写的是「队长在中间大画面、队员在两侧小画面」，
/// 斗鱼是「2/4/8 人六种连麦场景」，两边排布不同，同一个平台换人数又会变。
/// 把布局写死等于预测平台行为，平台一改就错。所以只提供**几何上成立的分区**，
/// 由用户按眼前的画面点选——看得懂画面的是用户，不是我们。
class SplitRegionPreset {
  const SplitRegionPreset({required this.labelKey, required this.region});

  /// 界面文案的翻译键，和 [region] 一一对应。
  final String labelKey;

  final SplitRegion region;
}

/// 通用分区预设：左半、右半、上半、下半、四角。
///
/// 这几个覆盖了绝大多数 PK / 连麦布局：
/// - 两人左右分屏 → 左半 / 右半
/// - 两人上下分屏 → 上半 / 下半
/// - 虎牙「中间大两侧小」→ 中间区域单独给一个（见 [center]）
/// - 四人四宫格 → 四角
///
/// 顺序刻意排成「先上下、再左右、最后四角」，因为左右分屏最常见，排前面少滚动。
const List<SplitRegionPreset> splitRegionPresets = <SplitRegionPreset>[
  SplitRegionPreset(labelKey: 'split_region_left', region: SplitRegion(left: 0, top: 0, width: 0.5, height: 1)),
  SplitRegionPreset(labelKey: 'split_region_right', region: SplitRegion(left: 0.5, top: 0, width: 0.5, height: 1)),
  SplitRegionPreset(labelKey: 'split_region_top', region: SplitRegion(left: 0, top: 0, width: 1, height: 0.5)),
  SplitRegionPreset(labelKey: 'split_region_bottom', region: SplitRegion(left: 0, top: 0.5, width: 1, height: 0.5)),
  SplitRegionPreset(
    labelKey: 'split_region_top_left',
    region: SplitRegion(left: 0, top: 0, width: 0.5, height: 0.5),
  ),
  SplitRegionPreset(
    labelKey: 'split_region_top_right',
    region: SplitRegion(left: 0.5, top: 0, width: 0.5, height: 0.5),
  ),
  SplitRegionPreset(
    labelKey: 'split_region_bottom_left',
    region: SplitRegion(left: 0, top: 0.5, width: 0.5, height: 0.5),
  ),
  SplitRegionPreset(
    labelKey: 'split_region_bottom_right',
    region: SplitRegion(left: 0.5, top: 0.5, width: 0.5, height: 0.5),
  ),
  // 虎牙多人 PK 的「队长大画面」在正中，两侧是队员小画面。
  SplitRegionPreset(labelKey: 'split_region_center', region: SplitRegion(left: 0.25, top: 0, width: 0.5, height: 1)),
];
