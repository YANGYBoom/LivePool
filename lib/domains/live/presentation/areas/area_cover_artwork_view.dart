import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_builtin_pack.dart';
import 'package:remixicon/remixicon.dart';

/// 封面来源是否为内置矢量图标（`builtin:<artId>`）。
bool isBuiltinAreaCover(String? source) => source != null && source.startsWith('builtin:');

/// 内置封面的渲染：渐变底色 + Remix Icon 线性图标。
///
/// 不依赖网络与第三方图片素材，离线可用，也没有平台版权图的使用风险。
class BuiltinAreaCoverTile extends StatelessWidget {
  const BuiltinAreaCoverTile({super.key, required this.source});

  final String source;

  @override
  Widget build(BuildContext context) {
    final BuiltinAreaArtwork? artwork = builtinAreaArtworkOf(source);
    if (artwork == null) {
      return ColoredBox(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        child: Center(child: Icon(Remix.image_line, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );
    }
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth.isFinite ? constraints.maxWidth : 96;
        final double height = constraints.maxHeight.isFinite ? constraints.maxHeight : 96;
        final double shortest = math.min(width, height);
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[artwork.startColor, artwork.endColor],
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              Positioned(
                right: -shortest * 0.16,
                top: -shortest * 0.16,
                child: Container(
                  width: shortest * 0.62,
                  height: shortest * 0.62,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withValues(alpha: 0.14)),
                ),
              ),
              Positioned(
                left: -shortest * 0.2,
                bottom: -shortest * 0.22,
                child: Container(
                  width: shortest * 0.58,
                  height: shortest * 0.58,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.black.withValues(alpha: 0.06)),
                ),
              ),
              Center(
                child: Icon(artwork.icon, size: shortest * 0.44, color: Colors.white.withValues(alpha: 0.96)),
              ),
            ],
          ),
        );
      },
    );
  }
}
