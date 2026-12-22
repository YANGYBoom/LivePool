import 'dart:async';

import 'package:livepool/core/index.dart';
import 'package:livepool/features/browser/browser_preferences.dart';
import 'package:livepool/features/browser/browser_settings_controller.dart';

/// 站点浏览器统一设置页：全局默认、网站管理、收藏、历史、下载和站点数据。
class BrowserSiteSettingsPage extends StatelessWidget {
  const BrowserSiteSettingsPage({
    super.key,
    required this.settings,
    required this.onThemeChanged,
    required this.onUserAgentChanged,
    required this.onPickSearchEngine,
    required this.onManageSites,
    required this.onAddSite,
    required this.onLayout,
    required this.onBookmarks,
    required this.onHistory,
    required this.onDownloads,
    required this.onImportBookmarks,
    required this.onImportPasswords,
    required this.onClearAllData,
    required this.onAutoClearChanged,
  });

  final BrowserSettingsController settings;
  final ValueChanged<BrowserThemeMode> onThemeChanged;
  final ValueChanged<BrowserUserAgentMode> onUserAgentChanged;
  final ValueChanged<BrowserSearchEngine> onPickSearchEngine;
  final VoidCallback onManageSites;
  final VoidCallback onAddSite;
  final VoidCallback onLayout;

  /// 返回 true 表示用户已经在子页面里打开了一个网页，此时设置页一起退出。
  final Future<bool> Function() onBookmarks;
  final Future<bool> Function() onHistory;
  final VoidCallback onDownloads;
  final VoidCallback onImportBookmarks;
  final VoidCallback onImportPasswords;
  final VoidCallback onClearAllData;
  final ValueChanged<bool> onAutoClearChanged;

