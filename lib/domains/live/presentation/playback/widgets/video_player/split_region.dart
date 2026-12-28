import 'dart:math' as math;
import 'dart:ui' show Rect;

import 'package:flutter/widgets.dart' show BoxFit;

/// 视频画面里的一块可裁剪区域，用**归一化坐标**表示（0~1，左上为原点）。
///
/// 归一化而不是像素，是因为移植性：同一个「左半画面」在网页层、原生播放器、
/// 任意分辨率下表达都一样，不需要每次拿真实画面宽高重算。
class SplitRegion {
  const SplitRegion({required this.left, required this.top, required this.width, required this.height});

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
      other is SplitRegion && other.left == left && other.top == top && other.width == width && other.height == height;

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
}) => videoDisplayRectForFit(
  fit: BoxFit.contain,
  viewportWidth: viewportWidth,
  viewportHeight: viewportHeight,
  videoWidth: videoWidth,
  videoHeight: videoHeight,
);

/// 按当前画面适配档位算「整幅画面在屏幕上占的那块矩形」。
///
/// 这个函数存在的唯一原因：裁剪必须跟着播放器的适配模式走。裁剪区域是相对
/// **整幅画面**的归一化坐标，所以这里要回答的是「整幅画面铺在屏幕上的哪块
/// 矩形上」，而不是「画面可见的那部分有多大」。
///
/// 两者在 `contain` 下恰好相等（可见区域 = 整幅画面，只是四周留黑边），
/// 但在 `cover` / `fitWidth` / `fitHeight` 下不等：整幅画面比视口大，超出
/// 视口的部分被适配层裁掉，于是这块矩形会**超出视口**（left/top 为负）。
///
/// 按视口算会错在哪：16:9 画面铺满 1.4:1 的播放区时，整幅画面在屏幕上宽
/// 1669、偏移 -174；把「右半幅」当成视口右半（660..1320）去放大，实际取到
/// 的是画面 0.6~0.9 那一段 —— 位置偏了半格，放大倍数也多算了 26%，用户看到
/// 的就是「切换之后画面被放大拉伸、还糊」。
///
/// 各档位的语义：
/// - `contain`：等比缩放到装得下，长短边不同会留黑边，整幅画面比视口小。
/// - `cover`：等比铺满视口，超出的部分被裁掉，整幅画面比视口大。
/// - `fill`：非等比拉伸到视口，整幅画面正好等于视口。
/// - `fitWidth` / `fitHeight`：一个方向铺满、另一个方向超出并被裁掉。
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
  // 铺满视口、但要按方向裁切的那几档：先算等比缩放，再把整幅画面居中摆到
  // 视口上 —— 大出来的部分就是适配层裁掉的部分。
  switch (fit) {
    case BoxFit.cover:
      return _centeredScaled(
        viewportWidth,
        viewportHeight,
        videoWidth,
        videoHeight,
        math.max(viewportWidth / videoWidth, viewportHeight / videoHeight),
      );
    case BoxFit.fitWidth:
      return _centeredScaled(viewportWidth, viewportHeight, videoWidth, videoHeight, viewportWidth / videoWidth);
    case BoxFit.fitHeight:
      return _centeredScaled(viewportWidth, viewportHeight, videoWidth, videoHeight, viewportHeight / videoHeight);
    case BoxFit.fill:
      // 非等比拉伸：整幅画面就是视口，归一化坐标在视口里线性落位。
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
  return _centeredScaled(viewportWidth, viewportHeight, videoWidth, videoHeight, scale);
}

/// 把画面按 [scale] 等比缩放后居中摆到视口上。超出视口时 left/top 为负。
Rect _centeredScaled(double viewportWidth, double viewportHeight, double videoWidth, double videoHeight, double scale) {
  final double width = videoWidth * scale;
  final double height = videoHeight * scale;
  return Rect.fromLTWH((viewportWidth - width) / 2, (viewportHeight - height) / 2, width, height);
}

/// 把一块归一化区域换算成「要放大多少、往哪平移」，使这块区域正好铺满视口。
///
/// 返回 null 表示尺寸数据还没到（视频流的首个尺寸事件之前），调用方应保持现状
/// 而不是先按 16:9 猜一个——猜出来的偏移量会让画面在尺寸到达的瞬间跳一下。
///
/// [displayRect] 是**整幅画面**在屏幕上的矩形（见 [videoDisplayRectForFit]），
/// 在 cover / fitWidth / fitHeight 下会大于视口。区域先按它换算成屏幕坐标，
/// 再和视口取交集，只放大真正可见的那一块。
///
/// 两个量：
/// - [scale] 会让区域铺满视口，所以取宽高两个方向里更大的那个（cover 语义），
///   用 `min` 会算成 `contain`，画面两侧留空但邻区从边上漏出来。
/// - [offset] 是放大后相对视口左上角的位移，负值表示画面往左上推向视口外。
SplitTransform? computeSplitTransform({
  required Rect displayRect,
  required SplitRegion region,
  required double viewportWidth,
  required double viewportHeight,
}) {
  if (displayRect.isEmpty || !region.isValid) return null;
  if (viewportWidth <= 0 || viewportHeight <= 0) return null;

  // 区域在屏幕上的矩形（未放大）。displayRect 描述的是**整幅画面**落在屏幕
  // 上的位置，在 cover / fitWidth / fitHeight 下会比视口大、左边或上边为负。
  final Rect regionOnScreen = Rect.fromLTWH(
    displayRect.left + region.left * displayRect.width,
    displayRect.top + region.top * displayRect.height,
    region.width * displayRect.width,
    region.height * displayRect.height,
  );
  // 只放大「真的画出来了的」那一块：被适配层裁掉的部分没有像素，放大它只能
  // 得到一片黑，还会把画面推到视口外。夹到视口里之后，选中的那格永远铺满
  // 屏幕，边缘不会突然出现黑边。
  final Rect visible = regionOnScreen.intersect(Rect.fromLTWH(0, 0, viewportWidth, viewportHeight));
  if (visible.width <= 0 || visible.height <= 0) return null;

  // cover：两个方向都要铺满，取更大的缩放比，长出来的那一边被裁掉。
  // 分母是「区域在屏幕上的像素尺寸」，不是视口尺寸——区域本身常常只占画面
  // 的一半，拿视口尺寸当分母会少算一半，切出来全是邻区的画面。
  final double scaleX = viewportWidth / visible.width;
  final double scaleY = viewportHeight / visible.height;
  final double scale = scaleX > scaleY ? scaleX : scaleY;
  if (!scale.isFinite || scale <= 0) return null;

  // 这段容易写错的地方：画面本身可能不贴边（contain 档位上下或左右留黑边，
  // cover 档位左右溢出视口），那个距离**也要跟着放大**。用区域中心的屏幕
  // 坐标乘 scale，才得到它放大后的落点；漏掉这一项时，只有 left=0 的恰好的
  // 情况看不出问题，其余都会整体偏出去一段。
  final double dx = viewportWidth / 2 - scale * visible.center.dx;
  final double dy = viewportHeight / 2 - scale * visible.center.dy;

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
  bool operator ==(Object other) => other is SplitTransform && other.scale == scale && other.dx == dx && other.dy == dy;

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
  SplitRegionPreset(labelKey: 'split_region_top_left', region: SplitRegion(left: 0, top: 0, width: 0.5, height: 0.5)),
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
