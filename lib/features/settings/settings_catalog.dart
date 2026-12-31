import 'dart:io';

import 'package:remixicon/remixicon.dart';
import 'package:livepool/get/get.dart';
import 'package:livepool/core/consts/app_consts.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/platform_utils.dart';
import 'package:livepool/core/source_check/source_check_feature.dart';
import 'package:livepool/domains/iptv/presentation/iptv_page.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/history/history_page.dart';
import 'package:livepool/domains/wallpaper/presentation/wallpaper_page.dart';
import 'package:livepool/features/backup/backup_page.dart';
import 'package:livepool/features/settings/pages/area_cover_mapping_page.dart';
import 'package:livepool/features/settings/pages/asmr_sleep_settings_page.dart';
import 'package:livepool/features/settings/pages/audience_metric_settings_page.dart';
import 'package:livepool/features/settings/pages/cache_data_settings_page.dart';
import 'package:livepool/features/settings/pages/general_settings_page.dart';
import 'package:livepool/features/settings/pages/live_start_notification_settings_page.dart';
import 'package:livepool/features/settings/pages/local_interaction_settings_page.dart';
import 'package:livepool/features/settings/pages/navigation_settings_page.dart';
import 'package:livepool/features/settings/pages/network_proxy_settings_page.dart';
import 'package:livepool/features/settings/pages/pages_cards_settings_page.dart';
import 'package:livepool/features/settings/pages/platform_area_visibility_page.dart';
import 'package:livepool/features/settings/pages/platform_settings_page.dart';
import 'package:livepool/features/settings/pages/player_kernel_settings_page.dart';
import 'package:livepool/features/settings/pages/portrait_live_settings_page.dart';
import 'package:livepool/features/settings/pages/refresh_rate_settings_page.dart';
import 'package:livepool/features/settings/pages/refresh_settings_page.dart';
import 'package:livepool/features/settings/pages/theme_settings_page.dart';
import 'package:livepool/features/settings/pages/video_settings_page.dart';

/// 「我的」页的六个一级分类。
///
/// 分类只描述「是什么、适合去哪找」，具体条目统一由 [buildSettingsCatalog]
/// 给出。页面按分类把条目切成列表，搜索则跨全部分类过滤。
enum SettingsCategoryId { playback, appearance, platform, interaction, data, system }

class SettingsCategory {
  const SettingsCategory({required this.id, required this.icon, required this.title, required this.description});

  final SettingsCategoryId id;
  final IconData icon;
  final String title;
  final String description;
}

/// 设置页上的一条入口。
///
/// [value] 返回该入口的当前值文本（例如「已开启」「省电」），由页面包在
/// `Obx` 里渲染，读取到 Rx 时切换设置会即时刷新；返回 null 则不显示值标签。
class SettingsEntry {
  const SettingsEntry({
    required this.id,
    required this.category,
    required this.categoryTitle,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.value,
  });

  /// 稳定标识，用于测试与 key（`my-entry-<id>`）。
  final String id;
  final SettingsCategoryId category;

  /// 所属分类标题，搜索时也参与匹配。
  final String categoryTitle;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final String Function()? value;

  /// 搜索匹配：标题、副标题与分组名任一命中即算，忽略大小写与首尾空格。
  bool matches(String query) {
    if (query.isEmpty) return true;
    final String normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return true;
    return title.toLowerCase().contains(normalized) ||
        subtitle.toLowerCase().contains(normalized) ||
        categoryTitle.toLowerCase().contains(normalized);
  }
}

/// 六个分类的固定顺序与文案。
List<SettingsCategory> buildSettingsCategories() {
  return <SettingsCategory>[
    SettingsCategory(
      id: SettingsCategoryId.playback,
      icon: Remix.play_circle_line,
      title: i18nOr('my_category_playback', '播放体验'),
      description: i18nOr('my_category_playback_desc', '管播放、画面和观看方式'),
    ),
    SettingsCategory(
      id: SettingsCategoryId.appearance,
      icon: Remix.contrast_2_line,
      title: i18nOr('my_category_appearance', '外观与布局'),
      description: i18nOr('my_category_appearance_desc', '主题、字体语言、界面布局'),
    ),
    SettingsCategory(
      id: SettingsCategoryId.platform,
      icon: Remix.apps_2_line,
      title: i18nOr('my_category_platform', '平台与内容'),
      description: i18nOr('my_category_platform_desc', '直播平台、分区与内容源'),
    ),
    SettingsCategory(
      id: SettingsCategoryId.interaction,
      icon: Remix.sparkling_2_line,
      title: i18nOr('my_category_interaction', '互动与通知'),
      description: i18nOr('my_category_interaction_desc', '本地互动、通知与常用工具'),
    ),
    SettingsCategory(
      id: SettingsCategoryId.data,
      icon: Remix.database_2_line,
      title: i18nOr('my_category_data', '网络与数据'),
      description: i18nOr('my_category_data_desc', '代理、缓存、记录与备份'),
    ),
    SettingsCategory(
      id: SettingsCategoryId.system,
      icon: Remix.settings_3_line,
      title: i18nOr('my_category_system', '系统与关于'),
      description: i18nOr('my_category_system_desc', '启动、定时、窗口与版本'),
    ),
  ];
}

