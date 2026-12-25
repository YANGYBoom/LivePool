import 'package:remixicon/remixicon.dart';
import 'package:livepool/get/get.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/domains/iptv/presentation/iptv_page.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/history/history_page.dart';
import 'package:livepool/domains/wallpaper/presentation/wallpaper_page.dart';
import 'package:livepool/features/backup/backup_page.dart';
import 'package:livepool/features/settings/pages/cache_data_settings_page.dart';
import 'package:livepool/features/settings/pages/general_settings_page.dart';
import 'package:livepool/features/settings/pages/local_interaction_settings_page.dart';
import 'package:livepool/features/settings/pages/navigation_settings_page.dart';
import 'package:livepool/features/settings/pages/network_proxy_settings_page.dart';
import 'package:livepool/features/settings/pages/player_kernel_settings_page.dart';
import 'package:livepool/features/settings/pages/refresh_settings_page.dart';
import 'package:livepool/features/settings/pages/theme_settings_page.dart';
import 'package:livepool/features/settings/pages/video_settings_page.dart';

/// 设置项分级。
///
/// 「基础」是日常最常用的入口，进入设置页即可见；「高级」是内核、网络、显示
/// 这类调参入口，默认折叠在一个分组里，避免把常用项推到屏幕之外；「页脚」是
/// 「关于」这类不需要常驻首屏、但要始终可点到的入口，固定排在整页最后。
enum SettingsTier { basic, advanced, footer }

/// 设置页上的一条入口。
///
/// 条目只描述「怎么展示」和「点开去哪里」，不含任何布局：分组标题、卡片、
/// 折叠区都由页面统一渲染，搜索与分级才能只按数据过滤而不必重写视图。
class SettingsEntry {
  const SettingsEntry({
    required this.id,
    required this.group,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.tier,
    required this.onTap,
  });

  /// 稳定标识，用于测试与 key（`settings-entry-<id>`）。
  final String id;

  /// 所属分组标题，搜索时也参与匹配。
  final String group;
  final IconData icon;
  final String title;
  final String subtitle;
  final SettingsTier tier;
  final VoidCallback onTap;

  /// 搜索匹配：标题、副标题与分组名任一命中即算，忽略大小写与首尾空格。
  bool matches(String query) {
    if (query.isEmpty) return true;
    final String normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return true;
    return title.toLowerCase().contains(normalized) ||
        subtitle.toLowerCase().contains(normalized) ||
        group.toLowerCase().contains(normalized);
  }
}

