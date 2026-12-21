import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_reorderable_grid_view/widgets/reorderable_builder.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/external_url.dart';
import 'package:livepool/core/platform/app_path_manager.dart';
import 'package:livepool/core/platform/platform_utils.dart';
import 'package:livepool/core/platform/system_back_bridge.dart';
import 'package:livepool/core/widgets/clipboard_paste.dart';
import 'package:livepool/features/browser/browser_controller.dart';
import 'package:livepool/features/browser/browser_credential_controller.dart';
import 'package:livepool/features/browser/browser_download_controller.dart';
import 'package:livepool/features/browser/browser_download_sheet.dart';
import 'package:livepool/features/browser/browser_find_bar.dart';
import 'package:livepool/features/browser/browser_history_controller.dart';
import 'package:livepool/features/browser/browser_history_page.dart';
import 'package:livepool/features/browser/browser_long_press_sheet.dart';
import 'package:livepool/features/browser/browser_password_page.dart';
import 'package:livepool/features/browser/browser_preferences.dart';
import 'package:livepool/features/browser/browser_settings_controller.dart';
import 'package:livepool/features/browser/browser_site_controller.dart';
import 'package:livepool/features/browser/browser_site_settings_page.dart';
import 'package:livepool/features/browser/bookmarks_page.dart';
import 'package:livepool/features/browser/icon_library_page.dart';
import 'package:livepool/features/browser/web_bookmark_controller.dart';
import 'package:share_plus/share_plus.dart';

class _InAppBrowserEngine implements BrowserEngine {
  _InAppBrowserEngine(this.webView);

  final InAppWebViewController webView;

  @override
  Future<void> load(Uri uri) => webView.loadUrl(urlRequest: URLRequest(url: WebUri(uri.toString())));

  @override
  Future<void> reload() => webView.reload();

  @override
  Future<bool> canGoBack() => webView.canGoBack();

  @override
  Future<void> goBack() => webView.goBack();

  @override
  Future<bool> canGoForward() => webView.canGoForward();

  @override
  Future<void> goForward() => webView.goForward();

  @override
  Future<String?> getTitle() => webView.getTitle();

  @override
  Future<String?> getUrl() async => (await webView.getUrl())?.toString();

  @override
  Future<void> stopLoading() => webView.stopLoading();

  @override
  Future<void> clearHistory() => webView.clearHistory();

  @override
  void dispose() => webView.dispose();
}

/// 统一用 Android Chrome 的手机 UA，站点才会返回手机版页面。
class BrowserPage extends StatefulWidget {
  const BrowserPage({super.key, this.initialAddress, this.embedded = false});

  final String? initialAddress;
  final bool embedded;

  @override
  State<BrowserPage> createState() => _BrowserPageState();
}

class _BrowserPageState extends State<BrowserPage> {
  /// 每个标签页独立持有浏览器控制器与查找控制器，切回来时页面状态还在。
  final List<_BrowserTab> _tabs = <_BrowserTab>[];
  late _BrowserTab _activeTab;
  int _tabSeq = 0;

  late BrowserController _browser;
  late final TextEditingController _addressController;
  final FocusNode _addressFocus = FocusNode();
  bool _allowPop = false;
  bool _popScheduled = false;
  bool _showingWebView = false;
  late final WebBookmarkController _bookmarks;
  late final BrowserSiteController _sites;
  late final BrowserSettingsController _settings;
  late final BrowserDownloadController _downloads;
  late final BrowserHistoryController _history;
  late final BrowserCredentialController _credentials;
  final ScrollController _startPageScroll = ScrollController();
  InAppWebViewController? _webView;

  /// 当前生效的 WebView 配置（全局默认 + 站点覆盖）。
  BrowserRuntimeConfig _runtime = resolveBrowserRuntime(null, BrowserGlobalPrefs.defaults);

  /// 页内查找：跟随当前标签页，带原生匹配计数。
  FindInteractionController get _findInteraction => _activeTab.find;
  final TextEditingController _findText = TextEditingController();
  final FocusNode _findFocus = FocusNode();
  Timer? _findDebounce;
  bool _findVisible = false;
  int _findActiveMatch = 0;
  int _findTotalMatches = 0;

  /// 长按进入编辑态：图标/标签右上角出现删除按钮，点空白处退出。
  bool _editing = false;

  /// 无痕模式：不写浏览记录与搜索历史，退出后清除 Cookie 与站点数据。
  bool _incognito = false;

  /// 搜索胶囊是否聚焦：只驱动描边与底色变化，不参与业务。
  bool _searchFocused = false;

