import 'dart:async';

import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/external_url.dart';
import 'package:livepool/core/platform/glass_nav_bar.dart';
import 'package:livepool/core/platform/platform_utils.dart';
import 'package:livepool/features/settings/widgets/angel_plugin_unlock_trigger.dart';
import 'package:remixicon/remixicon.dart'; // 🌟 Imported Remix Icons pack

class AboutPage extends StatefulWidget {
  const AboutPage({super.key});

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  bool _openingUrl = false;

  String get _platformLabel {
    if (PlatformUtils.isOhos) return 'HarmonyOS NEXT';
    if (PlatformUtils.isAndroid) return 'Android';
    if (PlatformUtils.isWindows) return 'Windows';
    if (PlatformUtils.isMacOS) return 'macOS';
    if (PlatformUtils.isLinux) return 'Linux';
    if (PlatformUtils.isIOS) return 'iOS';
    return 'Unknown';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: const LivePoolAppBar(title: SizedBox.shrink()),
      body: ListView(
        physics: const LivePoolScrollPhysics(),
        // 悬浮底栏浮在画面之上，不预留这段内容会被胶囊压住（项目声明那一块）。
        padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + (GlassNavBar.isSupported ? GlassNavBar.contentInset : 0)),
        children: <Widget>[
          Center(
            child: Column(
              children: [
                TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: 0.0, end: 1.0),
                  duration: const Duration(milliseconds: 1000),
                  curve: Curves.elasticOut,
                  builder: (context, value, child) {
                    return Transform.scale(scale: value, child: child);
                  },
                  child: Container(
                    width: PlatformUtils.isMobile ? 80 : 96,
                    height: PlatformUtils.isMobile ? 80 : 96,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: theme.colorScheme.primary.withValues(alpha: 0.08), width: 1),
                      boxShadow: [
                        BoxShadow(
                          color: theme.colorScheme.primary.withValues(alpha: 0.06),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    padding: const EdgeInsets.all(16),
                    child: Image.asset('assets/icons/icon.png', fit: BoxFit.contain),
                  ),
                ),

                const SizedBox(height: 18),
                AngelPluginUnlockTrigger(
                  key: const ValueKey('about-app-name-angel-unlock'),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: Text(
                      i18n("app_name"),
                      style: AppTextStyles.t18.copyWith(fontWeight: FontWeight.bold, letterSpacing: 0.5),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: theme.dividerColor.withValues(alpha: 0.05), width: 0.5),
                  ),
                  child: Text(
                    'v${VersionUtil.version}',
                    style: AppTextStyles.t11.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(height: 28),
              ],
            ),
          ),
          context.buildGroupTitle(i18n("app_info")),
          const SizedBox(height: 8),
          context.buildModernCard([
            context.buildTile(
              icon: Remix.apps_2_line,
              title: i18n("app_name_label"),
              subtitle: i18n("app_name"),
              isLong: true,
              trailing: const SizedBox.shrink(),
              onTap: triggerAngelPluginUnlockTap,
            ),
            context.buildTile(
              icon: Remix.information_line,
              title: i18n("app_version_label"),
              subtitle: 'v${VersionUtil.version} (${i18n("app_build_label")} ${VersionUtil.buildNumber})',
              isLong: true,
            ),
            context.buildTile(
              icon: Remix.device_line,
              title: i18n("app_platform_label"),
              subtitle: _platformLabel,
              isLong: true,
            ),
            context.buildTile(
              icon: Remix.shield_user_line,
              title: i18n("license"),
              subtitle: 'GNU AGPL-3.0',
              onTap: openLicensePage,
            ),
            context.buildTile(
              icon: Remix.history_line,
              title: i18n("history"),
              subtitle: i18n("history_desc"),
              onTap: () => Get.toNamed(RoutePath.kVersionHistory),
            ),
          ]),
          const SizedBox(height: 24),
          context.buildGroupTitle(i18n("project")),
          const SizedBox(height: 8),
          context.buildModernCard([
            context.buildTile(
              icon: Remix.git_repository_line,
              title: i18n("upstream_project"),
              subtitle: '${i18n("upstream_project_desc")}\n${VersionUtil.upstreamProjectUrl}',
              isLong: true,
              onTap: () => unawaited(_openUrl(VersionUtil.upstreamProjectUrl)),
            ),
            context.buildTile(
              icon: Remix.code_s_slash_line,
              title: i18n("project_page"),
              subtitle: VersionUtil.projectUrl,
              isLong: true,
              onTap: () => unawaited(_openUrl(VersionUtil.projectUrl)),
            ),
          ]),
          const SizedBox(height: 24),
          context.buildGroupTitle(i18n("disclaimer")),
          const SizedBox(height: 8),
          context.buildModernCard([
            context.buildTile(
              icon: Remix.error_warning_line,
              title: i18n("disclaimer"),
              subtitle: i18n("disclaimer_content"),
              isLong: true,
              iconColor: theme.colorScheme.error,
            ),
          ]),
        ],
      ),
    );
  }

  Future<void> _openUrl(String url) async {
    if (_openingUrl) return;
    _openingUrl = true;
    try {
      // 通道异常时不能无限挂起，否则 _openingUrl 永远为 true，按钮从此失效。
      final bool opened = await ExternalUrl.open(url).timeout(const Duration(seconds: 8), onTimeout: () => false);
      if (!opened) ToastUtil.show(i18n('external_browser_not_opened'));
    } catch (e) {
      debugPrint('[about] open url failed: $e');
      ToastUtil.show(i18n('external_browser_not_opened'));
    } finally {
      _openingUrl = false;
    }
  }

  void openLicensePage() {
    // Flutter 自带的 LicensePage 内部使用默认 AppBar（56dp 返回键 + 16dp 标题间距）。
    // 这里把页面包进 CompactAppBarSpacing 再推入根导航，让返回键与标题也按
    // 播放详情页的紧凑间距显示。
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => CompactAppBarSpacing(
          child: LicensePage(
            applicationName: i18n("app_name"),
            applicationLegalese: i18n("app_legalese"),
            applicationVersion: VersionUtil.version,
            applicationIcon: Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(width: 60, child: Center(child: Image.asset('assets/icons/icon.png'))),
            ),
          ),
        ),
      ),
    );
  }
}
