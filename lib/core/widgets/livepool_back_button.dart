import 'package:flutter/material.dart';
import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/utils/i18n.dart';

/// 全站统一的紧凑返回键，与播放详情页的返回键完全一致。
///
/// 不再依赖 `AppBar` 自动生成的 leading：它的宽度固定为 `kToolbarHeight`
/// =56dp，24dp 的图标居中后右侧留白过大，再加上 `titleSpacing`，返回箭头到
/// 标题之间会出现明显空档。这里把触控区收窄到 40dp（箭头在 40×56 里仍然好点，
/// 水波纹半径 22），配合 `titleSpacing: 0`，箭头和标题才像一组。
class LivePoolBackButton extends StatelessWidget {
  const LivePoolBackButton({super.key, this.onPressed, this.width = 40});

  /// 覆盖默认的「返回上一页」行为；不传时走 `Navigator.maybePop`。
  final VoidCallback? onPressed;

  /// 触控区宽度，默认 40，与播放详情页保持一致。
  final double width;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: kToolbarHeight,
      child: Semantics(
        button: true,
        label: i18n('back'),
        child: InkResponse(
          onTap:
              onPressed ??
              () {
                final NavigatorState navigator = Navigator.of(context);
                if (navigator.canPop()) {
                  navigator.maybePop();
                }
              },
          radius: 22,
          containedInkWell: false,
          child: Center(child: Icon(Remix.arrow_left_line, size: 26, color: Theme.of(context).colorScheme.onSurface)),
        ),
      ),
    );
  }
}
