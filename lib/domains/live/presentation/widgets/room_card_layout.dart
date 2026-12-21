import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:livepool/core/config/room_card_settings_controller.dart';

/// Shared geometry for `RoomCard` and fixed-extent room grids.
///
/// Compact cards deliberately omit the 16:9 cover. Keeping their height in a
/// single helper prevents a grid delegate from reserving the old cover-card
/// extent and making the compact preset look ineffective.
abstract final class RoomCardLayoutMetrics {
  static double compactHeight({
    required RoomCardAppearance appearance,
    required bool dense,
    bool hasAction = false,
    TextScaler textScaler = TextScaler.noScaling,
  }) {
    final verticalPadding = dense ? 8.0 : 10.0;
    final avatarHeight = appearance.showAvatar ? (dense ? 34.0 : 40.0) : 0.0;
    final minimumInteractiveContent = hasAction || !dense ? 48.0 : 40.0;
    final contentHeight = _textHeight(appearance: appearance, dense: dense, textScaler: textScaler);
    return math.max(minimumInteractiveContent, math.max(avatarHeight, contentHeight)) + verticalPadding * 2;
  }

  static double gridMainAxisExtent({
    required double itemWidth,
    required RoomCardAppearance appearance,
    required bool dense,
    TextScaler textScaler = TextScaler.noScaling,
  }) {
    if (appearance.layout == RoomCardLayout.compact) {
      return compactHeight(appearance: appearance, dense: dense, textScaler: textScaler);
    }
    return math.max(0, itemWidth) * 9 / 16 +
        captionHeight(appearance: appearance, dense: dense, textScaler: textScaler);
  }

  /// 封面下方文字区高度：单行标题 + 主播行。
  ///
  /// 与 `RoomCard` 里的实际布局一一对应（上下内边距 8/2、标题一行、行间距 6、
  /// 主播行 20/22）。标题只显示一行，超出部分省略。
  static double captionHeight({
    required RoomCardAppearance appearance,
    required bool dense,
    TextScaler textScaler = TextScaler.noScaling,
  }) {
    final double titleLineHeight = textScaler.scale(dense ? 13.5 : 15) * 1.35;
    double height = titleLineHeight + 8 + 2;
    if (appearance.showAnchorName) {
      final double anchorRowHeight = math.max(dense ? 20.0 : 22.0, textScaler.scale(12) * 1.4);
      height += 6 + anchorRowHeight;
    }
    // 额外留 2px 兜底：不同字体（含回退字体与系统字号）的行高取整会在个别卡片上
    // 超出计算值 1–2px，网格是定高的，差一点就会画出溢出提示条。
    return height + 2;
  }

  static double _textHeight({
    required RoomCardAppearance appearance,
    required bool dense,
    required TextScaler textScaler,
  }) {
    final isCompact = appearance.layout == RoomCardLayout.compact;
    final titleHeight = textScaler.scale(dense ? 13 : 15) * (isCompact ? 1.2 : 2.6);
    if (!appearance.showAnchorName) return titleHeight;
    final subtitleHeight = textScaler.scale(dense ? 12 : 13) * 1.2;
    return titleHeight + (dense ? 2 : 3) + subtitleHeight;
  }
}
