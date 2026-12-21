import 'package:flutter/material.dart';

/// 带文字的录屏按钮内容（只在宽窗口的标题栏用）。
///
/// 手机宽度下标题栏走 `AppHeaderActionButton` 那颗 36dp 的圆，图标由它自己画，
/// 这个组件根本不参与 —— 所以这里没有「紧凑模式」这一说，删掉了原来那条
/// 永远走不到的分支，也顺手把写死的 `fontSize: 11` 交还给主题：
/// 字号由用户的字体设置决定，不能在这一个控件上钉死。
class RecordActionContent extends StatelessWidget {
  const RecordActionContent({super.key, required this.label, required this.icon});

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 180),
      transitionBuilder: (child, animation) => FadeTransition(opacity: animation, child: child),
      child: Row(
        key: ValueKey(label),
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16),
          const SizedBox(width: 5),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelLarge),
        ],
      ),
    );
  }
}