/// 构建当前设置页的全部入口（含分级与分组）。
///
/// 每次 build 都重新生成：文案跟随语言切换，IPTV 入口跟随系统形态；条目的
/// 跳转目标都是 const 页面，重建成本可以忽略。
List<SettingsEntry> buildSettingsCatalog() {
  final String viewingGroup = i18n('settings_viewing_experience');
  final String generalGroup = i18n('general_settings');
  final String platformGroup = i18n('settings_platform_and_network');
  final String dataGroup = i18n('settings_app_and_data');

  return <SettingsEntry>[
    /// 观看体验：主题、视频、播放器内核、背景、刷新率与本地互动。
    SettingsEntry(
      id: 'theme',
      group: viewingGroup,
      icon: Remix.palette_line,
      title: i18n('theme_customization'),
      subtitle: i18n('theme_customization_desc'),
      tier: SettingsTier.basic,
      onTap: () => Get.to(() => const ThemeSettingsPage()),
    ),
    SettingsEntry(
      id: 'background',
      group: viewingGroup,
      icon: Remix.image_line,
      title: i18n('ui_background_settings'),
      subtitle: i18n('background_entry_subtitle'),
      tier: SettingsTier.advanced,
      onTap: () => Get.to(() => const WallpaperPage()),
    ),
    SettingsEntry(
      id: 'refresh',
      group: viewingGroup,
      icon: Remix.refresh_line,
      title: i18n('refresh_settings'),
      subtitle: i18n('refresh_settings_subtitle'),
      tier: SettingsTier.advanced,
      onTap: () => Get.to(() => const RefreshSettingsPage()),
    ),
    SettingsEntry(
      id: 'video',
      group: viewingGroup,
      icon: Remix.film_line,
      title: i18n('video'),
      subtitle: i18n('video_desc'),
      tier: SettingsTier.basic,
      onTap: () => Get.to(() => const VideoSettingsPage()),
    ),
    SettingsEntry(
      id: 'player_kernel',
      group: viewingGroup,
      icon: Remix.cpu_line,
      title: i18n('player_kernel'),
      subtitle: i18n('player_kernel_desc'),
      tier: SettingsTier.advanced,
      onTap: () => Get.to(() => const PlayerKernelSettingsPage()),
    ),
    SettingsEntry(
      id: 'local_interaction',
      group: viewingGroup,
      icon: Icons.auto_awesome_rounded,
      title: i18n('local_interaction_title'),
      subtitle: i18n('local_interaction_settings_desc'),
      tier: SettingsTier.advanced,
      onTap: () => Get.to(() => const LocalInteractionSettingsPage()),
    ),

    /// 通用设置：这两页在 84cc578「设置升为底栏页签」重构时丢了入口，
    /// 页面的功能还在但用户碰不到。恢复入口而不是删页面。
    SettingsEntry(
      id: 'general',
      group: generalGroup,
      icon: Remix.settings_3_line,
      title: i18n('general'),
      subtitle: i18n('general_desc'),
      tier: SettingsTier.basic,
      onTap: () => Get.to(() => const GeneralSettingsPage()),
    ),
    SettingsEntry(
      id: 'navigation',
      group: generalGroup,
      icon: Remix.dashboard_3_line,
      title: i18n('navigation_display_settings'),
      subtitle: i18n('navigation_display_settings_desc'),
      tier: SettingsTier.advanced,
      onTap: () => Get.to(() => const NavigationSettingsPage()),
    ),

    /// 平台与网络：改的是取流与请链路本身，属于进阶配置。
    if (Sites.supportsIptv)
      SettingsEntry(
        id: 'iptv',
        group: platformGroup,
        icon: Remix.tv_line,
        title: i18n('iptv_settings'),
        subtitle: i18n('manage_iptv_sources'),
        tier: SettingsTier.advanced,
        onTap: () => Get.to(() => const IptvPage()),
      ),
    SettingsEntry(
      id: 'network_proxy',
      group: platformGroup,
      icon: Remix.global_line,
      title: i18n('custom_network_proxy'),
      subtitle: i18n('custom_network_proxy_desc'),
      tier: SettingsTier.advanced,
      onTap: () => Get.to(() => const NetworkProxySettingsPage()),
    ),

    /// 应用与数据：清理、历史、备份与「关于」，全是日常会点到的。
    SettingsEntry(
      id: 'cache',
      group: dataGroup,
      icon: Remix.database_2_line,
      title: i18n('cache_and_data'),
      subtitle: i18n('cache_and_data_desc'),
      tier: SettingsTier.basic,
      onTap: () => Get.to(() => const CacheDataSettingsPage()),
    ),
    SettingsEntry(
      id: 'history',
      group: dataGroup,
      icon: Remix.history_line,
      title: i18n('history'),
      subtitle: i18n('watch_history_desc'),
      tier: SettingsTier.basic,
      onTap: () => Get.to(() => const HistoryPage()),
    ),
    SettingsEntry(
      id: 'backup',
      group: dataGroup,
      icon: Remix.cloud_line,
      title: i18n('backup_recover'),
      subtitle: i18n('backup_recover_desc'),
      tier: SettingsTier.basic,
      onTap: () => Get.to(() => const BackupPage()),
    ),
    // 「关于」页是检查更新、版本历史与开源许可的唯一入口。这几个页面只挂在
    // /about 路由上，路由本身没有其它导航点，所以这一项必须留在设置页；
    // 但它是"看一眼就走"的页面，排在「高级设置」下方做页脚，不占常用入口的位置。
    SettingsEntry(
      id: 'about',
      group: dataGroup,
      icon: Remix.information_line,
      title: i18n('about'),
      subtitle: i18n('about_desc'),
      tier: SettingsTier.footer,
      onTap: () => Get.toNamed<void>(RoutePath.kAbout),
    ),
  ];
}

/// 按分组保持原始顺序把条目切开，供页面逐组渲染。
///
List<MapEntry<String, List<SettingsEntry>>> groupSettingsEntries(List<SettingsEntry> entries) {
  final List<MapEntry<String, List<SettingsEntry>>> groups = <MapEntry<String, List<SettingsEntry>>>[];
  for (final SettingsEntry entry in entries) {
    if (groups.isNotEmpty && groups.last.key == entry.group) {
      groups.last.value.add(entry);
    } else {
      groups.add(MapEntry<String, List<SettingsEntry>>(entry.group, <SettingsEntry>[entry]));
    }
  }
  return groups;
}