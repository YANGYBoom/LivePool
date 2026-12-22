import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_builtin_pack.dart';
import 'package:remixicon/remixicon.dart';

/// 封面来源是否为内置封面（`builtin:<theme>:<artId>` 或 `builtin:<artId>`）。
bool isBuiltinAreaCover(String? source) => source != null && source.startsWith('builtin:');

/// 内置封面的渲染：原创插画图片，或渐变底色 + Remix Icon 实心图标。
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
    final String? assetPath = artwork.assetPath;
    if (assetPath != null) {
      return Image.asset(
        assetPath,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        errorBuilder: (BuildContext context, Object error, StackTrace? stackTrace) => ColoredBox(
          color: artwork.startColor,
          child: Center(child: Icon(artwork.icon, size: 36, color: Colors.white.withValues(alpha: 0.96))),
        ),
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
              // 顶部受光、底部压暗的叠层，让纯色渐变更有层次，而不是一块平涂。
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: <Color>[
                        Colors.white.withValues(alpha: 0.16),
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.10),
                      ],
                      stops: const <double>[0, 0.5, 1],
                    ),
                  ),
                ),
              ),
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
                  decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.black.withValues(alpha: 0.08)),
                ),
              ),
              Center(
                child: Icon(
                  artwork.icon,
                  size: shortest * 0.44,
                  color: artwork.style == BuiltinArtworkStyle.pastel
                      ? const Color(0xFF334155)
                      : Colors.white.withValues(alpha: 0.98),
                  shadows: artwork.style == BuiltinArtworkStyle.pastel
                      ? null
                      : <Shadow>[
                          Shadow(
                            color: Colors.black.withValues(alpha: 0.22),
                            blurRadius: shortest * 0.06,
                            offset: Offset(0, shortest * 0.035),
                          ),
                        ],
                ),
              ),
              // 内侧细描边，让色块边缘更利落。
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(border: Border.all(color: Colors.white.withValues(alpha: 0.18), width: 1)),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
