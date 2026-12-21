import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:livepool/features/browser/browser_preferences.dart';
import 'package:livepool/get/get.dart';

abstract interface class BrowserEngine {
  Future<void> load(Uri uri);

  Future<void> reload();

  Future<bool> canGoBack();

  Future<void> goBack();

  Future<bool> canGoForward();

  Future<void> goForward();

  Future<String?> getTitle();

  Future<String?> getUrl();

  Future<void> stopLoading();

  Future<void> clearHistory();

  void dispose();
}

enum BrowserBackDisposition { stayOnPage, closePage }

/// 地址栏输入解析结果。
class BrowserAddressInput {
  const BrowserAddressInput({this.uri, this.query});

  /// 可直接加载的地址；为空表示输入无效。
  final Uri? uri;

  /// 非空表示这次输入按搜索词处理，用于记录首页搜索历史。
  final String? query;

  bool get isSearch => query != null;
}

class BrowserController extends ChangeNotifier {
  static final RxBool isShowingWebsite = false.obs;

  BrowserController({String? initialAddress, BrowserSearchConfig search = BrowserSearchConfig.defaults})
    : _searchConfig = search {
    final initial = initialAddress == null ? null : normalizeAddress(initialAddress, search: search);
    if (initialAddress != null && initial != null) {
      address = initial.toString();
      currentUri = initial;
    }
  }

  BrowserSearchConfig _searchConfig;

  /// 搜索引擎设置变化后由页面下发，下一次输入搜索词时立即生效。
  set searchConfig(BrowserSearchConfig value) => _searchConfig = value;

  BrowserEngine? _engine;
  bool _disposed = false;

  String address = '';
  String? title;
  String? errorMessage;
  Uri? currentUri;
  int progress = 0;
  bool isLoading = false;
  bool canGoBack = false;
  bool canGoForward = false;

  /// 从起始页发起的新一轮浏览，加载结束后清空 WebView 历史，
  /// 避免返回键退回到上一轮访问过的站点。
  bool _resetHistoryOnLoadStop = false;

  /// 从起始页发起、但 WebView 还没开始渲染新页面时为 true。
  /// 期间继续盖着起始页，避免先闪一下上一轮访问的站点。
  bool awaitingFirstPaint = false;

  static Uri? normalizeAddress(String input, {BrowserSearchConfig search = BrowserSearchConfig.defaults}) =>
      resolveInput(input, search: search).uri;

  /// 地址栏输入解析结果：[query] 非空表示这次输入被当成搜索词。
  static BrowserAddressInput resolveInput(
    String input, {
    BrowserSearchConfig search = BrowserSearchConfig.defaults,
  }) {
    final value = input.trim();
    if (value.isEmpty) return const BrowserAddressInput();

    final parsed = Uri.tryParse(value);
    if (parsed != null && (parsed.scheme == 'http' || parsed.scheme == 'https')) {
      if (parsed.host.isEmpty || parsed.userInfo.isNotEmpty) return const BrowserAddressInput();
      return BrowserAddressInput(uri: parsed);
    }

    // Explicit non-web schemes (javascript:, file:, data:, etc.) are never
    // loaded. A value without a scheme is treated as a host or a search query.
    if (RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:').hasMatch(value) && !value.startsWith('[')) {
      final schemeLikeHost =
          !value.contains(' ') &&
          (value.startsWith('localhost') || value.startsWith('127.0.0.1') || value.contains('.'));
      if (!schemeLikeHost) return BrowserAddressInput(uri: _search(value, search), query: value);
    }

    if (value.contains(RegExp(r'\s'))) return BrowserAddressInput(uri: _search(value, search), query: value);
    final candidate = Uri.tryParse('https://$value');
    if (candidate != null &&
        candidate.host.isNotEmpty &&
        candidate.userInfo.isEmpty &&
        _looksLikeHost(value)) {
      return BrowserAddressInput(uri: candidate);
    }
    return BrowserAddressInput(uri: _search(value, search), query: value);
  }

  /// 只把看起来像域名/IP 的输入当网址，纯数字或单个单词交给搜索。
  ///
  /// 否则 `123` 会被 Uri 规范化成 `https://0.188.9.51/` 这种 IP 地址并加载失败。
  static bool _looksLikeHost(String value) {
    if (value.contains('/') || value.contains('?') || value.contains('#')) return true;
    final host = value.split(':').first;
    if (host == 'localhost' || host.startsWith('127.0.0.1')) return true;
    if (RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host)) return true;
    final labels = host.split('.');
    if (labels.length < 2 || labels.any((label) => label.isEmpty)) return false;
    // 以纯数字结尾的（例如 123.456）仍然按搜索处理。
    return !RegExp(r'^\d+$').hasMatch(labels.last);
  }