  @override
  void initState() {
    super.initState();
    _settings = Get.isRegistered<BrowserSettingsController>()
        ? Get.find<BrowserSettingsController>()
        : Get.put(BrowserSettingsController());
    _activeTab = _createTab(initialAddress: widget.initialAddress);
    _tabs.add(_activeTab);
    _browser = _activeTab.browser;
    _showingWebView = _browser.currentUri != null && !_browser.awaitingFirstPaint;
    _bookmarks = Get.isRegistered<WebBookmarkController>()
        ? Get.find<WebBookmarkController>()
        : Get.put(WebBookmarkController());
    _sites = Get.isRegistered<BrowserSiteController>()
        ? Get.find<BrowserSiteController>()
        : Get.put(BrowserSiteController());
    _downloads = Get.isRegistered<BrowserDownloadController>()
        ? Get.find<BrowserDownloadController>()
        : Get.put(BrowserDownloadController());
    _history = Get.isRegistered<BrowserHistoryController>()
        ? Get.find<BrowserHistoryController>()
        : Get.put(BrowserHistoryController());
    _credentials = Get.isRegistered<BrowserCredentialController>()
        ? Get.find<BrowserCredentialController>()
        : Get.put(BrowserCredentialController());
    _runtime = _resolveRuntime(_browser.currentUri);
    _addressController = TextEditingController(text: _browser.address);
    _addressFocus.addListener(_onAddressFocusChanged);
    _browser.addListener(_syncAddress);
    // 站点内嵌在首页里、不占路由，系统返回（含侧滑手势）默认会直接退应用，
    // 这里注册一层处理，让返回先作用于网页历史/关闭网页。
    SystemBackBridge.addHandler(_handleSystemBack);
    if (Get.arguments is Map && (Get.arguments as Map)['showBookmarks'] == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_openBookmarks());
      });
    }
  }

  _BrowserTab _createTab({String? initialAddress}) {
    final id = 'tab-${_tabSeq++}';
    final browser = BrowserController(initialAddress: initialAddress, search: _settings.prefs.v.search);
    final find = FindInteractionController(
      onFindResultReceived: (_, activeMatch, totalMatches, _) {
        if (!mounted || !_findVisible || !identical(_activeTab.browser, browser)) return;
        setState(() {
          _findActiveMatch = activeMatch;
          _findTotalMatches = totalMatches;
        });
      },
    );
    return _BrowserTab(id: id, browser: browser, find: find);
  }

  /// 切换标签页：地址栏、标题栏和传入的配置都跟着换到新标签。
  Future<void> _activateTab(_BrowserTab tab) async {
    if (identical(tab, _activeTab)) return;
    _browser.removeListener(_syncAddress);
    setState(() {
      _activeTab = tab;
      _browser = tab.browser;
      _webView = tab.webView;
    });
    _browser.addListener(_syncAddress);
    _runtime = _resolveRuntime(_browser.currentUri);
    _syncAddress();
    await _applyRuntime(_runtime);
  }

  Future<void> _newTab({String? address}) async {
    final tab = _createTab(initialAddress: address);
    setState(() => _tabs.add(tab));
    await _activateTab(tab);
  }

  Future<void> _closeTab(_BrowserTab tab) async {
    if (_tabs.length <= 1) {
      await _closePage();
      return;
    }
    final index = _tabs.indexOf(tab);
    final wasActive = identical(tab, _activeTab);
    if (wasActive) _browser.removeListener(_syncAddress);
    setState(() => _tabs.remove(tab));
    // 等 WebView 从树上摘掉以后再销毁控制器，避免在挂载状态下释放平台视图。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      tab.browser.removeListener(_syncAddress);
      tab.browser.dispose();
      unawaited(tab.find.clearMatches().catchError((_) {}));
      tab.find.dispose();
    });
    if (!wasActive) return;
    final next = _tabs[index.clamp(0, _tabs.length - 1)];
    setState(() {
      _activeTab = next;
      _browser = next.browser;
      _webView = next.webView;
    });
    _browser.addListener(_syncAddress);
    _runtime = _resolveRuntime(_browser.currentUri);
    _syncAddress();
    await _applyRuntime(_runtime);
  }

  void _syncAddress() {
    // 新页面还没开始加载时继续盖住 WebView，否则会先露出上一轮访问的站点。
    final shouldShowWebView = _browser.currentUri != null && !_browser.awaitingFirstPaint;
    BrowserController.isShowingWebsite.value = shouldShowWebView;
    if (mounted && shouldShowWebView != _showingWebView) {
      setState(() => _showingWebView = shouldShowWebView);
    }
    if (_addressFocus.hasFocus) return;
    final value = _browser.address;
    if (_addressController.text != value) {
      _addressController.value = TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      );
    }
  }

  @override
  void dispose() {
    SystemBackBridge.removeHandler(_handleSystemBack);
    _browser.removeListener(_syncAddress);
    _addressFocus.removeListener(_onAddressFocusChanged);
    // 页面销毁（内嵌在首页里时相当于退出浏览器）也要按设置清理一次。
    final autoClear = _settings.prefs.v.autoClearOnExit;
    if (_incognito || autoClear) unawaited(_clearBrowsingData(clearHistory: autoClear));
    _browser.dispose();
    for (final tab in _tabs) {
      if (identical(tab.browser, _browser)) continue;
      tab.browser.removeListener(_syncAddress);
      tab.browser.dispose();
      unawaited(tab.find.clearMatches().catchError((_) {}));
      tab.find.dispose();
    }
    BrowserController.isShowingWebsite.value = false;
    _addressController.dispose();
    _addressFocus.dispose();
    _startPageScroll.dispose();
    _findDebounce?.cancel();
    unawaited(_findInteraction.clearMatches().catchError((_) {}));
    _findInteraction.dispose();
    _findText.dispose();
    _findFocus.dispose();
    super.dispose();
  }

  /// 搜索框聚焦状态只影响起始页搜索胶囊的外观。
  void _onAddressFocusChanged() {
    if (!mounted || _addressFocus.hasFocus == _searchFocused) return;
    setState(() => _searchFocused = _addressFocus.hasFocus);
  }

  Future<void> _submitAddress() async {
    _addressFocus.unfocus();
    final input = _addressController.text;
    final resolved = BrowserController.resolveInput(input, search: _settings.prefs.v.search);
    final uri = resolved.uri;
    await _applyRuntime(_resolveRuntime(uri), reload: false);
    await _browser.submitAddress(input);
  }

  /// 整页截图：逐屏滚动抓图，再在画布上拼成一张长图，存到下载目录。
  Future<void> _captureFullPage() async {
    final webView = _webView;
    if (webView == null) return;
    ToastUtil.show(i18n('browser_screenshot_capturing'));
    final images = <ui.Image>[];
    final offsets = <double>[];
    var restoredScroll = 0.0;
    try {
      final metrics = await _readPageMetrics(webView);
      if (metrics == null || metrics.viewport <= 0) {
        // 拿不到页面尺寸时退化成"截当前可视区域"，至少不会点了没结果。
        final bytes = await webView.takeScreenshot();
        if (bytes == null) throw StateError('takeScreenshot returned null');
        final image = await decodeImageFromList(bytes);
        images.add(image);
        offsets.add(0);
      } else {
        restoredScroll = metrics.scrollY;
        final viewport = metrics.viewport;
        // 最多拼 8 屏：长页面无限拼接会把内存和成图尺寸推到不可控。
        final pageHeight = metrics.height.clamp(viewport, viewport * 8);
        for (var y = 0.0; y < pageHeight - 0.5; y += viewport) {
          await webView.evaluateJavascript(source: 'window.scrollTo(0, ${y.round()})');
          await Future<void>.delayed(const Duration(milliseconds: 260));
          final actual = await _readScrollY(webView) ?? y;
          final bytes = await webView.takeScreenshot();
          if (bytes == null) break;
          images.add(await decodeImageFromList(bytes));
          offsets.add(actual);
          if (actual + viewport >= pageHeight - 0.5) break;
        }
      }
      if (images.isEmpty) throw StateError('empty screenshot');
      final width = images.first.width;
      final scale = metrics == null || metrics.viewport <= 0 ? 1.0 : width / metrics.viewport;
      final pageHeight = metrics?.height ?? 0;
      final height = metrics == null || metrics.viewport <= 0
          ? images.first.height
          : (pageHeight * scale).round().clamp(1, 20000);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      for (var index = 0; index < images.length; index++) {
        canvas.drawImage(images[index], Offset(0, offsets[index] * scale), Paint());
      }
      final picture = recorder.endRecording();
      final composed = await picture.toImage(width, height);
      picture.dispose();
      final data = await composed.toByteData(format: ui.ImageByteFormat.png);
      composed.dispose();
      if (data == null) throw StateError('encode failed');
      final dir = await AppPathManager().downloadDir;
      final stamp = DateTime.now();
      final name =
          'screenshot-${stamp.year}${_two(stamp.month)}${_two(stamp.day)}-'
          '${_two(stamp.hour)}${_two(stamp.minute)}${_two(stamp.second)}.png';
      final file = File('${dir.path}/$name');
      await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
      if (mounted) ToastUtil.show(i18n('browser_screenshot_saved'));
    } catch (error) {
      debugPrint('[BrowserPage] Failed to capture page: $error');
      if (mounted) ToastUtil.show(i18n('browser_screenshot_failed'));
    } finally {
      for (final image in images) {
        image.dispose();
      }
      try {
        // 截完把页面滚回用户原来看到的位置。
        await webView.evaluateJavascript(source: 'window.scrollTo(0, ${restoredScroll.round()})');
      } catch (_) {}
    }
  }

  static String _two(int value) => value.toString().padLeft(2, '0');

  Future<_PageMetrics?> _readPageMetrics(InAppWebViewController webView) async {
    final raw = await webView.evaluateJavascript(
      source: '''
(() => {
  const doc = document.documentElement || {};
  const body = document.body || {};
  return JSON.stringify({
    height: Math.max(doc.scrollHeight || 0, body.scrollHeight || 0),
    viewport: window.innerHeight || 0,
    scrollY: window.scrollY || 0
  });
})()
''',
    );
    if (raw is Map) {
      return _PageMetrics(
        height: (raw['height'] as num?)?.toDouble() ?? 0,
        viewport: (raw['viewport'] as num?)?.toDouble() ?? 0,
        scrollY: (raw['scrollY'] as num?)?.toDouble() ?? 0,
      );
    }
    if (raw is! String || raw.isEmpty) return null;
    // 有的实现会把 JSON 再包一层引号，这里两种都兼容。
    dynamic decoded = jsonDecode(raw);
    if (decoded is String) decoded = jsonDecode(decoded);
    if (decoded is! Map) return null;
    return _PageMetrics(
      height: (decoded['height'] as num?)?.toDouble() ?? 0,
      viewport: (decoded['viewport'] as num?)?.toDouble() ?? 0,
      scrollY: (decoded['scrollY'] as num?)?.toDouble() ?? 0,
    );
  }

  Future<double?> _readScrollY(InAppWebViewController webView) async {
    final raw = await webView.evaluateJavascript(source: 'window.scrollY');
    if (raw is num) return raw.toDouble();
    if (raw is String) return double.tryParse(raw);
    return null;
  }

  Future<bool> _openBookmarks({bool autoImport = false}) async {
    final selected = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => BookmarksPage(controller: _bookmarks, autoImport: autoImport),
      ),
    );
    if (selected == null || !mounted) return false;
    await _browser.submitAddress(selected);
    return true;
  }

  Future<void> _openPasswords({bool autoImport = false}) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => BrowserPasswordPage(controller: _credentials, autoImport: autoImport),
      ),
    );
  }

  Future<bool> _openHistory() async {
    final selected = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => BrowserHistoryPage(controller: _history)));
    if (selected == null || !mounted) return false;
    await _openUrl(selected);
    return true;
  }

  /// 分享当前网页：标题 + 链接交给系统分享面板，由用户选择目标应用。
  Future<void> _shareCurrentPage() async {
    final url = (await _browser.engineUrl() ?? _browser.address).trim();
    if (url.isEmpty || !mounted) return;
    // 鸿蒙没有 share_plus 的系统分享实现，退回复制链接，避免点了没反应。
    if (PlatformUtils.isOhos) {
      await _copyText(url, 'browser_link_copied');
      return;
    }
    final title = (_browser.title ?? '').trim();
    try {
      await SharePlus.instance.share(ShareParams(text: title.isEmpty ? url : '$title\n$url'));
    } catch (error) {
      debugPrint('[BrowserPage] Failed to share current page: $error');
      if (mounted) ToastUtil.show(i18n('browser_share_failed'));
    }
  }

  /// 页面加载完成后再记录，标题这时才可靠；加载失败的页面不进历史。
  Future<void> _recordHistory(String? url, [_BrowserTab? tab]) async {
    final owner = tab?.browser ?? _browser;
    if (url == null || owner.errorMessage != null || _incognito) return;
    String? title;
    try {
      title = await (tab?.webView ?? _webView)?.getTitle();
    } catch (_) {
      // 取不到标题时用站点域名兜底。
    }
    _history.record(title: title ?? owner.title, url: url);
  }

  Future<void> _toggleBookmark() async {
    final url = await _browser.engineUrl();
    if (url == null || !mounted) return;
    _bookmarks.toggle(title: _browser.title ?? url, url: url);
    setState(() {});
  }

  Future<void> _closePage() async {
    _addressFocus.unfocus();
    if (_findVisible) _closeFindBar();
    await _browser.showStartPage();
    // 无痕会话在关闭网页时结束；自动清除则是用户明确要求的退出清理。
    final autoClear = _settings.prefs.v.autoClearOnExit;
    if (_incognito || autoClear) await _clearBrowsingData(clearHistory: autoClear);
  }

  /// 无痕/自动清除共用的清理动作：Cookie、站点存储与网页缓存。
  Future<void> _clearBrowsingData({bool clearHistory = false}) async {
    try {
      await WebStorageManager.instance().deleteAllData();
    } catch (error) {
      debugPrint('[BrowserPage] Failed to clear storage: $error');
    }
    try {
      await CookieManager.instance().deleteAllCookies();
    } catch (error) {
      debugPrint('[BrowserPage] Failed to clear cookies: $error');
    }
    try {
      await InAppWebViewController.clearAllCache();
    } catch (error) {
      debugPrint('[BrowserPage] Failed to clear web cache: $error');
    }
    if (clearHistory) _history.clear();
  }

  void _toggleIncognito() {
    final next = !_incognito;
    setState(() => _incognito = next);
    // 退出无痕时立刻清一次，避免刚浏览过的登录态留在 WebView 里。
    if (!next) unawaited(_clearBrowsingData());
    ToastUtil.show(i18n(next ? 'browser_incognito_on' : 'browser_incognito_off'));
  }

  /// 根据地址解析最终的运行配置：优先匹配已保存站点的覆盖项。
  BrowserRuntimeConfig _resolveRuntime(Uri? uri) {
    final site = uri == null ? null : _sites.siteForHost(uri.host);
    return resolveBrowserRuntime(site?.prefs, _settings.prefs.v);
  }

  /// 把配置下发给当前 WebView。只有配置真的变化才调用，避免每次导航都重置。
  Future<void> _applyRuntime(BrowserRuntimeConfig next, {bool reload = false}) async {
    final changed = next != _runtime;
    _runtime = next;
    final webView = _webView;
    if (webView == null || !changed) return;
    try {
      await webView.setSettings(settings: _buildWebSettings(next));
    } catch (error) {
      debugPrint('[BrowserPage] Failed to apply runtime settings: $error');
    }
    if (reload) {
      try {
        await webView.reload();
      } catch (_) {
        // WebView 可能已随页面销毁。
      }
    }
  }

  /// ArkWeb 的 darkMode/forceDarkAccess 只在创建 Web 组件时生效，运行时切换不会刷新，
  /// 因此网页深色统一用页面级 CSS 反色实现，打开页面和切换开关都能即时生效。
  bool get _darkModeActive => switch (_runtime.theme) {
    BrowserThemeMode.alwaysOn => true,
    BrowserThemeMode.alwaysOff => false,
    BrowserThemeMode.system => Theme.of(context).brightness == Brightness.dark,
  };

  static const String _darkModeScript = r'''
(function () {
  function luminance(value) {
    var m = (value || '').match(/[\d.]+/g);
    if (!m || m.length < 3) return null;
    var alpha = m.length > 3 ? +m[3] : 1;
    if (alpha === 0) return null;
    return 0.2126 * +m[0] + 0.7152 * +m[1] + 0.0722 * +m[2];
  }
  var bodyLum = document.body ? luminance(getComputedStyle(document.body).backgroundColor) : null;
  var htmlLum = luminance(getComputedStyle(document.documentElement).backgroundColor);
  var existing = document.getElementById('pl-dark-style');
  // 页面本身已经是深色时不重复反色，避免把深色站点翻成亮色。
  if ((bodyLum !== null && bodyLum < 80) || (bodyLum === null && htmlLum !== null && htmlLum < 80)) {
    if (existing) existing.remove();
    return 'skip-dark-page';
  }
  if (!existing) {
    existing = document.createElement('style');
    existing.id = 'pl-dark-style';
    (document.head || document.documentElement).appendChild(existing);
  }
  existing.textContent = 'html{filter:invert(0.92) hue-rotate(180deg) !important;}' +
    'img,video,picture,canvas,svg,iframe{filter:invert(1) hue-rotate(180deg) !important;}';
  return 'injected';
})();
''';

  static const String _removeDarkModeScript = r'''
(function () {
  var existing = document.getElementById('pl-dark-style');
  if (existing) existing.remove();
  return 'removed';
})();
''';

  Future<void> _syncDarkModeToPage() async {
    final webView = _webView;
    if (!mounted || webView == null) return;
    try {
      await webView.evaluateJavascript(source: _darkModeActive ? _darkModeScript : _removeDarkModeScript);
    } catch (error) {
      debugPrint('[BrowserPage] dark mode script failed: $error');
    }
  }

  InAppWebViewSettings _buildWebSettings(BrowserRuntimeConfig config) {
    return InAppWebViewSettings(
      // OpenHarmony 默认 UA 不在常见站点（谷歌等）的移动端识别名单里，
      // 不指定的话会拿到桌面排版，手机上缩放错位。
      userAgent: config.userAgentString,
      javaScriptEnabled: config.javaScriptEnabled,
      useOnDownloadStart: true,
      supportMultipleWindows: true,
      javaScriptCanOpenWindowsAutomatically: true,
      useShouldOverrideUrlLoading: true,
      domStorageEnabled: true,
      databaseEnabled: true,
      thirdPartyCookiesEnabled: true,
      cacheEnabled: true,
      useWideViewPort: true,
      loadWithOverviewMode: true,
      supportZoom: true,
      builtInZoomControls: true,
      displayZoomControls: false,
      layoutMode: LayoutMode.NONE,
    );
  }

  /// 打开地址前先套用对应站点的配置；非 http(s) 链接交给系统处理。
  Future<void> _openUrl(String rawUrl) async {
    _exitEditing();
    var target = rawUrl.trim();
    // 长按取到的地址可能是相对路径，按当前页面补全，否则会被当成搜索词。
    final parsed = Uri.tryParse(target);
    if (parsed != null && !parsed.hasScheme) {
      final base = Uri.tryParse(_browser.address);
      if (base != null && base.hasScheme) target = base.resolveUri(parsed).toString();
    }
    final uri = Uri.tryParse(target);
    if (uri != null && (uri.scheme == 'mailto' || uri.scheme == 'tel')) {
      if (!await ExternalUrl.open(target) && mounted) ToastUtil.show(i18n('browser_open_link_failed'));
      return;
    }
    await _applyRuntime(_resolveRuntime(uri), reload: false);
    await _browser.submitAddress(target);
  }

  /// 系统返回（按键/侧滑手势）：浏览中先退网页历史，历史到头回到起始页；
  /// 已经在起始页时返回 false，交回系统默认逻辑（退出应用）。
  Future<bool> _handleSystemBack() async {
    if (_browser.currentUri == null) return false;
    await _handleBack();
    return true;
  }

  Future<void> _handleBack() async {
    final disposition = await _browser.requestBack();
    if (disposition == BrowserBackDisposition.closePage) {
      if (widget.embedded) {
        await _browser.showStartPage();
      } else {
        _schedulePop();
      }
    }
  }

  void _schedulePop() {
    if (!mounted || _popScheduled) return;
    _popScheduled = true;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).maybePop();
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<Object?>(
      canPop: !widget.embedded && _allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_handleBack());
      },
      child: Scaffold(
        // 起始页不用 AppBar：品牌区、搜索框和快捷入口都由页面自己画，
        // 顶部留白更干净，和极简首页的观感一致。
        appBar: !_showingWebView
            ? null
            : AppBar(
                titleSpacing: 0,
                bottom: _findVisible
                    ? PreferredSize(
                        preferredSize: const Size.fromHeight(56),
                        child: BrowserFindBar(
                          controller: _findText,
                          focusNode: _findFocus,
                          activeMatch: _findActiveMatch,
                          totalMatches: _findTotalMatches,
                          onChanged: _onFindTextChanged,
                          onPrevious: () => _findStep(forward: false),
                          onNext: () => _findStep(forward: true),
                          onClose: _closeFindBar,
                        ),
                      )
                    : null,
                leading: IconButton(
                  key: const ValueKey('browser-close'),
                  tooltip: i18n('browser_close_page'),
                  onPressed: () => unawaited(_closePage()),
                  icon: const Icon(Icons.close_rounded),
                ),
                title: _buildWebTitle(context),
                actions: _buildWebActions(context),
              ),
        // WebView 常驻，起始页盖在上面：重复创建平台视图在这台设备上会重新变白。
        // 新一轮浏览的历史清理由 BrowserController 在加载结束时处理。
        body: Stack(
          children: [
            Positioned.fill(child: _buildWebView(context)),
            if (!_showingWebView) Positioned.fill(child: _buildStartPage(context)),
          ],
        ),
      ),
    );
  }

  /// 网页标题只做展示，不响应点击（改地址统一回起始页搜索框输入）。
  Widget _buildWebTitle(BuildContext context) {
    final theme = Theme.of(context);
    final title = (_browser.title ?? '').trim();
    final address = _browser.address;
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

  List<Widget> _buildWebActions(BuildContext context) {
    final bookmarked = _bookmarks.isBookmarked(_browser.address);
    final theme = Theme.of(context);
    return [
      IconButton(
        key: const ValueKey('browser-web-back'),
        tooltip: i18n('browser_back'),
        onPressed: () => unawaited(_handleBack()),
        icon: const Icon(Icons.arrow_back_rounded),
      ),
      IconButton(
        key: const ValueKey('browser-tabs'),
        tooltip: i18n('browser_tabs'),
        onPressed: () => unawaited(_openTabsSheet()),
        icon: Badge.count(
          count: _tabs.length,
          isLabelVisible: _tabs.length > 1,
          child: const Icon(Icons.filter_none_rounded),
        ),
      ),
      IconButton(
        key: const ValueKey('browser-bookmark'),
        tooltip: i18n('browser_bookmark_toggle'),
        onPressed: () => unawaited(_toggleBookmark()),
        icon: Icon(
          bookmarked ? Icons.star_rounded : Icons.star_outline_rounded,
          color: bookmarked ? theme.colorScheme.primary : null,
        ),
      ),
      PopupMenuButton<String>(
        tooltip: i18n('browser_more'),
        constraints: anchoredMenuConstraints(context),
        onSelected: (value) {
          switch (value) {
            case 'reload':
              unawaited(_browser.isLoading ? _browser.stop() : _browser.reload());
              break;
            case 'forward':
              unawaited(_browser.goForward());
              break;
            case 'find':
              _openFindBar();
              break;
            case 'share':
              unawaited(_shareCurrentPage());
              break;
            case 'history':
              unawaited(_openHistory());
              break;
            case 'desktop':
              unawaited(_toggleDesktopMode());
              break;
            case 'dark':
              unawaited(_toggleDarkMode());
              break;
            case 'downloads':
              unawaited(showBrowserDownloadSheet(context, _downloads));
              break;
            case 'bookmarks':
              unawaited(_openBookmarks());
              break;
            case 'clearPageData':
              unawaited(_confirmAndClearCurrentPageData());
              break;
            case 'incognito':
              _toggleIncognito();
              break;
            case 'screenshot':
              // 等弹出菜单这一帧收完再开始截屏，避免在路由切换中插入 Toast。
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) unawaited(_captureFullPage());
              });
              break;
            case 'siteSettings':
              unawaited(_openSiteSettings());
              break;
          }
        },
        itemBuilder: (context) => [
          PopupMenuItem(
            value: 'siteSettings',
            child: ListTile(
              leading: const Icon(Icons.settings_outlined),
              title: Text(i18n('browser_site_settings')),
              contentPadding: EdgeInsets.zero,
            ),
          ),
          PopupMenuItem(
            value: 'reload',
            child: ListTile(
              leading: Icon(_browser.isLoading ? Icons.close_rounded : Icons.refresh_rounded),
              title: Text(i18n(_browser.isLoading ? 'browser_stop' : 'browser_refresh')),
              contentPadding: EdgeInsets.zero,
            ),
          ),
          PopupMenuItem(
            value: 'forward',
            enabled: _browser.canGoForward,
            child: ListTile(
              leading: const Icon(Icons.arrow_forward_rounded),
              title: Text(i18n('browser_forward')),
              contentPadding: EdgeInsets.zero,
            ),
          ),
          PopupMenuItem(
            value: 'find',
            child: ListTile(
              leading: const Icon(Icons.search_rounded),
              title: Text(i18n('browser_find_in_page')),
              contentPadding: EdgeInsets.zero,
            ),
          ),
          PopupMenuItem(
            value: 'share',
            child: ListTile(
              leading: const Icon(Icons.share_outlined),
              title: Text(i18n('browser_share_page')),
              contentPadding: EdgeInsets.zero,
            ),
          ),
          PopupMenuItem(
            value: 'history',
            child: ListTile(
              leading: const Icon(Icons.history_rounded),
              title: Text(i18n('browser_history')),
              contentPadding: EdgeInsets.zero,
            ),
          ),
          PopupMenuItem(
            value: 'desktop',
            child: ListTile(
              leading: const Icon(Icons.desktop_windows_outlined),
              title: Text(i18n('browser_desktop_site')),
              contentPadding: EdgeInsets.zero,
              trailing: Icon(
                _runtime.isDesktop ? Icons.check_rounded : null,
                size: 18,
                color: theme.colorScheme.primary,
              ),
            ),
          ),
          PopupMenuItem(
            value: 'dark',
            child: ListTile(
              leading: const Icon(Icons.dark_mode_outlined),
              title: Text(i18n('browser_theme_mode')),
              contentPadding: EdgeInsets.zero,
              trailing: Icon(
                _runtime.theme == BrowserThemeMode.alwaysOn ? Icons.check_rounded : null,
                size: 18,
                color: theme.colorScheme.primary,
              ),
            ),
          ),
          PopupMenuItem(
            value: 'downloads',
            child: ListTile(
              leading: const Icon(Icons.download_outlined),
              title: Text(
                _downloads.tasks.isEmpty
                    ? i18n('browser_downloads')
                    : '${i18n('browser_downloads')} (${_downloads.tasks.length})',
              ),
              contentPadding: EdgeInsets.zero,
            ),
          ),
          PopupMenuItem(
            value: 'bookmarks',
            child: ListTile(
              leading: const Icon(Icons.bookmarks_outlined),
              title: Text(i18n('browser_bookmarks')),
              contentPadding: EdgeInsets.zero,
            ),
          ),
          PopupMenuItem(
            value: 'clearPageData',
            child: ListTile(
              leading: const Icon(Icons.cleaning_services_outlined),
              title: Text(i18n('browser_clear_current_page_data')),
              contentPadding: EdgeInsets.zero,
            ),
          ),
          PopupMenuItem(
            value: 'incognito',
            child: ListTile(
              leading: Icon(_incognito ? Icons.visibility_off_rounded : Icons.visibility_off_outlined),
              title: Text(i18n('browser_incognito')),
              contentPadding: EdgeInsets.zero,
              trailing: Icon(_incognito ? Icons.check_rounded : null, size: 18, color: theme.colorScheme.primary),
            ),
          ),
          PopupMenuItem(
            value: 'screenshot',
            child: ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: Text(i18n('browser_screenshot')),
              contentPadding: EdgeInsets.zero,
            ),
          ),
        ],
      ),
    ];
  }

  /// 把快捷开关写回站点配置；当前地址没有对应站点时改全局默认值。
  bool _persistSitePrefs(BrowserSitePrefs Function(BrowserSitePrefs current) update) {
    final uri = Uri.tryParse(_browser.address);
    final site = uri == null ? null : _sites.siteForHost(uri.host);
    if (site == null) return false;
    _sites.updateSitePrefs(site, update(site.prefs));
    return true;
  }

  Future<void> _toggleDesktopMode() async {
    final next = _runtime.isDesktop ? BrowserUserAgentMode.mobile : BrowserUserAgentMode.desktop;
    if (!_persistSitePrefs((prefs) => prefs.copyWith(userAgent: next))) {
      _settings.setUserAgent(next);
    }
    // UA 变更要重新加载当前页面才会生效。
    await _applyRuntime(_runtime.copyWith(userAgent: next), reload: true);
    if (mounted) {
      ToastUtil.show(i18n(next == BrowserUserAgentMode.desktop ? 'browser_desktop_on' : 'browser_desktop_off'));
    }
  }

  Future<void> _toggleDarkMode() async {
    final next = _runtime.theme == BrowserThemeMode.alwaysOn ? BrowserThemeMode.alwaysOff : BrowserThemeMode.alwaysOn;
    if (!_persistSitePrefs((prefs) => prefs.copyWith(theme: next))) {
      _settings.setTheme(next);
    }
    await _applyRuntime(_runtime.copyWith(theme: next));
    await _syncDarkModeToPage();
    if (mounted) {
      ToastUtil.show(i18n(next == BrowserThemeMode.alwaysOn ? 'browser_dark_on' : 'browser_dark_off'));
    }
  }

  void _openFindBar() {
    if (_findVisible) {
      _findFocus.requestFocus();
      return;
    }
    setState(() => _findVisible = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _findFocus.requestFocus();
    });
  }

  void _closeFindBar() {
    _findDebounce?.cancel();
    _findFocus.unfocus();
    unawaited(_findInteraction.clearMatches().catchError((_) {}));
    if (!mounted) return;
    setState(() {
      _findVisible = false;
      _findActiveMatch = 0;
      _findTotalMatches = 0;
    });
  }

  void _onFindTextChanged(String value) {
    _findDebounce?.cancel();
    final query = value.trim();
    _findDebounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      if (query.isEmpty) {
        setState(() {
          _findActiveMatch = 0;
          _findTotalMatches = 0;
        });
        unawaited(_findInteraction.clearMatches().catchError((_) {}));
        return;
      }
      unawaited(_findInteraction.findAll(find: query).catchError((_) {}));
    });
  }

  void _findStep({required bool forward}) {
    if (_findTotalMatches == 0) {
      _onFindTextChanged(_findText.text);
      return;
    }
    unawaited(_findInteraction.findNext(forward: forward).catchError((_) {}));
  }

  Future<void> _confirmAndClearCurrentPageData() async {
    final uri = Uri.tryParse(_browser.address);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) return;
    final confirmed =
        await showModalBottomSheet<bool>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          backgroundColor: Theme.of(context).colorScheme.surface,
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
          builder: (context) => SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          i18n('browser_clear_current_page_data'),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      IconButton.filledTonal(
                        onPressed: () => Navigator.pop(context, false),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(i18n('browser_clear_current_page_data_confirm')),
                  ),
                  FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(i18n('confirm'))),
                ],
              ),
            ),
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return;
    try {
      await WebStorageManager.instance().deleteOrigin(origin: uri.origin);
      await CookieManager.instance().deleteCookies(url: WebUri(uri.toString()));
      await _browser.reload();
      if (mounted) ToastUtil.show(i18n('browser_current_page_data_cleared'));
    } catch (error) {
      debugPrint('[BrowserPage] Failed to clear current origin data: $error');
      if (mounted) ToastUtil.show(i18n('browser_current_page_data_clear_failed'));
    }
  }

  /// 长按网页元素：链接、图片、号码各给出对应操作。
  Future<void> _handleLongPress(InAppWebViewHitTestResult result) async {
    final extra = result.extra?.trim();
    if (extra == null || extra.isEmpty) return;
    final type = result.type;
    final actions = <BrowserLongPressAction>[];
    if (type == InAppWebViewHitTestResultType.SRC_ANCHOR_TYPE) {
      actions.add(
        BrowserLongPressAction(
          icon: Icons.open_in_new_rounded,
          label: i18n('browser_link_open'),
          onTap: () => unawaited(_openUrl(extra)),
        ),
      );
      actions.add(
        BrowserLongPressAction(
          icon: Icons.link_rounded,
          label: i18n('browser_link_copy'),
          onTap: () => unawaited(_copyText(extra, 'browser_link_copied')),
        ),
      );
    } else if (type == InAppWebViewHitTestResultType.IMAGE_TYPE ||
        type == InAppWebViewHitTestResultType.SRC_IMAGE_ANCHOR_TYPE) {
      actions.add(
        BrowserLongPressAction(
          icon: Icons.image_rounded,
          label: i18n('browser_image_open'),
          onTap: () => unawaited(_openUrl(extra)),
        ),
      );
      actions.add(
        BrowserLongPressAction(
          icon: Icons.link_rounded,
          label: i18n('browser_image_copy'),
          onTap: () => unawaited(_copyText(extra, 'browser_image_url_copied')),
        ),
      );
      actions.add(
        BrowserLongPressAction(
          icon: Icons.download_outlined,
          label: i18n('browser_image_download'),
          onTap: () => unawaited(_startImageDownload(extra)),
        ),
      );
    } else if (type == InAppWebViewHitTestResultType.PHONE_TYPE || type == InAppWebViewHitTestResultType.EMAIL_TYPE) {
      actions.add(
        BrowserLongPressAction(
          icon: Icons.copy_rounded,
          label: i18n('browser_text_copy'),
          onTap: () => unawaited(_copyText(extra, 'browser_text_copied')),
        ),
      );
    }
    if (actions.isEmpty || !mounted) return;
    await showBrowserLongPressSheet(context, subtitle: extra, actions: actions);
  }

  Future<void> _copyText(String text, String toastKey) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) ToastUtil.show(i18n(toastKey));
  }

  Future<void> _handleDownloadStartRequest(DownloadStartRequest request) async {
    final url = request.url.toString();
    final name = BrowserDownloadController.resolveFileName(
      suggested:
          request.suggestedFilename ??
          BrowserDownloadController.fileNameFromContentDisposition(request.contentDisposition),
      url: url,
      mimeType: request.mimeType,
    );
    if (!mounted) return;
    final confirmed = await _confirmDownload(name, request.contentLength);
    if (!confirmed || !mounted) return;
    final headers = await _downloadHeaders(url, request.userAgent);
    await _downloads.start(
      url: url,
      fileName: name,
      mimeType: request.mimeType,
      contentLength: request.contentLength,
      headers: headers,
    );
    if (mounted) ToastUtil.show(i18n('browser_download_started'));
  }

  Future<bool> _confirmDownload(String fileName, int contentLength) async {
    final size = BrowserDownloadController.formatBytes(contentLength);
    return await showModalBottomSheet<bool>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          backgroundColor: Theme.of(context).colorScheme.surface,
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
          builder: (sheetContext) => SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          i18n('browser_download_confirm_title'),
                          style: Theme.of(sheetContext).textTheme.titleMedium,
                        ),
                      ),
                      IconButton.filledTonal(
                        onPressed: () => Navigator.pop(sheetContext, false),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(fileName, maxLines: 2, overflow: TextOverflow.ellipsis),
                        if (size.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            i18n('browser_download_size', args: {'size': size}),
                            style: Theme.of(sheetContext).textTheme.bodySmall
                                ?.copyWith(color: Theme.of(sheetContext).colorScheme.onSurfaceVariant),
                          ),
                        ],
                        const SizedBox(height: 8),
                        Text(i18n('browser_download_confirm')),
                      ],
                    ),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(sheetContext, true),
                    child: Text(i18n('browser_downloads')),
                  ),
                ],
              ),
            ),
          ),
        ) ??
        false;
  }

  Future<Map<String, String>> _downloadHeaders(String url, String? userAgent) async {
    final headers = <String, String>{
      'User-Agent': (userAgent?.trim().isNotEmpty ?? false) ? userAgent!.trim() : _runtime.userAgentString,
    };
    try {
      final cookies = await CookieManager.instance().getCookies(url: WebUri(url));
      final header = cookies
          .where((cookie) => cookie.name.isNotEmpty)
          .map((cookie) => '${cookie.name}=${cookie.value}')
          .join('; ');
      if (header.isNotEmpty) headers['Cookie'] = header;
    } catch (_) {
      // 取不到 Cookie 时仍按匿名请求下载。
    }
    return headers;
  }

  Future<void> _startImageDownload(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return;
    final headers = await _downloadHeaders(url, null);
    final name = BrowserDownloadController.resolveFileName(url: url, mimeType: null);
    await _downloads.start(url: url, fileName: name, headers: headers);
    if (mounted) ToastUtil.show(i18n('browser_download_started'));
  }

  /// 单个标签页的 WebView；回调都绑定到自己标签的控制器，互不串台。
  Widget _buildTabWebView(BuildContext context, _BrowserTab tab) {
    final browser = tab.browser;
    return InAppWebView(
      key: ValueKey('webview-${tab.id}'),
      onWebViewCreated: (webView) {
        tab.webView = webView;
        if (identical(tab, _activeTab)) _webView = webView;
        unawaited(browser.attachEngine(_InAppBrowserEngine(webView)));
      },
      findInteractionController: tab.find,
      onLoadStart: (_, url) => browser.onLoadStart(url?.toString()),
      onLoadStop: (_, url) {
        unawaited(browser.onLoadStop(url?.toString()));
        if (identical(tab, _activeTab)) unawaited(_syncDarkModeToPage());
        unawaited(_recordHistory(url?.toString(), tab));
      },
      onProgressChanged: (_, progress) => browser.onProgressChanged(progress),
      onUpdateVisitedHistory: (_, url, _) => browser.onUrlChanged(url?.toString()),
      onTitleChanged: (_, title) => browser.setTitle(title),
      onReceivedError: (_, request, _) {
        if (request.isForMainFrame == true) browser.onLoadFailed();
      },
      onReceivedHttpError: (_, request, response) {
        if (request.isForMainFrame == true && (response.statusCode ?? 0) >= 400) {
          browser.onLoadFailed();
        }
      },
      // 网页里的 target=_blank / window.open 新开一个标签页，不覆盖当前页面。
      onCreateWindow: (_, action) async {
        final target = action.request.url?.toString();
        if (target != null && target.isNotEmpty) await _newTab(address: target);
        return false;
      },
      onLongPressHitTestResult: (_, result) => unawaited(_handleLongPress(result)),
      onDownloadStartRequest: (_, request) => unawaited(_handleDownloadStartRequest(request)),
      shouldOverrideUrlLoading: (_, action) async {
        final target = action.request.url?.toString();
        return await browser.allowsNavigation(target) ? NavigationActionPolicy.ALLOW : NavigationActionPolicy.CANCEL;
      },
      initialSettings: _buildWebSettings(_runtime),
    );
  }

  /// 所有标签页的标签管理面板：切换、关闭、新建。
  Future<void> _openTabsSheet() async {
    final theme = Theme.of(context);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: theme.colorScheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.7),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          i18n('browser_tabs'),
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text(
                        '${_tabs.length}',
                        style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filledTonal(
                        onPressed: () => Navigator.of(sheetContext).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.only(bottom: 8),
                      itemCount: _tabs.length + 1,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, index) {
                        if (index == _tabs.length) {
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            leading: Icon(Icons.add_rounded, color: theme.colorScheme.primary),
                            title: Text(i18n('browser_new_tab')),
                            onTap: () {
                              Navigator.of(sheetContext).pop();
                              unawaited(_newTab());
                            },
                          );
                        }
                        final tab = _tabs[index];
                        final active = identical(tab, _activeTab);
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          tileColor: active
                              ? theme.colorScheme.primary.withValues(alpha: 0.10)
                              : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
                          title: Text(
                            _tabLabel(tab),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                            ),
                          ),
                          subtitle: Text(
                            tab.browser.address.isEmpty ? i18n('browser_start_page') : tab.browser.address,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                          trailing: IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: i18n('browser_close_tab'),
                            onPressed: () {
                              unawaited(_closeTab(tab));
                              setSheetState(() {});
                            },
                            icon: const Icon(Icons.close_rounded, size: 18),
                          ),
                          onTap: () {
                            Navigator.of(sheetContext).pop();
                            unawaited(_activateTab(tab));
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _tabLabel(_BrowserTab tab) {
    final title = (tab.browser.title ?? '').trim();
    if (title.isNotEmpty) return title;
    final address = tab.browser.address;
    if (address.isEmpty) return i18n('browser_start_page');
    return Uri.tryParse(address)?.host ?? address;
  }

  Widget _buildWebView(BuildContext context) {
    return Stack(
      children: [
        // 每个标签页各自保留一个 WebView：切回来不用重新加载，滚动位置也还在。
        IndexedStack(
          index: _tabs.indexOf(_activeTab).clamp(0, _tabs.length - 1),
          children: [
            for (final tab in _tabs) KeyedSubtree(key: ValueKey(tab.id), child: _buildTabWebView(context, tab)),
          ],
        ),
        ListenableBuilder(
          listenable: _browser,
          builder: (context, _) {
            if (!_browser.isLoading || _browser.progress >= 100) return const SizedBox.shrink();
            return Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(
                value: _browser.progress > 0 ? _browser.progress / 100 : null,
                minHeight: 2,
              ),
            );
          },
        ),
        ListenableBuilder(
          listenable: _browser,
          builder: (context, _) {
            final error = _browser.errorMessage;
            if (error == null) return const SizedBox.shrink();
            return Positioned.fill(
              child: ColoredBox(
                color: Theme.of(context).colorScheme.surface,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.wifi_off_rounded, size: 44, color: Theme.of(context).colorScheme.error),
                        const SizedBox(height: 12),
                        Text(i18n(error), textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: () => unawaited(_browser.reload()),
                          icon: const Icon(Icons.refresh_rounded),
                          label: Text(i18n('browser_refresh')),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildStartPage(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        // 鸿蒙弹出键盘时是压缩窗口高度而不是改 viewInsets，用可用高度判断更可靠。
        final compact = constraints.maxHeight < 720;
        // 点空白处收起长按出现的删除按钮；子项自己的点击优先，不受影响。
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: _editing ? _exitEditing : null,
          child: ColoredBox(
            // 起始页下面是常驻的 WebView，必须用不透明底色整块盖住。
            color: theme.colorScheme.surface,
            child: SafeArea(
              bottom: false,
              child: Column(
                children: [
                  // 浏览器工具统一收进右上角胶囊，底部只留应用自己的导航。
                  _buildTopCapsule(context),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, inner) => SingleChildScrollView(
                        // 起始页和首页各列表同时挂在同一个 PageStorage 桶里，不单独标记的话
                        // 会把别的页面滚动位置恢复到这里的短列表上，表现为内容被顶到底部且不回弹。
                        key: const PageStorageKey<String>('browser-start-page'),
                        controller: _startPageScroll,
                        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                        child: ConstrainedBox(
                          // 内容整体在剩余空间里垂直居中，避免底部留一大片空白。
                          constraints: BoxConstraints(minHeight: inner.maxHeight - 16),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _buildSearchPill(context),
                              if (_incognito) ...[const SizedBox(height: 12), _buildIncognitoBar(context)],
                              if (!compact) ...[const SizedBox(height: 30), _buildSiteGrid(context)],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// 首页右上角按钮组：标签页（带数量角标）+ 设置。
  /// 不带任何底色/描边，图标颜色统一用主题的次要前景色；
  /// 点击设置直接进入站点设置页，长按设置可打开原来的菜单（书签/历史/下载/无痕）。
  Widget _buildTopCapsule(BuildContext context) {
    final theme = Theme.of(context);
    final Color iconColor = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 8, 0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          _topBarAction(
            key: const ValueKey('browser-tabs-entry'),
            tooltip: i18n('browser_tabs'),
            onTap: () => unawaited(_openTabsSheet()),
            child: Badge.count(
              count: _tabs.length,
              isLabelVisible: _tabs.length > 1,
              child: Icon(Icons.filter_none_rounded, size: 19, color: iconColor),
            ),
          ),
          _topBarAction(
            key: const ValueKey('browser-menu-entry'),
            tooltip: i18n('browser_site_settings'),
            onTap: () => unawaited(_openSiteSettings()),
            onLongPress: () => unawaited(_openHomeMenu()),
            child: Icon(Icons.settings_outlined, size: 20, color: iconColor),
          ),
        ],
      ),
    );
  }

  /// 右上角无色块图标按钮：点击/长按都由同一个 InkWell 处理，长按才不会被吞掉。
  Widget _topBarAction({
    required Key key,
    required String tooltip,
    required VoidCallback onTap,
    required Widget child,
    VoidCallback? onLongPress,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        key: key,
        onTap: onTap,
        onLongPress: onLongPress,
        radius: 22,
        child: Padding(padding: const EdgeInsets.all(10), child: child),
      ),
    );
  }

  /// 首页菜单：收藏、历史、下载、无痕和设置都收在这里，保持首页只有图标宫格。
  Future<void> _openHomeMenu() async {
    final theme = Theme.of(context);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: theme.colorScheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
      builder: (sheetContext) {
        void close() => Navigator.of(sheetContext).pop();
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Icon(Icons.star_outline_rounded),
                  title: Text(i18n('browser_bookmarks')),
                  onTap: () {
                    close();
                    unawaited(_openBookmarks());
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.history_rounded),
                  title: Text(i18n('browser_history')),
                  onTap: () {
                    close();
                    unawaited(_openHistory());
                  },
                ),
                Obx(
                  () => ListTile(
                    leading: const Icon(Icons.download_rounded),
                    title: Text(i18n('browser_downloads')),
                    trailing: Badge.count(count: _downloads.activeCount, isLabelVisible: _downloads.activeCount > 0),
                    onTap: () {
                      close();
                      unawaited(showBrowserDownloadSheet(context, _downloads));
                    },
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: Icon(_incognito ? Icons.visibility_off_rounded : Icons.visibility_off_outlined),
                  title: Text(i18n('browser_incognito')),
                  subtitle: Text(i18n('browser_incognito_hint')),
                  value: _incognito,
                  onChanged: (value) {
                    close();
                    _toggleIncognito();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.tune_rounded),
                  title: Text(i18n('browser_site_settings')),
                  onTap: () {
                    close();
                    unawaited(_openSiteSettings());
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 搜索框右侧的相机位：鸿蒙下没有扫码能力，这里提供剪贴板粘贴。
  Future<void> _pasteAddress() async {
    await pasteFromClipboard(_addressController);
    if (mounted) _addressFocus.requestFocus();
  }

  /// 起始页的无痕提示：只在开启时出现，提示不记录、关闭即清数据。
  Widget _buildIncognitoBar(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      key: const ValueKey('browser-incognito'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(Icons.visibility_off_rounded, size: 16, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${i18n('browser_incognito')} · ${i18n('browser_incognito_hint')}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.t12.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          GestureDetector(
            onTap: _toggleIncognito,
            child: Text(
              i18n('browser_incognito_exit'),
              style: AppTextStyles.t12.copyWith(color: theme.colorScheme.primary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSiteGrid(BuildContext context) {
    return Obx(() {
      // 先在这里读取可观察量，LayoutBuilder 的回调晚于 Obx 的依赖收集，
      // 在里面读 Rx 会触发 "improper use of a GetX" 报错。
      final sites = _sites.ordered;
      final preferredColumns = _sites.columns.value;
      final iconSize = _sites.iconSize.value;
      final tiles = [
        for (final site in sites)
          _siteTile(
            context,
            site.pinned ? Icons.push_pin : Icons.language,
            site.name,
            () => _openSite(site),
            iconSize,
            site.url,
            site.iconUrl,
            ValueKey('site-${site.url}'),
            _editing ? () => _sites.remove(site) : null,
          ),
      ];
      // 长按进入编辑态（右上角出现删除按钮），同时可拖动排序。
      return ReorderableBuilder<BrowserSite>(
        // 关掉拖动时默认的大范围阴影，长按后按钮样式保持不变。
        dragChildBoxDecoration: const BoxDecoration(),
        onDragStarted: (_) => _enterEditing(),
        onReorder: (reorder) => _onSiteReorder(reorder(sites)),
        builder: (children) => LayoutBuilder(
          builder: (context, constraints) {
            final columns = _effectiveColumns(constraints.maxWidth, preferredColumns);
            return GridView.builder(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: children.length + 4,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisExtent: iconSize + 46,
                mainAxisSpacing: 20,
              ),
              itemBuilder: (context, index) {
                if (index == children.length) {
                  return _siteTile(
                    context,
                    Icons.add_rounded,
                    i18n('browser_add_site'),
                    () => _showSiteDialog(),
                    iconSize,
                  );
                }
                if (index > children.length) {
                  // 站点后面的三个快捷入口，把宫格补成完整两行，也让收藏/下载/历史一步可达。
                  final actions = [
                    (Icons.star_border_rounded, i18n('browser_bookmarks'), () => unawaited(_openBookmarks())),
                    (
                      Icons.download_outlined,
                      i18n('browser_downloads'),
                      () => unawaited(showBrowserDownloadSheet(context, _downloads)),
                    ),
                    (Icons.history_rounded, i18n('browser_history'), () => unawaited(_openHistory())),
                  ];
                  final action = actions[index - children.length - 1];
                  return _siteTile(context, action.$1, action.$2, action.$3, iconSize);
                }
                return children[index];
              },
            );
          },
        ),
        children: tiles,
      );
    });
  }

  /// 搜索框：白底 + 深色细描边 + 右侧相机位，对应奇妙浏览器首页的搜索框。
  Widget _buildSearchPill(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      height: 54,
      padding: const EdgeInsets.only(left: 20, right: 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(27),
        border: Border.all(
          color: _searchFocused
              ? theme.colorScheme.primary
              : (dark ? Colors.white.withValues(alpha: 0.85) : const Color(0xFF1C1C1E)),
          width: 1.4,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('browser-address-field'),
              controller: _addressController,
              focusNode: _addressFocus,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.go,
              autocorrect: false,
              enableSuggestions: false,
              maxLines: 1,
              style: theme.textTheme.bodyLarge?.copyWith(fontSize: 15),
              decoration: InputDecoration(
                hintText: i18n('browser_search_placeholder'),
                hintStyle: theme.textTheme.bodyLarge?.copyWith(
                  fontSize: 15,
                  color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.75),
                ),
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
              onSubmitted: (_) => unawaited(_submitAddress()),
              // 手机上点输入框以外的地方默认不会收起键盘，这里补上。
              onTapOutside: (_) {
                if (_addressFocus.hasFocus) _addressFocus.unfocus();
              },
            ),
          ),
          IconButton(
            key: const ValueKey('browser-address-camera'),
            tooltip: i18n('paste'),
            visualDensity: VisualDensity.compact,
            onPressed: () => unawaited(_pasteAddress()),
            icon: Icon(Icons.photo_camera_outlined, size: 23, color: theme.colorScheme.onSurface),
          ),
        ],
      ),
    );
  }

  void _enterEditing() {
    if (_editing) return;
    setState(() => _editing = true);
  }

  void _exitEditing() {
    if (!_editing) return;
    setState(() => _editing = false);
  }

  void _openSite(BrowserSite site) {
    _exitEditing();
    unawaited(_openWithPrefs(site.url, site.prefs));
  }

  Future<void> _openWithPrefs(String url, BrowserSitePrefs prefs) async {
    await _applyRuntime(resolveBrowserRuntime(prefs, _settings.prefs.v), reload: false);
    await _browser.submitAddress(url);
  }

  void _onSiteReorder(List<BrowserSite> next) => _sites.applyOrder(next);

  int _effectiveColumns(double width, int preferred) {
    final maxByWidth = (width / 64).floor().clamp(2, 6);
    return preferred.clamp(2, 6) < maxByWidth ? preferred.clamp(2, 6) : maxByWidth;
  }

  Widget _siteTile(
    BuildContext context,
    IconData icon,
    String title,
    VoidCallback onTap,
    double iconSize, [
    String? siteUrl,
    String iconUrl = '',
    Key? key,
    VoidCallback? onDelete,
  ]) {
    final theme = Theme.of(context);
    // 圆形浅灰底 + 居中品牌图标，和奇妙浏览器的图标宫格保持一致。
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: iconSize,
            height: iconSize,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: iconSize,
                  height: iconSize,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
                    shape: BoxShape.circle,
                  ),
                  child: siteUrl == null
                      ? Icon(icon, size: iconSize * 0.42, color: theme.colorScheme.onSurfaceVariant)
                      : Padding(
                          padding: EdgeInsets.all(iconSize * 0.25),
                          child: Image.network(
                            iconUrl.isNotEmpty ? iconUrl : 'https://${Uri.tryParse(siteUrl)?.host ?? ''}/favicon.ico',
                            fit: BoxFit.contain,
                            errorBuilder: (_, _, _) => Center(
                              child: Text(
                                title.isEmpty ? '?' : title.characters.first.toUpperCase(),
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                ),
                if (onDelete != null) Positioned(top: -6, right: -6, child: _deleteBadge(onDelete)),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(fontSize: 12, color: theme.colorScheme.onSurface),
          ),
        ],
      ),
    );
  }

  /// 长按后出现在图标/标签右上角的删除按钮。
  Widget _deleteBadge(VoidCallback onDelete) {
    final theme = Theme.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onDelete,
      child: Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          color: theme.colorScheme.error,
          shape: BoxShape.circle,
          border: Border.all(color: theme.colorScheme.surface, width: 1.5),
        ),
        child: Icon(Icons.close_rounded, size: 14, color: theme.colorScheme.onError),
      ),
    );
  }

  /// 站点页右上角的统一设置入口：全局默认、网站管理、收藏、历史、下载和站点数据都收在这里。
  Future<void> _openSiteSettings() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => BrowserSiteSettingsPage(
          settings: _settings,
          onThemeChanged: (value) => unawaited(_setGlobalTheme(value)),
          onUserAgentChanged: (value) => unawaited(_setGlobalUserAgent(value)),
          onPickSearchEngine: (engine) => unawaited(_handleSearchEngine(engine)),
          onManageSites: () => unawaited(_manageSites()),
          onAddSite: () => unawaited(_showSiteDialog()),
          onLayout: () => unawaited(_showLayoutDialog()),
          onBookmarks: () => _openBookmarks(),
          onHistory: _openHistory,
          onDownloads: () => unawaited(showBrowserDownloadSheet(context, _downloads)),
          onImportBookmarks: () => unawaited(_openBookmarks(autoImport: true)),
          onImportPasswords: () => unawaited(_openPasswords(autoImport: true)),
          onClearAllData: () => unawaited(_confirmAndClearAllSiteData()),
          onAutoClearChanged: _settings.setAutoClearOnExit,
        ),
      ),
    );
    // 设置页里改过搜索引擎后，回到页面立即生效。
    _browser.searchConfig = _settings.prefs.v.search;
  }

  Future<void> _setGlobalTheme(BrowserThemeMode value) async {
    _settings.setTheme(value);
    await _applyRuntime(_resolveRuntime(Uri.tryParse(_browser.address)));
    await _syncDarkModeToPage();
  }

  Future<void> _setGlobalUserAgent(BrowserUserAgentMode value) async {
    _settings.setUserAgent(value);
    // UA 只在页面重新加载时生效，停留在起始页时不需要重载。
    await _applyRuntime(_resolveRuntime(Uri.tryParse(_browser.address)), reload: _browser.currentUri != null);
  }

  /// 切换搜索引擎后立即下发，下一次输入搜索词就按新引擎走。
  /// 入口是设置页里锚定的紧凑菜单；选自定义则接着去填地址。
  Future<void> _handleSearchEngine(BrowserSearchEngine choice) async {
    if (choice == BrowserSearchEngine.custom) {
      await _editSearchTemplate();
      return;
    }
    if (!mounted) return;
    _setSearchEngine(choice);
  }

  /// 选中内置引擎后立即生效，下一次输入搜索词就按新引擎走。
  void _setSearchEngine(BrowserSearchEngine value) {
    _settings.setSearchEngine(value);
    _browser.searchConfig = _settings.prefs.v.search;
  }

  Future<void> _editSearchTemplate() async {
    final submitted = await showDialog<String>(
      context: context,
      builder: (_) => _SearchTemplateDialog(initialValue: _settings.prefs.v.search.customTemplate),
    );
    if (submitted == null || !mounted) return;
    final template = submitted.trim();
    if (!BrowserSearchConfig(engine: BrowserSearchEngine.custom, customTemplate: template).isUsable) {
      ToastUtil.show(i18n('browser_search_template_invalid'));
      return;
    }
    // 地址可用即视为用户要用自定义搜索，保存后直接切过去。
    _settings.setSearchTemplate(template);
    _settings.setSearchEngine(BrowserSearchEngine.custom);
    _browser.searchConfig = _settings.prefs.v.search;
    ToastUtil.show(i18n('browser_search_saved'));
  }

  Future<void> _confirmAndClearAllSiteData() async {
    final confirmed =
        await showModalBottomSheet<bool>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          backgroundColor: Theme.of(context).colorScheme.surface,
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
          builder: (sheetContext) => SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          i18n('browser_clear_all_site_data'),
                          style: Theme.of(sheetContext).textTheme.titleMedium,
                        ),
                      ),
                      IconButton.filledTonal(
                        onPressed: () => Navigator.pop(sheetContext, false),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(i18n('browser_clear_all_site_data_confirm')),
                  ),
                  FilledButton(onPressed: () => Navigator.pop(sheetContext, true), child: Text(i18n('confirm'))),
                ],
              ),
            ),
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return;
    try {
      await CookieManager.instance().deleteAllCookies();
      await WebStorageManager.instance().deleteAllData();
      if (_browser.currentUri != null) await _browser.reload();
      if (mounted) ToastUtil.show(i18n('browser_all_site_data_cleared'));
    } catch (error) {
      debugPrint('[BrowserPage] Failed to clear all site data: $error');
      if (mounted) ToastUtil.show(i18n('browser_all_site_data_clear_failed'));
    }
  }

  Future<void> _showSiteDialog([BrowserSite? site]) async {
    final result = await showModalBottomSheet<BrowserSite>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
      clipBehavior: Clip.antiAlias,
      builder: (_) => _SiteEditorDialog(site: site),
    );
    if (result != null) {
      _sites.saveSite(
        name: result.name,
        url: result.url,
        iconUrl: result.iconUrl,
        oldUrl: site?.url,
        prefs: result.prefs,
      );
    }
  }

  Future<void> _manageSites() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
      clipBehavior: Clip.antiAlias,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.72),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(i18n('browser_manage_sites')),
                trailing: Wrap(
                  children: [
                    IconButton(
                      tooltip: i18n('browser_icon_library'),
                      icon: const Icon(Icons.grid_view_rounded),
                      onPressed: _openIconLibrary,
                    ),
                    IconButton(icon: const Icon(Icons.tune), onPressed: _showLayoutDialog),
                    IconButton(icon: const Icon(Icons.add), onPressed: _showSiteDialog),
                  ],
                ),
              ),
              Expanded(
                child: AnimatedBuilder(
                  animation: _sites.sites,
                  builder: (context, _) {
                    final sites = _sites.ordered;
                    return ReorderableListView.builder(
                      padding: const EdgeInsets.only(bottom: 12),
                      buildDefaultDragHandles: false,
                      itemCount: sites.length,
                      onReorderItem: _sites.moveSite,
                      itemBuilder: (context, index) {
                        final site = sites[index];
                        return ListTile(
                          key: ValueKey(site.url),
                          leading: _siteLeadingIcon(context, site),
                          title: Text(site.name),
                          subtitle: Text(site.url),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: i18n(site.pinned ? 'browser_unpin' : 'browser_pin_to_top'),
                                icon: Icon(site.pinned ? Icons.push_pin : Icons.push_pin_outlined),
                                onPressed: () => _sites.togglePinned(site),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: i18n('edit'),
                                icon: const Icon(Icons.edit_outlined),
                                onPressed: () => _showSiteDialog(site),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: i18n('delete'),
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => _sites.remove(site),
                              ),
                              ReorderableDragStartListener(
                                index: index,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                  child: Icon(
                                    Icons.drag_handle_rounded,
                                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openIconLibrary() =>
      unawaited(Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => const IconLibraryPage())));

  Widget _siteLeadingIcon(BuildContext context, BrowserSite site) {
    final theme = Theme.of(context);
    final fallback = Icon(Icons.language, color: theme.colorScheme.onSurfaceVariant);
    final host = Uri.tryParse(site.url)?.host ?? '';
    final iconUrl = site.iconUrl.isNotEmpty ? site.iconUrl : (host.isEmpty ? '' : 'https://$host/favicon.ico');
    if (iconUrl.isEmpty) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.network(iconUrl, width: 32, height: 32, fit: BoxFit.cover, errorBuilder: (_, _, _) => fallback),
    );
  }

  Future<void> _showLayoutDialog() async {
    var columns = _sites.columns.value;
    var iconSize = _sites.iconSize.value;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(i18n('browser_layout_settings'), style: Theme.of(context).textTheme.titleMedium),
                    ),
                    IconButton.filledTonal(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Text(i18n('browser_columns')),
                    const Spacer(),
                    DropdownButton<int>(
                      value: columns,
                      items: [
                        2,
                        3,
                        4,
                        5,
                        6,
                      ].map((value) => DropdownMenuItem(value: value, child: Text('$value'))).toList(),
                      onChanged: (value) {
                        if (value != null) setDialogState(() => columns = value);
                      },
                    ),
                  ],
                ),
                Row(
                  children: [
                    Text(i18n('browser_icon_size')),
                    Expanded(
                      child: Slider(
                        value: iconSize,
                        min: 40,
                        max: 88,
                        divisions: 12,
                        onChanged: (value) => setDialogState(() => iconSize = value),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted) return;
    _sites.setGrid(columns: columns, iconSize: iconSize);
  }
}

/// 站点编辑弹窗。控制器由本组件自己持有并在 dispose 中释放，
/// 避免弹窗退场动画期间还引用已释放的 TextEditingController。
class _SiteEditorDialog extends StatefulWidget {
  const _SiteEditorDialog({this.site});

  final BrowserSite? site;

  @override
  State<_SiteEditorDialog> createState() => _SiteEditorDialogState();
}

class _SiteEditorDialogState extends State<_SiteEditorDialog> {
  late final TextEditingController _name = TextEditingController(text: widget.site?.name ?? '');
  late final TextEditingController _address = TextEditingController(text: widget.site?.url ?? '');
  late final TextEditingController _icon = TextEditingController(text: widget.site?.iconUrl ?? '');
  late BrowserUserAgentMode? _userAgent = widget.site?.prefs.userAgent;
  late BrowserThemeMode? _theme = widget.site?.prefs.theme;
  late bool _javaScriptEnabled = widget.site?.prefs.javaScriptEnabled ?? true;

  bool get _valid => _name.text.trim().isNotEmpty && BrowserControllerAddress.parse(_address.text) != null;

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    _icon.dispose();
    super.dispose();
  }

  void _submit() {
    final url = BrowserControllerAddress.parse(_address.text);
    if (url == null || _name.text.trim().isEmpty) return;
    Navigator.pop(
      context,
      BrowserSite(
        name: _name.text.trim(),
        url: url,
        iconUrl: _icon.text.trim(),
        prefs: widget.site == null
            ? BrowserSitePrefs.defaults
            : BrowserSitePrefs(userAgent: _userAgent, theme: _theme, javaScriptEnabled: _javaScriptEnabled),
      ),
    );
  }

  Future<void> _pickIconFromLibrary() async {
    final url = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => const IconLibraryPage(selecting: true)));
    if (url == null || !mounted) return;
    setState(() => _icon.text = url);
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    String? hint,
    TextInputType? keyboardType,
    ValueChanged<String>? onChanged,
  }) {
    final theme = Theme.of(context);
    final border = OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none);
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      autocorrect: false,
      enableSuggestions: false,
      onChanged: onChanged,
      style: theme.textTheme.bodyMedium,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        filled: true,
        fillColor: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(borderSide: BorderSide(color: theme.colorScheme.primary, width: 1.4)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        isDense: true,
        suffixIcon: pasteButton(controller, onChanged: onChanged),
      ),
    );
  }

  Widget _prefsDropdown<T>({
    required String label,
    required T value,
    required Map<T, String> items,
    required ValueChanged<T?> onChanged,
  }) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
          DropdownButton<T>(
            value: value,
            underline: const SizedBox.shrink(),
            borderRadius: BorderRadius.circular(12),
            items: items.entries
                .map((entry) => DropdownMenuItem<T>(value: entry.key, child: Text(entry.value)))
                .toList(),
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      i18n(widget.site == null ? 'browser_add_site' : 'browser_edit_site'),
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  IconButton.filledTonal(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _field(controller: _name, label: i18n('browser_site_name'), onChanged: (_) => setState(() {})),
              const SizedBox(height: 12),
              _field(
                controller: _address,
                label: i18n('browser_url_label'),
                hint: 'https://',
                keyboardType: TextInputType.url,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              _field(
                controller: _icon,
                label: i18n('browser_custom_icon_url'),
                hint: 'https://',
                keyboardType: TextInputType.url,
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => unawaited(_pickIconFromLibrary()),
                  icon: const Icon(Icons.grid_view_rounded, size: 18),
                  label: Text(i18n('browser_choose_from_library')),
                ),
              ),
              const SizedBox(height: 8),
              // 新增网站时不需要站点级覆盖，统一沿用全局设置；编辑已有站点才显示。
              if (widget.site != null) ...[
                Container(
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    children: [
                      _prefsDropdown<BrowserUserAgentMode?>(
                        label: i18n('browser_site_user_agent'),
                        value: _userAgent,
                        items: {
                          null: i18n('browser_theme_follow_global'),
                          BrowserUserAgentMode.mobile: i18n('browser_ua_mobile'),
                          BrowserUserAgentMode.desktop: i18n('browser_ua_desktop'),
                        },
                        onChanged: (value) => setState(() => _userAgent = value),
                      ),
                      const Divider(height: 1),
                      _prefsDropdown<BrowserThemeMode?>(
                        label: i18n('browser_site_theme'),
                        value: _theme,
                        items: {
                          null: i18n('browser_theme_follow_global'),
                          BrowserThemeMode.alwaysOn: i18n('browser_theme_on'),
                          BrowserThemeMode.alwaysOff: i18n('browser_theme_off'),
                        },
                        onChanged: (value) => setState(() => _theme = value),
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                        title: Text(i18n('browser_site_javascript'), style: theme.textTheme.bodyMedium),
                        value: _javaScriptEnabled,
                        onChanged: (value) => setState(() => _javaScriptEnabled = value),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              FilledButton(
                onPressed: _valid ? _submit : null,
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                child: Text(i18n('save')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 整页截图需要的页面尺寸信息（单位都是 CSS 像素）。
class _PageMetrics {
  const _PageMetrics({required this.height, required this.viewport, required this.scrollY});

  final double height;
  final double viewport;
  final double scrollY;
}

/// 一个标签页：各自持有浏览器控制器、查找控制器和创建后的 WebView。
class _BrowserTab {
  _BrowserTab({required this.id, required this.browser, required this.find});

  final String id;
  final BrowserController browser;
  final FindInteractionController find;
  InAppWebViewController? webView;
}

/// 自定义搜索地址弹窗：输入框控制器跟随弹窗自身生命周期创建与释放，
/// 避免弹窗退场动画还没走完就 dispose 控制器导致框架断言。
class _SearchTemplateDialog extends StatefulWidget {
  const _SearchTemplateDialog({required this.initialValue});

  final String initialValue;

  @override
  State<_SearchTemplateDialog> createState() => _SearchTemplateDialogState();
}

class _SearchTemplateDialogState extends State<_SearchTemplateDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initialValue);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(i18n('browser_search_template')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _controller,
            autofocus: true,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(hintText: 'https://example.com/search?q=%s'),
          ),
          const SizedBox(height: 10),
          Text(
            i18n('browser_search_template_hint'),
            style: AppTextStyles.t12.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(i18n('cancel'))),
        TextButton(onPressed: () => Navigator.of(context).pop(_controller.text), child: Text(i18n('confirm'))),
      ],
    );
  }
}
