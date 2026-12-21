import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/external_url.dart';

/// 主动检查更新：查 GitHub Releases，有新版就弹窗并给发布页入口。
///
/// 只在用户点击「检查更新」时触发。启动时不再自动检查——原来的启动弹窗
/// 会盖住首页，甚至挡住刚打开的设置页。
Future<void> checkForUpdateAndPrompt(BuildContext context) async {
  // 底部 toast 会被悬浮胶囊底栏压住，这里统一贴顶显示。
  ToastUtil.show(i18n('checking_update'), alignment: Alignment.topCenter);

  final release = await VersionUtil.checkLatestRelease();
  if (!context.mounted) return;

  if (release == null) {
    // 取不到就用弹窗给出发布页入口，比一句"失败"有用。
    final open = await _showNotice(
      context,
      title: i18n('check_update_failed'),
      content: i18n('check_update_failed_hint'),
    );
    if (open == true) await _openPage(VersionUtil.releasesPageUrl);
    return;
  }

  if (!VersionUtil.isNewerVersion(release.version, VersionUtil.version)) {
    ToastUtil.show('${i18n('already_latest')} · v${VersionUtil.version}', alignment: Alignment.topCenter);
    return;
  }

  final goToRelease = await showDialog<bool>(
    context: context,
    useRootNavigator: true,
    builder: (dialogContext) {
      final theme = Theme.of(dialogContext);
      final notes = release.notes.trim();
      return AlertDialog(
        title: Text('${i18n('new_version_found')} ${release.version}'.trim()),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 260),
          child: SingleChildScrollView(
            child: Text(
              notes.isEmpty ? i18n('version_update') : notes,
              style: AppTextStyles.t13.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: Text(i18n('cancel'))),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(i18n('go_to_release_page')),
          ),
        ],
      );
    },
  );

  if (goToRelease == true) await _openPage(release.pageUrl);
}

Future<bool?> _showNotice(BuildContext context, {required String title, required String content}) {
  return showDialog<bool>(
    context: context,
    useRootNavigator: true,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: Text(content),
      actions: [
        TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: Text(i18n('cancel'))),
        ElevatedButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: Text(i18n('go_to_release_page'))),
      ],
    ),
  );
}

Future<void> _openPage(String url) async {
  final ok = await ExternalUrl.open(url);
  if (!ok) ToastUtil.show(i18n('open_link_failed'), alignment: Alignment.topCenter);
}
