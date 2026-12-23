import 'package:livepool/core/index.dart';
import 'package:livepool/features/browser/browser_controller.dart';
import 'package:livepool/features/browser/browser_preferences.dart';

enum BrowserWebMenuAction {
  reload,
  forward,
  find,
  share,
  history,
  desktop,
  dark,
  downloads,
  bookmarks,
  clearPageData,
  incognito,
  screenshot,
  siteSettings,
}

/// 网页标题只做展示，不响应点击（改地址统一回起始页搜索框输入）。
class BrowserWebTitle extends StatelessWidget {
  const BrowserWebTitle({super.key, required this.browser});

  final BrowserController browser;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = (browser.title ?? '').trim();
    final address = browser.address;
    final primary = title.isEmpty ? (address.isEmpty ? i18n('browser_title') : address) : title;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: Text(
        primary,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// App-bar actions for the web page: back, tabs, bookmark toggle and the
/// overflow menu. Kept as a focused widget so browser page navigation stays
/// readable and the menu actions can be routed through one enum callback.
class BrowserWebActions extends StatelessWidget {
  const BrowserWebActions({
    super.key,
    required this.browser,
    required this.bookmarked,
    required this.tabCount,
    required this.runtime,
    required this.incognito,
    required this.downloadCount,
    required this.onBack,
    required this.onOpenTabs,
    required this.onToggleBookmark,
    required this.onMenuAction,
  });

  final BrowserController browser;
  final bool bookmarked;
  final int tabCount;
  final BrowserRuntimeConfig runtime;
  final bool incognito;
  final int downloadCount;
  final VoidCallback onBack;
  final VoidCallback onOpenTabs;
  final VoidCallback onToggleBookmark;
  final ValueChanged<BrowserWebMenuAction> onMenuAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: const ValueKey('browser-web-back'),
          tooltip: i18n('browser_back'),
          onPressed: onBack,
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        IconButton(
          key: const ValueKey('browser-tabs'),
          tooltip: i18n('browser_tabs'),
          onPressed: onOpenTabs,
          icon: Badge.count(
            count: tabCount,
            isLabelVisible: tabCount > 1,
            child: const Icon(Icons.filter_none_rounded),
          ),
        ),
        IconButton(
          key: const ValueKey('browser-bookmark'),
          tooltip: i18n('browser_bookmark_toggle'),
          onPressed: onToggleBookmark,
          icon: Icon(
            bookmarked ? Icons.star_rounded : Icons.star_outline_rounded,
            color: bookmarked ? theme.colorScheme.primary : null,
          ),
        ),
        PopupMenuButton<BrowserWebMenuAction>(
          tooltip: i18n('browser_more'),
          constraints: anchoredMenuConstraints(context),
          onSelected: onMenuAction,
          itemBuilder: (context) => [
            PopupMenuItem(
              value: BrowserWebMenuAction.siteSettings,
              child: ListTile(
                leading: const Icon(Icons.settings_outlined),
                title: Text(i18n('browser_site_settings')),
                contentPadding: EdgeInsets.zero,
              ),
            ),
            PopupMenuItem(
              value: BrowserWebMenuAction.reload,
              child: ListTile(
                leading: Icon(browser.isLoading ? Icons.close_rounded : Icons.refresh_rounded),
                title: Text(i18n(browser.isLoading ? 'browser_stop' : 'browser_refresh')),
                contentPadding: EdgeInsets.zero,
              ),
            ),
            PopupMenuItem(
              value: BrowserWebMenuAction.forward,
              enabled: browser.canGoForward,
              child: ListTile(
                leading: const Icon(Icons.arrow_forward_rounded),
                title: Text(i18n('browser_forward')),
                contentPadding: EdgeInsets.zero,
              ),
            ),
            PopupMenuItem(
              value: BrowserWebMenuAction.find,
              child: ListTile(
                leading: const Icon(Icons.search_rounded),
                title: Text(i18n('browser_find_in_page')),
                contentPadding: EdgeInsets.zero,
              ),
            ),
            PopupMenuItem(
              value: BrowserWebMenuAction.share,
              child: ListTile(
                leading: const Icon(Icons.share_outlined),
                title: Text(i18n('browser_share_page')),
                contentPadding: EdgeInsets.zero,
              ),
            ),
            PopupMenuItem(
              value: BrowserWebMenuAction.history,
              child: ListTile(
                leading: const Icon(Icons.history_rounded),
                title: Text(i18n('browser_history')),
                contentPadding: EdgeInsets.zero,
              ),
            ),
            PopupMenuItem(
              value: BrowserWebMenuAction.desktop,
              child: ListTile(
                leading: const Icon(Icons.desktop_windows_outlined),
                title: Text(i18n('browser_desktop_site')),
                contentPadding: EdgeInsets.zero,
                trailing: Icon(
                  runtime.isDesktop ? Icons.check_rounded : null,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
            PopupMenuItem(
              value: BrowserWebMenuAction.dark,
              child: ListTile(
                leading: const Icon(Icons.dark_mode_outlined),
                title: Text(i18n('browser_theme_mode')),
                contentPadding: EdgeInsets.zero,
                trailing: Icon(
                  runtime.theme == BrowserThemeMode.alwaysOn ? Icons.check_rounded : null,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
            PopupMenuItem(
              value: BrowserWebMenuAction.downloads,
              child: ListTile(
                leading: const Icon(Icons.download_outlined),
                title: Text(
                  downloadCount == 0 ? i18n('browser_downloads') : '${i18n('browser_downloads')} ($downloadCount)',
                ),
                contentPadding: EdgeInsets.zero,
              ),
            ),
            PopupMenuItem(
              value: BrowserWebMenuAction.bookmarks,
              child: ListTile(
                leading: const Icon(Icons.bookmarks_outlined),
                title: Text(i18n('browser_bookmarks')),
                contentPadding: EdgeInsets.zero,
              ),
            ),
            PopupMenuItem(
              value: BrowserWebMenuAction.clearPageData,
              child: ListTile(
                leading: const Icon(Icons.cleaning_services_outlined),
                title: Text(i18n('browser_clear_current_page_data')),
                contentPadding: EdgeInsets.zero,
              ),
            ),
            PopupMenuItem(
              value: BrowserWebMenuAction.incognito,
              child: ListTile(
                leading: Icon(incognito ? Icons.visibility_off_rounded : Icons.visibility_off_outlined),
                title: Text(i18n('browser_incognito')),
                contentPadding: EdgeInsets.zero,
                trailing: Icon(incognito ? Icons.check_rounded : null, size: 18, color: theme.colorScheme.primary),
              ),
            ),
            PopupMenuItem(
              value: BrowserWebMenuAction.screenshot,
              child: ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: Text(i18n('browser_screenshot')),
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
