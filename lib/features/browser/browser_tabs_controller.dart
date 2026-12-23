import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/features/browser/browser_controller.dart';
import 'package:livepool/features/browser/browser_preferences.dart';

/// One browser tab: it owns its browser controller, find controller and the
/// WebView created for it, so switching tabs preserves page and find state.
class BrowserTab {
  BrowserTab({required this.id, required this.browser, required this.find});

  final String id;
  final BrowserController browser;

  /// Created with the platform WebView; headless tests may omit it.
  final FindInteractionController? find;
  InAppWebViewController? webView;
}

typedef BrowserTabFindResultCallback = void Function(BrowserController browser, int activeMatch, int totalMatches);

/// Owns the browser's tab collection and active-tab selection.
///
/// Platform WebViews are still mounted by the page, but the ordering, active
/// target after closing a tab and tab creation no longer live in the page
/// widget itself.
class BrowserTabsController {
  BrowserTabsController({required this.search, required this.onFindResult});

  final BrowserSearchConfig Function() search;
  final BrowserTabFindResultCallback onFindResult;

  final List<BrowserTab> tabs = <BrowserTab>[];
  int _sequence = 0;
  BrowserTab? _active;

  BrowserTab get active => _active!;
  bool get hasActive => _active != null;
  int get length => tabs.length;

  BrowserTab initialize({String? initialAddress}) {
    final tab = createTab(initialAddress: initialAddress);
    tabs.add(tab);
    _active = tab;
    return tab;
  }

  BrowserTab createTab({String? initialAddress}) {
    final id = 'tab-${_sequence++}';
    final browser = BrowserController(initialAddress: initialAddress, search: search());
    final find = FindInteractionController(
      onFindResultReceived: (_, activeMatch, totalMatches, _) => onFindResult(browser, activeMatch, totalMatches),
    );
    return BrowserTab(id: id, browser: browser, find: find);
  }

  void add(BrowserTab tab) => tabs.add(tab);

  void setActive(BrowserTab tab) => _active = tab;

  /// Removes [tab] and returns the new active tab when the removed tab was
  /// active; returns null when another tab stays active.
  BrowserTab? remove(BrowserTab tab) {
    final index = tabs.indexOf(tab);
    if (index < 0) return null;
    final wasActive = identical(tab, _active);
    tabs.removeAt(index);
    if (!wasActive) return null;
    if (tabs.isEmpty) {
      _active = null;
      return null;
    }
    _active = tabs[index.clamp(0, tabs.length - 1)];
    return _active;
  }

  String labelOf(BrowserTab tab) {
    final title = (tab.browser.title ?? '').trim();
    if (title.isNotEmpty) return title;
    final address = tab.browser.address;
    if (address.isEmpty) return i18n('browser_start_page');
    return Uri.tryParse(address)?.host ?? address;
  }
}
