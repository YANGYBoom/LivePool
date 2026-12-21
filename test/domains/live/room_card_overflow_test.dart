import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/config/room_card_settings_controller.dart';
import 'package:livepool/domains/live/presentation/widgets/room_card_layout.dart';

void main() {
  // 文字区不再使用 ListTile：标题只占一行（超出省略），下面是定高的主播行。
  test('grid caption reserves one title line plus the anchor row', () {
    for (final dense in [true, false]) {
      for (final scale in [1.0, 1.3, 1.6, 2.0, 3.0]) {
        final TextScaler scaler = TextScaler.linear(scale);
        final double reserved = RoomCardLayoutMetrics.captionHeight(
          appearance: RoomCardAppearance.standard,
          dense: dense,
          textScaler: scaler,
        );
        final double titleLine = scaler.scale(dense ? 13.5 : 15) * 1.35;
        final double anchorRow = math.max(dense ? 20.0 : 22.0, scaler.scale(12) * 1.4);
        // 上下内边距 8 + 2、行间距 6
        expect(
          reserved,
          greaterThanOrEqualTo(titleLine + anchorRow + 16),
          reason: 'dense=$dense scale=$scale reserved=$reserved',
        );
      }
    }
  });

  test('grid main axis extent equals cover height plus caption', () {
    for (final dense in [true, false]) {
      const double width = 160;
      final double extent = RoomCardLayoutMetrics.gridMainAxisExtent(
        itemWidth: width,
        appearance: RoomCardAppearance.standard,
        dense: dense,
        textScaler: TextScaler.linear(1.5),
      );
      final double caption = RoomCardLayoutMetrics.captionHeight(
        appearance: RoomCardAppearance.standard,
        dense: dense,
        textScaler: TextScaler.linear(1.5),
      );
      expect(extent, closeTo(width * 9 / 16 + caption, 0.01));
    }
  });
}
