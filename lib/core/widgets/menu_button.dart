import 'dart:io';

import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/windows_multi_instance_launcher.dart';

/// 左上角菜单按钮。
///
/// 「设置 / 关于 / 历史记录 / 备份与恢复」已全部收进底栏末位的「设置」页签，
/// 这里不再重复放置，只保留桌面端独有的「新窗口播放」。没有可展示的菜单项时
/// 整个按钮不渲染（返回空盒子），页面标题会自然左移。
class MenuButton extends StatelessWidget {
  const MenuButton({super.key});

  /// 是否有可展示的菜单项。鸿蒙 / 安卓端四项入口都并入了底栏的「设置」页签，
  /// 这里只剩桌面端的「新窗口播放」；宿主页面用它决定要不要留出 leading 位置。
  static bool get hasItems => Platform.isWindows && SettingsService.to.app.enableNewWindowPlay.v;

  @override
  Widget build(BuildContext context) {
    if (!hasItems) return const SizedBox.shrink();
    return Obx(() {
      if (!SettingsService.to.app.enableNewWindowPlay.v) return const SizedBox.shrink();
      return PopupMenuButton<int>(
        tooltip: i18n('menu'),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        offset: const Offset(12, 0),
        position: PopupMenuPosition.under,
        constraints: anchoredMenuConstraints(context),
        child: const SizedBox.square(dimension: kMinInteractiveDimension, child: Icon(Icons.menu_rounded)),
        onSelected: (_) async {
          try {
            await WindowsMultiInstanceLauncher.launch();
          } catch (_) {
            ToastUtil.show(i18n('open_new_window_failed'));
          }
        },
        itemBuilder: (context) => [
          PopupMenuItem(
            value: 0,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: MenuListTile(leading: const Icon(Icons.add_to_photos_outlined), text: i18n('open_new_window')),
          ),
        ],
      );
    });
  }
}

class MenuListTile extends StatelessWidget {
  final Widget? leading;
  final String text;
  final Widget? trailing;

  const MenuListTile({super.key, required this.leading, required this.text, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        if (leading != null) ...[leading!, const SizedBox(width: 12)],
        Text(text, style: Theme.of(context).textTheme.labelMedium),
        if (trailing != null) ...[const SizedBox(width: 24), trailing!],
      ],
    );
  }
}

/// 锚定菜单的统一高度上限。
///
/// `showMenu` 自己会给菜单留 8dp 边距和系统的 bottom padding，但播放页底部
/// 还有一行输入框和手势区。再留 24dp，菜单项再多也可以滚动看完，不会贴到
/// 底边、更不会被遮住最后一项。
const double kAnchoredMenuBottomClearance = 24;

BoxConstraints anchoredMenuConstraintsFor(
  MediaQueryData media, {
  double bottomClearance = kAnchoredMenuBottomClearance,
}) {
  final double available = media.size.height - media.viewInsets.bottom - bottomClearance;
  return BoxConstraints(maxHeight: available > 120 ? available : 120);
}

BoxConstraints anchoredMenuConstraints(
  BuildContext context, {
  double bottomClearance = kAnchoredMenuBottomClearance,
}) => anchoredMenuConstraintsFor(MediaQuery.of(context), bottomClearance: bottomClearance);