String _themeModeShortLabel() {
  final String mode = SettingsService.to.theme.resolvedThemeModeName;
  return switch (mode) {
    'Light' => i18nOr('my_val_theme_light', '浅色'),
    'Dark' => i18nOr('my_val_theme_dark', '深色'),
    _ => i18nOr('my_val_theme_system', '跟随系统'),
  };
}

String _refreshRateShortLabel() {
  return switch (SettingsService.to.app.refreshRateMode) {
    AppRefreshRateMode.powerSaving => i18nOr('my_val_refresh_power', '省电'),
    AppRefreshRateMode.balanced => i18nOr('my_val_refresh_balanced', '均衡'),
    AppRefreshRateMode.performance => i18nOr('my_val_refresh_performance', '最高'),
  };
}

String _enabledLabel(bool enabled) => enabled ? i18n('enabled') : i18n('disabled');

/// 构建「我的」页的全部入口（含分类归属与当前值读取）。
///
/// 每次 build 都重新生成：文案跟随语言切换，IPTV / 刷新率 / 开播提醒等入口
/// 跟随系统形态。
List<SettingsEntry> buildSettingsCatalog() {
  final Map<SettingsCategoryId, String> titleOf = <SettingsCategoryId, String>{
    for (final SettingsCategory category in buildSettingsCategories()) category.id: category.title,
  };
  SettingsEntry entry({
    required String id,
    required SettingsCategoryId category,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    String Function()? value,
  }) {
    return SettingsEntry(
      id: id,
      category: category,
      categoryTitle: titleOf[category]!,
      icon: icon,
      title: title,
      subtitle: subtitle,
      onTap: onTap,
      value: value,
    );
  }

  final bool supportsRefreshRate = Platform.isAndroid || Platform.isWindows || PlatformUtils.isOhos;

  return <SettingsEntry>[
    // ---------------- 播放体验 ----------------
    entry(
      id: 'video',
      category: SettingsCategoryId.playback,
      icon: Remix.play_circle_line,
      title: i18nOr('my_entry_video_playback', '视频与播放'),
      subtitle: i18nOr('my_entry_video_playback_desc', '自动全屏、常亮、后台播放、画中画'),
      value: () => SettingsService.to.player.ohosPipOnBackground.v
          ? i18nOr('my_val_pip_on', '小窗 开')
          : i18nOr('my_val_pip_off', '小窗 关'),
      onTap: () => Get.to(() => const VideoSettingsPage()),
    ),
    entry(
      id: 'player_kernel',
      category: SettingsCategoryId.playback,
      icon: Remix.cpu_line,
      title: i18nOr('my_entry_player_kernel', '播放器内核'),
      subtitle: i18nOr('my_entry_player_kernel_desc', '内核切换、硬解、超分、MPV 高级'),
      onTap: () => Get.to(() => const PlayerKernelSettingsPage()),
    ),
    entry(
      id: 'portrait_live',
      category: SettingsCategoryId.playback,
      icon: Remix.smartphone_line,
      title: i18nOr('portrait_live_settings', '竖屏直播适配'),
      subtitle: i18nOr('my_entry_portrait_live_desc', '自动识别横竖屏，统一三种画面显示'),
      value: () => _enabledLabel(SettingsService.to.player.enablePortraitStreamAdaptation.v),
      onTap: () => Get.to(() => const PortraitLiveSettingsPage()),
    ),
    entry(
      id: 'audience_metric',
      category: SettingsCategoryId.playback,
      icon: Remix.group_line,
      title: i18nOr('my_entry_audience_metric', '观看数据口径'),
      subtitle: i18nOr('my_entry_audience_metric_desc', '热度还是真实在线人数，按平台设'),
      value: () => SettingsService.to.app.preferRealOnlineCounts.v
          ? i18nOr('my_val_real_online', '真实人数')
          : i18nOr('my_val_platform_heat', '平台热度'),
      onTap: () => Get.to(() => const AudienceMetricSettingsPage()),
    ),
    if (Platform.isAndroid)
      entry(
        id: 'asmr_sleep',
        category: SettingsCategoryId.playback,
        icon: Remix.moon_clear_line,
        title: i18nOr('my_entry_asmr_sleep', '自动助眠'),
        subtitle: i18nOr('my_entry_asmr_sleep_desc', '进入新直播间自动纯音频并定时停止'),
        value: () => _enabledLabel(SettingsService.to.app.enableAsmrSleepMode.v),
        onTap: () => Get.to(() => const AsmrSleepSettingsPage()),
      ),

    // ---------------- 外观与布局 ----------------
    entry(
      id: 'theme',
      category: SettingsCategoryId.appearance,
      icon: Remix.palette_line,
      title: i18nOr('my_entry_theme_appearance', '主题与外观'),
      subtitle: i18nOr('my_entry_theme_appearance_desc', '主题模式、外观、主色、字体字号、语言地区'),
      value: _themeModeShortLabel,
      onTap: () => Get.to(() => const ThemeSettingsPage()),
    ),
    entry(
      id: 'background',
      category: SettingsCategoryId.appearance,
      icon: Remix.image_line,
      title: i18nOr('my_entry_background_wallpaper', '背景与壁纸'),
      subtitle: i18n('background_entry_subtitle'),
      onTap: () => Get.to(() => const WallpaperPage()),
    ),
    entry(
      id: 'navigation',
      category: SettingsCategoryId.appearance,
      icon: Remix.layout_bottom_line,
      title: i18n('bottom_nav_style_settings'),
      subtitle: i18nOr('my_entry_navigation_desc', '导航栏样式、显示与排序'),
      value: () => i18n(AppConsts.bottomNavStyleLabel(SettingsService.to.theme.resolvedBottomNavStyle)),
      onTap: () => Get.to(() => const NavigationSettingsPage()),
    ),
    entry(
      id: 'pages_cards',
      category: SettingsCategoryId.appearance,
      icon: Remix.layout_grid_line,
      title: i18nOr('my_entry_pages_cards', '页面与卡片'),
      subtitle: i18nOr('my_entry_pages_cards_desc', '房间卡片、分页交互与网格间距'),
      onTap: () => Get.to(() => const PagesCardsSettingsPage()),
    ),
    if (supportsRefreshRate)
      entry(
        id: 'refresh_rate',
        category: SettingsCategoryId.appearance,
        icon: Remix.speed_up_line,
        title: i18n('refresh_rate_mode'),
        subtitle: i18nOr('my_entry_refresh_rate_desc', '省电 / 均衡 / 最高，弹幕帧率随之联动'),
        value: _refreshRateShortLabel,
        onTap: () => Get.to(() => const RefreshRateSettingsPage()),
      ),

    // ---------------- 平台与内容 ----------------
    entry(
      id: 'platform',
      category: SettingsCategoryId.platform,
      icon: Remix.apps_2_line,
      title: i18nOr('platform_settings', '直播平台显示与授权'),
      subtitle: i18nOr('platform_settings_desc', '修改直播平台显示'),
      onTap: () => Get.to(() => const PlatformSettingsPage()),
    ),
    entry(
      id: 'area_visibility',
      category: SettingsCategoryId.platform,
      icon: Remix.layout_grid_line,
      title: i18nOr('platform_area_visibility', '直播平台分区管理'),
      subtitle: i18nOr('platform_area_visibility_desc', '按平台分组，显隐指定分区'),
      onTap: () => Get.to(() => const PlatformAreaVisibilityPage()),
    ),
    entry(
      id: 'area_cover',
      category: SettingsCategoryId.platform,
      icon: Remix.image_2_line,
      title: i18n('area_cover_mapping_title'),
      subtitle: i18nOr('area_cover_mapping_subtitle', '为平台一键替换分区板块封面'),
      onTap: () => Get.to(() => const AreaCoverMappingPage()),
    ),
    if (Sites.supportsIptv)
      entry(
        id: 'iptv',
        category: SettingsCategoryId.platform,
        icon: Remix.tv_line,
        title: i18n('iptv_settings'),
        subtitle: i18n('manage_iptv_sources'),
        onTap: () => Get.to(() => const IptvPage()),
      ),
    if (SourceCheckFeature.enabled)
      entry(
        id: 'source_check',
        category: SettingsCategoryId.platform,
        icon: Remix.radar_line,
        title: i18n('source_check_title'),
        subtitle: i18nOr('my_entry_source_check_desc', '检测直播源可用性与延迟'),
        onTap: () => Get.toNamed(RoutePath.kSourceCheck),
      ),
    entry(
      id: 'refresh',
      category: SettingsCategoryId.platform,
      icon: Remix.refresh_line,
      title: i18n('refresh_settings'),
      subtitle: i18n('refresh_settings_subtitle'),
      onTap: () => Get.to(() => const RefreshSettingsPage()),
    ),

    // ---------------- 互动与通知 ----------------
    entry(
      id: 'local_interaction',
      category: SettingsCategoryId.interaction,
      icon: Icons.auto_awesome_rounded,
      title: i18n('local_interaction_title'),
      subtitle: i18n('local_interaction_settings_desc'),
      onTap: () => Get.to(() => const LocalInteractionSettingsPage()),
    ),
    if (PlatformUtils.isOhos)
      entry(
        id: 'live_notification',
        category: SettingsCategoryId.interaction,
        icon: Remix.notification_3_line,
        title: i18n('live_start_notification'),
        subtitle: i18n('live_start_notification_subtitle'),
        value: () => _enabledLabel(SettingsService.to.app.enableLiveStartNotification.v),
        onTap: () => Get.to(() => const LiveStartNotificationSettingsPage()),
      ),
    entry(
      id: 'third_party_auth',
      category: SettingsCategoryId.interaction,
      icon: Remix.user_settings_line,
      title: i18n('third_party_auth'),
      subtitle: i18nOr('my_entry_third_party_auth_desc', '平台账号登录与授权管理'),
      onTap: () => Get.toNamed(RoutePath.kSettingsAccount),
    ),
    entry(
      id: 'open_link',
      category: SettingsCategoryId.interaction,
      icon: Remix.links_line,
      title: i18n('open_link'),
      subtitle: i18nOr('my_entry_open_link_desc', '通过链接打开直播间或页面'),
      onTap: () => Get.toNamed(RoutePath.kToolbox),
    ),

    // ---------------- 网络与数据 ----------------
    entry(
      id: 'network_proxy',
      category: SettingsCategoryId.data,
      icon: Remix.global_line,
      title: i18n('custom_network_proxy'),
      subtitle: i18n('custom_network_proxy_desc'),
      onTap: () => Get.to(() => const NetworkProxySettingsPage()),
    ),
    entry(
      id: 'cache',
      category: SettingsCategoryId.data,
      icon: Remix.database_2_line,
      title: i18n('cache_and_data'),
      subtitle: i18n('cache_and_data_desc'),
      onTap: () => Get.to(() => const CacheDataSettingsPage()),
    ),
    entry(
      id: 'history',
      category: SettingsCategoryId.data,
      icon: Remix.history_line,
      title: i18n('history'),
      subtitle: i18n('watch_history_desc'),
      onTap: () => Get.to(() => const HistoryPage()),
    ),
    entry(
      id: 'backup',
      category: SettingsCategoryId.data,
      icon: Remix.cloud_line,
      title: i18n('backup_recover'),
      subtitle: i18n('backup_recover_desc'),
      onTap: () => Get.to(() => const BackupPage()),
    ),

    // ---------------- 系统与关于 ----------------
    entry(
      id: 'system',
      category: SettingsCategoryId.system,
      icon: Remix.settings_4_line,
      title: i18nOr('my_entry_system_window', '系统与窗口'),
      subtitle: i18nOr('my_entry_system_window_desc', '启动画面、定时退出与窗口设置'),
      onTap: () => Get.to(() => const GeneralSettingsPage()),
    ),
    entry(
      id: 'about',
      category: SettingsCategoryId.system,
      icon: Remix.information_line,
      title: i18nOr('my_entry_about_update', '关于与更新'),
      subtitle: i18n('about_desc'),
      onTap: () => Get.toNamed<void>(RoutePath.kAbout),
    ),
  ];
}

/// 按分类顺序把条目切开，供页面逐类渲染；空分类不返回。
List<MapEntry<SettingsCategoryId, List<SettingsEntry>>> groupSettingsEntriesByCategory(
  List<SettingsCategory> categories,
  List<SettingsEntry> entries,
) {
  final List<MapEntry<SettingsCategoryId, List<SettingsEntry>>> groups =
      <MapEntry<SettingsCategoryId, List<SettingsEntry>>>[];
  for (final SettingsCategory category in categories) {
    final List<SettingsEntry> items = entries
        .where((SettingsEntry entry) => entry.category == category.id)
        .toList(growable: false);
    if (items.isNotEmpty) groups.add(MapEntry<SettingsCategoryId, List<SettingsEntry>>(category.id, items));
  }
  return groups;
}
