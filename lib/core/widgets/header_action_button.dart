import 'package:livepool/core/index.dart';

/// 顶栏（AppBar）右侧动作按钮的统一外观。
///
/// 标题栏里以前三个按钮各写各的：关注是 `IconButton.filledTonal` 的圆底、
/// 录屏是 `FilledButton` 的圆角方底、更多是一个没有底的裸图标。三种形状、
/// 三种直径（约 50 / 51 / 无底）、三种图标尺寸（16 / 16 / 20）挤在一行，
/// 远看像三个不同来源的控件拼起来。
///
/// 这里把几何固定成**同一颗圆**：视觉直径 [visualDiameter]=36dp、
/// 图标 [iconSize]=18dp、触控区 [hitDiameter]=44dp。触控区比视觉大一圈，
/// 相邻两圆的视觉间距因此天然是 8dp，调用方不需要再拿间隙去凑对齐。
///
/// 颜色由调用方按语义给，组件不做任何语义猜测 —— 一旦它开始猜，
/// 三个按钮的颜色又会各走各路。
///
/// 组件只画视觉层：传 [onPressed] 时自带水波纹；不传（例如外面包着
/// `PopupMenuButton`，它自己已有 InkWell）时只渲染静态圆。
class AppHeaderActionButton extends StatelessWidget {
  const AppHeaderActionButton({
    super.key,
    required this.icon,
    this.tooltip,
    this.onPressed,
    this.backgroundColor,
    this.foregroundColor,
  });

  /// 圆底的视觉直径。36dp 与 56dp 的标题栏、35dp 的头像同一量级。
  static const double visualDiameter = 36;

  /// 图标尺寸。18dp 是这套图标在 36dp 圆底里的舒适区：再大顶到边，
  /// 再小（旧代码里 14 / 16 / 20 混用）就和左侧头像的视觉重量对不上。
  static const double iconSize = 18;

  /// 触控区直径。44dp 比视觉多出 4dp 一圈，既保住可点性，
  /// 又让相邻圆底的视觉间距恰好是 8dp。
  static const double hitDiameter = 44;

  final IconData icon;
  final String? tooltip;
  final VoidCallback? onPressed;
  final Color? backgroundColor;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    final Widget circle = AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      width: visualDiameter,
      height: visualDiameter,
      decoration: BoxDecoration(
        color: backgroundColor ?? colors.surfaceContainerHighest,
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: iconSize, color: foregroundColor ?? colors.onSurfaceVariant),
    );

    final Widget body = SizedBox.square(
      dimension: hitDiameter,
      child: Center(child: circle),
    );

    if (onPressed == null) {
      return _wrapTooltip(body);
    }
    return _wrapTooltip(
      InkResponse(
        onTap: onPressed,
        radius: hitDiameter / 2,
        containedInkWell: false,
        child: body,
      ),
    );
  }

  /// 外层的 `PopupMenuButton` 自己会显示提示（它拿 `tooltip` 参数），
  /// 这时不要把同一个提示再嵌一层，否则长按会弹两个。
  Widget _wrapTooltip(Widget child) {
    final message = tooltip;
    return message == null ? child : Tooltip(message: message, child: child);
  }
}