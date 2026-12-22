import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:livepool/core/index.dart';

/// 记录一次应用名称上的隐藏点击；第 7 次解锁时立即提示。
void triggerAngelPluginUnlockTap() {
  if (!Get.isRegistered<AppSettingsController>()) return;
  final AppSettingsController app = Get.find<AppSettingsController>();
  if (app.recordAngelPluginUnlockTap()) {
    SnackBarUtil.success(i18nOr('angel_plugin_option_unlocked', '已开启 Angel 插件入口'));
  }
}

/// 应用名称上的隐藏操作：连续点击 7 次立即解锁「Angel 插件」入口。
class AngelPluginUnlockTrigger extends StatelessWidget {
  const AngelPluginUnlockTrigger({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(behavior: HitTestBehavior.opaque, onTap: triggerAngelPluginUnlockTap, child: child);
  }
}