  Future<void> _openChild(BuildContext context, Future<bool> Function() open) async {
    final openedPage = await open();
    if (openedPage && context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: LivePoolAppBar(title: Text(i18n('browser_site_settings'))),
      body: Obx(() {
        final prefs = settings.prefs.v;
        return ListView(
          physics: const LivePoolScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            context.buildGroupTitle(i18n('browser_global_defaults')),
            context.buildModernCard([
              _dropdownTile<BrowserThemeMode>(
                context: context,
                icon: Icons.dark_mode_outlined,
                title: i18n('browser_theme_mode'),
                value: prefs.theme,
                items: {
                  BrowserThemeMode.system: i18n('browser_theme_system'),
                  BrowserThemeMode.alwaysOn: i18n('browser_theme_on'),
                  BrowserThemeMode.alwaysOff: i18n('browser_theme_off'),
                },
                onChanged: onThemeChanged,
              ),
              _dropdownTile<BrowserUserAgentMode>(
                context: context,
                icon: Icons.desktop_windows_outlined,
                title: i18n('browser_user_agent'),
                value: prefs.userAgent,
                items: {
                  BrowserUserAgentMode.mobile: i18n('browser_ua_mobile'),
                  BrowserUserAgentMode.desktop: i18n('browser_ua_desktop'),
                },
                onChanged: onUserAgentChanged,
              ),
              PopupMenuButton<BrowserSearchEngine>(
                key: const ValueKey('browser-search-engine-picker'),
                tooltip: i18n('browser_search_engine'),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                position: PopupMenuPosition.under,
                offset: const Offset(8, 0),
                constraints: anchoredMenuConstraints(context),
                onSelected: onPickSearchEngine,
                itemBuilder: (_) => <PopupMenuEntry<BrowserSearchEngine>>[
                  for (final engine in BrowserSearchEngine.values)
                    PopupMenuItem<BrowserSearchEngine>(
                      value: engine,
                      child: MenuListTile(
                        leading: const Icon(Icons.search_rounded, size: 20),
                        text: _searchEngineLabel(engine),
                        trailing: prefs.search.engine == engine
                            ? Icon(Icons.check_rounded, color: Theme.of(context).colorScheme.primary)
                            : null,
                      ),
                    ),
                ],
                child: IgnorePointer(
                  child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  leading: Icon(
                    Icons.manage_search_rounded,
                    color: Theme.of(context).colorScheme.primary,
                    size: 22,
                  ),
                  title: Text(
                    i18n('browser_search_engine'),
                    style: AppTextStyles.t15.copyWith(fontWeight: FontWeight.w600),
                  ),
                  // 自定义时把地址直接挂在标题下面，不再单独占一行。
                  subtitle: prefs.search.engine == BrowserSearchEngine.custom
                      ? Text(
                          prefs.search.customTemplate.isEmpty
                              ? i18n('browser_search_template_desc')
                              : prefs.search.customTemplate,
                          style: AppTextStyles.t12.copyWith(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        )
                      : null,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _searchEngineLabel(prefs.search.engine),
                        style: AppTextStyles.t15.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: 2),
                      const Icon(Icons.chevron_right_rounded, size: 20),
                    ],
                  ),
                  onTap: () {},
                  ),
                ),
              ),
            ]),
            const SizedBox(height: 20),
            context.buildGroupTitle(i18n('browser_settings_sites')),
            context.buildModernCard([
              _entryTile(
                context: context,
                icon: Icons.language_rounded,
                title: i18n('browser_manage_sites'),
                subtitle: i18n('browser_manage_sites_desc'),
                onTap: onManageSites,
              ),
              _entryTile(
                context: context,
                icon: Icons.add_rounded,
                title: i18n('browser_add_site'),
                subtitle: i18n('browser_add_site_desc'),
                onTap: onAddSite,
              ),
              _entryTile(
                context: context,
                icon: Icons.grid_view_rounded,
                title: i18n('browser_layout_settings'),
                subtitle: i18n('browser_layout_settings_desc'),
                onTap: onLayout,
              ),
            ]),
            const SizedBox(height: 20),
            context.buildGroupTitle(i18n('browser_settings_shortcuts')),
            context.buildModernCard([
              _entryTile(
                context: context,
                icon: Icons.bookmarks_outlined,
                title: i18n('browser_bookmarks'),
                subtitle: i18n('browser_bookmarks_subtitle'),
                onTap: () => unawaited(_openChild(context, onBookmarks)),
              ),
              _entryTile(
                context: context,
                icon: Icons.history_rounded,
                title: i18n('browser_history'),
                subtitle: i18n('browser_history_desc'),
                onTap: () => unawaited(_openChild(context, onHistory)),
              ),
              _entryTile(
                context: context,
                icon: Icons.download_outlined,
                title: i18n('browser_downloads'),
                subtitle: i18n('browser_downloads_desc'),
                onTap: onDownloads,
              ),
            ]),
            const SizedBox(height: 20),
            context.buildGroupTitle(i18n('browser_settings_import')),
            context.buildModernCard([
              _entryTile(
                context: context,
                icon: Icons.bookmark_add_outlined,
                title: i18n('browser_import_bookmarks'),
                subtitle: i18n('browser_import_bookmarks_desc'),
                onTap: onImportBookmarks,
              ),
              _entryTile(
                context: context,
                icon: Icons.key_outlined,
                title: i18n('browser_import_passwords'),
                subtitle: i18n('browser_import_passwords_desc'),
                onTap: onImportPasswords,
              ),
            ]),
            const SizedBox(height: 20),
            context.buildGroupTitle(i18n('browser_settings_data')),
            context.buildModernCard([
              _switchTile(
                context: context,
                icon: Icons.auto_delete_outlined,
                title: i18n('browser_auto_clear'),
                subtitle: i18n('browser_auto_clear_desc'),
                value: prefs.autoClearOnExit,
                onChanged: onAutoClearChanged,
              ),
              _entryTile(
                context: context,
                icon: Icons.cleaning_services_outlined,
                title: i18n('browser_clear_all_site_data'),
                subtitle: i18n('browser_clear_all_site_data_desc'),
                onTap: onClearAllData,
              ),
            ]),
          ],
        );
      }),
    );
  }

  String _searchEngineLabel(BrowserSearchEngine engine) => switch (engine) {
    BrowserSearchEngine.google => i18n('browser_search_google'),
    BrowserSearchEngine.bing => i18n('browser_search_bing'),
    BrowserSearchEngine.baidu => i18n('browser_search_baidu'),
    BrowserSearchEngine.duckduckgo => i18n('browser_search_duckduckgo'),
    BrowserSearchEngine.custom => i18n('browser_search_custom'),
  };

  Widget _dropdownTile<T>({
    required BuildContext context,
    required IconData icon,
    required String title,
    required T? value,
    String? hint,
    required Map<T, String> items,
    required ValueChanged<T> onChanged,
  }) {
    final theme = Theme.of(context);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      leading: Icon(icon, color: theme.colorScheme.primary, size: 22),
      title: Text(title, style: AppTextStyles.t15.copyWith(fontWeight: FontWeight.w600)),
      trailing: DropdownButton<T>(
        value: value,
        hint: hint == null ? null : Text(hint),
        underline: const SizedBox.shrink(),
        borderRadius: BorderRadius.circular(12),
        items: items.entries.map((entry) => DropdownMenuItem<T>(value: entry.key, child: Text(entry.value))).toList(),
        onChanged: (next) {
          if (next != null) onChanged(next);
        },
      ),
    );
  }

  Widget _switchTile({
    required BuildContext context,
    required IconData icon,
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    final theme = Theme.of(context);
    return SwitchListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      secondary: Icon(icon, color: theme.colorScheme.primary, size: 22),
      title: Text(title, style: AppTextStyles.t15.copyWith(fontWeight: FontWeight.w600)),
      subtitle: subtitle == null
          ? null
          : Text(subtitle, style: AppTextStyles.t12.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      value: value,
      onChanged: onChanged,
    );
  }

  Widget _entryTile({
    required BuildContext context,
    required IconData icon,
    required String title,
    String? subtitle,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      leading: Icon(icon, color: theme.colorScheme.primary, size: 22),
      title: Text(title, style: AppTextStyles.t15.copyWith(fontWeight: FontWeight.w600)),
      subtitle: subtitle == null
          ? null
          : Text(subtitle, style: AppTextStyles.t12.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      trailing: const Icon(Icons.chevron_right_rounded, size: 20),
      onTap: onTap,
    );
  }
}
