import 'dart:async';

import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/local_notification_service.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/presentation/favorite/favorite_live_start_notifier.dart';

/// 开播提醒：关注的主播开播时发送本地通知（鸿蒙）。
///
/// 原先混在「通用设置」里，现在独立成页，挂在「我的 · 互动与通知」下。
class LiveStartNotificationSettingsPage extends StatelessWidget {
  const LiveStartNotificationSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: LivePoolAppBar(title: Text(i18n('live_start_notification'))),
      body: ListView(
        physics: const LivePoolScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          context.buildGroupTitle(i18n('live_start_notification')),
          context.buildModernCard([
            context.buildSwitchTile(
              title: i18n('live_start_notification'),
              subtitle: i18n('live_start_notification_subtitle'),
              value: SettingsService.to.app.enableLiveStartNotification,
              icon: Remix.notification_3_line,
              autoCommit: false,
              onChanged: (value) => unawaited(_toggleLiveStartNotification(value)),
            ),
            context.buildTile(
              title: i18n('live_start_notification_test'),
              subtitle: i18n('live_start_notification_test_subtitle'),
              icon: Remix.send_plane_2_line,
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => unawaited(_sendTestNotification()),
            ),
          ]),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Future<bool> _ensureNotificationPermission() async {
    LocalNotificationPermission permission = await LocalNotificationService.isNotificationEnabled();
    if (!permission.enabled) {
      permission = await LocalNotificationService.requestNotificationPermission();
    }
    if (permission.enabled) return true;
    // 有的真机（HarmonyOS 7.0.0.115 实测）申请授权直接返回 1600004 且不弹框，
    // 只能由用户手动打开，所以这里不再干瘪地报一句失败，而是给一条可点的路。
    await _offerNotificationSettings();
    permission = await LocalNotificationService.isNotificationEnabled();
    if (permission.enabled) return true;
    ToastUtil.show(i18n('live_start_notification_permission_denied'), tone: ToastTone.error);
    return false;
  }

  /// 引导用户去系统通知设置页把开关打开，返回后由调用方重新查询权限。
  Future<void> _offerNotificationSettings() async {
    // 权限链路是脱离 build 触发的（开关回调 / 点击回调），拿不到 build 参数里的
    // BuildContext，这里用 GetX 的全局 context 兜住。
    final dialogHostContext = Get.context;
    if (dialogHostContext == null) return;
    final confirmed = await showDialog<bool>(
      context: dialogHostContext,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Text(i18n('live_start_notification_settings_title')),
        content: Text(i18n('live_start_notification_settings_body')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(i18n('cancel'))),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(i18n('live_start_notification_settings_action')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final opened = await LocalNotificationService.openNotificationSettings();
    if (!opened.ok) {
      // 半模态拉不起来时退回系统设置首页，至少不让用户卡在这里。
      ToastUtil.show(i18n('live_start_notification_settings_failed'), tone: ToastTone.error);
      return;
    }
  }

  Future<void> _toggleLiveStartNotification(bool value) async {
    if (value && !await _ensureNotificationPermission()) return;
    SettingsService.to.app.enableLiveStartNotification.value = value;
  }

  Future<void> _sendTestNotification() async {
    if (!await _ensureNotificationPermission()) return;
    final favorites = FavoriteRoomController.to.favoriteRooms.v
        .where((room) => (room.platform ?? '').trim().isNotEmpty && (room.roomId ?? '').trim().isNotEmpty)
        .toList(growable: false);
    final online = favorites.where((room) => room.isLiveNow).toList(growable: false);
    final sample = online.isNotEmpty ? online.first : (favorites.isNotEmpty ? favorites.first : null);
    final result = await LocalNotificationService.show(
      title: i18n('live_start_notification_test_title'),
      text: sample == null
          ? i18n('live_start_notification_test_body')
          : i18n('live_start_notification_test_body_room', args: {'name': favoriteLiveStartDisplayName(sample)}),
      payload: sample == null ? const {'type': 'test'} : favoriteLiveStartPayload(sample),
    );
    ToastUtil.show(
      i18n(result.ok ? 'live_start_notification_test_sent' : 'live_start_notification_test_failed'),
      tone: result.ok ? ToastTone.neutral : ToastTone.error,
    );
  }
}
