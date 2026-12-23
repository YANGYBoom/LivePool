import 'package:livepool/core/index.dart';
import 'package:livepool/features/browser/bookmarks_page.dart';
import 'package:livepool/features/browser/browser_controller.dart';
import 'package:livepool/features/browser/browser_credential_controller.dart';
import 'package:livepool/features/browser/browser_password_page.dart';
import 'package:livepool/features/browser/web_bookmark_controller.dart';

/// Bookmarks/password side-actions used by the browser page.
///
/// The page still owns the WebView and navigation, while this controller
/// decides bookmark state and routes to the bookmark/password managers.
class BrowserBookmarkActionController {
  const BrowserBookmarkActionController({required this.browser, required this.bookmarks, required this.credentials});

  /// Reads the active tab's browser at call time; switching tabs replaces it.
  final BrowserController Function() browser;
  final WebBookmarkController bookmarks;
  final BrowserCredentialController credentials;

  bool get isCurrentBookmarked => bookmarks.isBookmarked(browser().address);

  /// 切换当前页面的书签；取不到引擎地址时视为未改变。
  Future<bool> toggleCurrent() async {
    final current = browser();
    final url = await current.engineUrl();
    if (url == null) return false;
    bookmarks.toggle(title: current.title ?? url, url: url);
    return true;
  }

  /// 打开书签管理页并返回用户选中的地址；未选择时返回 null。
  Future<String?> pickBookmark(BuildContext context, {bool autoImport = false}) {
    return Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => BookmarksPage(controller: bookmarks, autoImport: autoImport),
      ),
    );
  }

  Future<void> openPasswords(BuildContext context, {bool autoImport = false}) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => BrowserPasswordPage(controller: credentials, autoImport: autoImport),
      ),
    );
  }
}