  static Uri _search(String query, BrowserSearchConfig config) {
    // 自定义模板不合法时退回默认搜索，至少不会让输入框点了没反应。
    final endpoint = config.buildQuery(query) ?? BrowserSearchConfig.defaults.buildQuery(query)!;
    return endpoint;
  }

  Future<void> attachEngine(BrowserEngine engine, {bool loadInitial = true}) async {
    if (_disposed) {
      engine.dispose();
      return;
    }
    final previous = _engine;
    _engine = engine;
    if (previous != null && !identical(previous, engine)) {
      await _disposeEngine(previous);
    }
    if (_disposed || !identical(_engine, engine)) return;

    final initial = currentUri;
    if (loadInitial && initial != null) {
      await load(initial);
    }
    await refreshNavigationState();
  }

  Future<bool> submitAddress(String input) async {
    final uri = normalizeAddress(input, search: _searchConfig);
    if (uri == null) {
      errorMessage = 'browser_invalid_address';
      notifyListeners();
      return false;
    }
    final startsNewSession = currentUri == null;
    address = uri.toString();
    title = null; // 上一页标题不能留给新地址，否则请标题栏会显示别的站点。
    errorMessage = null;
    currentUri = uri;
    if (startsNewSession) {
      _resetHistoryOnLoadStop = true;
      awaitingFirstPaint = true;
      // 平台视图没回调 onLoadStart 时兜底撤掉起始页，否则用户会卡在起始页。
      Timer(const Duration(seconds: 3), () {
        if (_disposed || !awaitingFirstPaint) return;
        awaitingFirstPaint = false;
        notifyListeners();
      });
    }
    notifyListeners();
    final engine = _engine;
    if (engine != null) {
      try {
        await engine.load(uri);
      } catch (_) {
        // 旧平台视图可能已销毁；新的 WebView 挂载后 attachEngine 会重新加载。
      }
    }
    return true;
  }

  Future<void> load(Uri uri) async {
    if (_disposed) return;
    address = uri.toString();
    currentUri = uri;
    errorMessage = null;
    isLoading = true;
    progress = 0;
    notifyListeners();
    try {
      await _engine?.load(uri);
    } catch (_) {
      // 同上：销毁中的 WebView 不应中断导航状态。
    }
  }

  void setTitle(String? value) {
    title = value;
    notifyListeners();
  }

  Future<void> showStartPage() async {
    _resetHistoryOnLoadStop = false;
    awaitingFirstPaint = false;
    try {
      await _engine?.stopLoading();
    } catch (_) {
      // WebView 可能已随页面销毁。
    }
    currentUri = null;
    address = '';
    title = null;
    errorMessage = null;
    isLoading = false;
    progress = 0;
    canGoBack = false;
    canGoForward = false;
    notifyListeners();
  }

  void onLoadStart(String? rawUrl) {
    final uri = _httpUri(rawUrl);
    if (uri != null) {
      final previous = currentUri;
      currentUri = uri;
      address = uri.toString();
      // 换站时先丢掉上一页标题，避免新页面渲染完成后标题栏还挂着别的站点。
      if (previous != null && previous.host != uri.host) title = null;
    }
    awaitingFirstPaint = false;
    isLoading = true;
    progress = 0;
    errorMessage = null;
    notifyListeners();
  }

