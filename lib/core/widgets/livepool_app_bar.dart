import 'package:flutter/material.dart';
import 'package:livepool/core/theme/theme.dart';
import 'package:livepool/core/widgets/livepool_back_button.dart';

/// 全站统一的紧凑标题栏：返回键与标题的间距对齐播放详情页。
///
/// 直接替换子页面里 `AppBar(title: Text(...))` 的写法，显式使用
/// [kCompactAppBarLeadingWidth] / [kCompactAppBarTitleSpacing] 和统一的
/// [LivePoolBackButton]，不依赖根主题是否及时刷新，保证间距稳定一致。
///
/// 标题固定左对齐（与播放详情页一致）；当前路由不可返回时与默认 `AppBar`
/// 一致，不显示返回键，标题回到默认左边距。
class LivePoolAppBar extends StatelessWidget implements PreferredSizeWidget {
  const LivePoolAppBar({
    super.key,
    required this.title,
    this.actions,
    this.backgroundColor,
    this.elevation,
    this.scrolledUnderElevation,
    this.toolbarHeight,
    this.onBack,
    this.bottom,
  });

  final Widget title;
  final List<Widget>? actions;
  final Color? backgroundColor;
  final double? elevation;
  final double? scrolledUnderElevation;
  final PreferredSizeWidget? bottom;

  /// 自定义标题栏高度（例如大字体下两行标题）；为空时使用标准 [kToolbarHeight]。
  final double? toolbarHeight;

  /// 覆盖默认的「返回上一页」行为；不传时走 [Navigator.maybePop]。
  final VoidCallback? onBack;

  @override
  Size get preferredSize => Size.fromHeight((toolbarHeight ?? kToolbarHeight) + (bottom?.preferredSize.height ?? 0));

  @override
  Widget build(BuildContext context) {
    final bool showBack = ModalRoute.of(context)?.impliesAppBarDismissal ?? true;
    return AppBar(
      backgroundColor: backgroundColor,
      elevation: elevation,
      scrolledUnderElevation: scrolledUnderElevation,
      toolbarHeight: toolbarHeight,
      automaticallyImplyLeading: false,
      centerTitle: false,
      leadingWidth: showBack ? kCompactAppBarLeadingWidth : null,
      titleSpacing: showBack ? kCompactAppBarTitleSpacing : NavigationToolbar.kMiddleSpacing,
      leading: showBack ? LivePoolBackButton(onPressed: onBack) : null,
      title: title,
      actions: actions,
      bottom: bottom,
    );
  }
}