  Future<void> onLoadStop(String? rawUrl) async {
    final engine = _engine;
    final uri = _httpUri(rawUrl) ?? _httpUri(await engine?.getUrl());
    if (uri != null) {
      currentUri = uri;
      address = uri.toString();
    }
    final loadedTitle = await engine?.getTitle();
    if (loadedTitle != null && loadedTitle.trim().isNotEmpty) title = loadedTitle;
    awaitingFirstPaint = false;
    isLoading = false;
    progress = 100;
    if (_resetHistoryOnLoadStop) {
      _resetHistoryOnLoadStop = false;
      try {
        // 只保留当前页，上一轮浏览的站点不能再用返回键退回去。
        await engine?.clearHistory();
      } catch (_) {}
    }
    await refreshNavigationState();
    notifyListeners();
    // 鸿蒙 WebView 的标题有时比 onLoadStop 晚一拍才提交，
    // 不补刷的话标题栏会停在上一页（例如显示必应、正文却是谷歌）。
    Timer(const Duration(milliseconds: 800), () => unawaited(_refreshTitle()));
  }

  Future<void> _refreshTitle() async {
    final engine = _engine;
    final page = currentUri;
    if (_disposed || engine == null || page == null) return;
    try {
      final value = await engine.getTitle();
      if (_disposed || currentUri != page) return;
      if (value == null || value.trim().isEmpty || value == title) return;
      title = value;
      notifyListeners();
    } catch (_) {
      // WebView 可能已销毁。
    }
  }

  void onUrlChanged(String? rawUrl) {
    final uri = _httpUri(rawUrl);
    if (uri == null) return;
    currentUri = uri;
    address = uri.toString();
    unawaited(refreshNavigationState());
    notifyListeners();
  }

  void onProgressChanged(int value) {
    progress = value.clamp(0, 100);
    isLoading = progress < 100;
    notifyListeners();
  }

  Future<void> stop() async {
    await _engine?.stopLoading();
    isLoading = false;
    notifyListeners();
  }

  Future<String?> engineUrl() async {
    final liveUrl = await _engine?.getUrl();
    return liveUrl ?? currentUri?.toString();
  }

  void onLoadFailed() {
    awaitingFirstPaint = false;
    isLoading = false;
    errorMessage = 'browser_load_failed';
    notifyListeners();
  }

  Future<void> refreshNavigationState() async {
    final engine = _engine;
    if (engine == null || _disposed) return;
    try {
      canGoBack = await engine.canGoBack();
      canGoForward = await engine.canGoForward();
    } catch (_) {
      canGoBack = false;
      canGoForward = false;
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> goBack() async {
    final engine = _engine;
    if (engine == null || !canGoBack) return;
    await engine.goBack();
    await refreshNavigationState();
  }

  Future<void> goForward() async {
    final engine = _engine;
    if (engine == null || !canGoForward) return;
    await engine.goForward();
    await refreshNavigationState();
  }

  Future<void> reload() async {
    final engine = _engine;
    if (engine == null) return;
    errorMessage = null;
    isLoading = true;
    progress = 0;
    notifyListeners();
    await engine.reload();
  }

  Future<BrowserBackDisposition> requestBack() async {
    final engine = _engine;
    if (engine != null) {
      try {
        if (await engine.canGoBack()) {
          final before = await engine.getUrl();
          await engine.goBack();
          // 部分站点（如 B 站详情页）用前端路由跳转，ArkWeb 的 goBack 可能原地不动，
          // 这时按"无法再后退"处理，交回起始页，避免返回键看起来没反应。
          await Future<void>.delayed(const Duration(milliseconds: 350));
          final after = await engine.getUrl();
          if (after != null && after != before) {
            await refreshNavigationState();
            return BrowserBackDisposition.stayOnPage;
          }
        }
      } catch (_) {
        // If the embedded browser cannot answer, fall through to route back.
      }
    }
    return BrowserBackDisposition.closePage;
  }

  Future<bool> allowsNavigation(String? rawUrl) async => _httpUri(rawUrl) != null;

  Uri? _httpUri(String? rawUrl) {
    if (rawUrl == null) return null;
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) return null;
    return uri;
  }

  Future<void> _disposeEngine(BrowserEngine engine) async {
    try {
      await engine.stopLoading();
    } catch (_) {}
    try {
      engine.dispose();
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    final engine = _engine;
    _engine = null;
    if (engine != null) unawaited(_disposeEngine(engine));
    super.dispose();
  }
}
