import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/features/browser/browser_controller.dart';
import 'package:livepool/features/browser/browser_preferences.dart';

class _Engine implements BrowserEngine {
  final history = <String>[];
  int index = -1;
  @override
  Future<void> load(Uri uri) async {
    history.add(uri.toString());
    index = history.length - 1;
  }

  @override
  Future<void> reload() async {}
  @override
  Future<bool> canGoBack() async => index > 0;
  @override
  Future<void> goBack() async {
    if (index > 0) index--;
  }

  @override
  Future<bool> canGoForward() async => index >= 0 && index < history.length - 1;
  @override
  Future<void> goForward() async {
    if (index < history.length - 1) index++;
  }

  @override
  Future<String?> getTitle() async => 'title';
  @override
  Future<String?> getUrl() async => index < 0 ? null : history[index];
  @override
  Future<void> stopLoading() async {}
  @override
  Future<void> clearHistory() async {
    if (index < 0) {
      history.clear();
      return;
    }
    final current = history[index];
    history
      ..clear()
      ..add(current);
    index = 0;
  }

  @override
  void dispose() {}
}

void main() {
  test('normalizes host, query, and rejects executable schemes', () {
    expect(BrowserController.normalizeAddress('example.com')!.toString(), 'https://example.com');
    expect(BrowserController.normalizeAddress('hello world')!.host, 'www.google.com');
    expect(BrowserController.normalizeAddress('javascript:alert(1)')!.host, 'www.google.com');
  });

  test('search engine setting decides where a query goes', () {
    const bing = BrowserSearchConfig(engine: BrowserSearchEngine.bing);
    const baidu = BrowserSearchConfig(engine: BrowserSearchEngine.baidu);
    const custom = BrowserSearchConfig(
      engine: BrowserSearchEngine.custom,
      customTemplate: 'https://s.example/find?q=%s',
    );

    expect(BrowserController.normalizeAddress('hello world', search: bing)!.host, 'www.bing.com');
    expect(BrowserController.normalizeAddress('猫 视频', search: baidu)!.queryParameters['wd'], '猫 视频');
    expect(
      BrowserController.normalizeAddress('a b', search: custom)!.toString(),
      'https://s.example/find?q=a+b',
    );
    // 网址不会被搜索引擎改写。
    expect(BrowserController.normalizeAddress('example.com', search: bing)!.host, 'example.com');
  });

  test('broken custom template falls back to the default engine', () {
    const broken = BrowserSearchConfig(
      engine: BrowserSearchEngine.custom,
      customTemplate: 'no-placeholder',
    );

    expect(broken.isUsable, isFalse);
    expect(BrowserController.normalizeAddress('hello world', search: broken)!.host, 'www.google.com');
  });

  test('address input reports whether it was treated as a search query', () {
    expect(BrowserController.resolveInput('hello world').isSearch, isTrue);
    expect(BrowserController.resolveInput('hello world').query, 'hello world');
    expect(BrowserController.resolveInput('https://example.com/page').isSearch, isFalse);
    expect(BrowserController.resolveInput('example.com').isSearch, isFalse);
    expect(BrowserController.resolveInput('   ').uri, isNull);
  });

  test('纯数字和单个单词按搜索处理，不会被当成 IP 或域名', () {
    const bing = BrowserSearchConfig(engine: BrowserSearchEngine.bing);

    expect(BrowserController.normalizeAddress('123', search: bing)!.host, 'www.bing.com');
    expect(BrowserController.normalizeAddress('123', search: bing)!.queryParameters['q'], '123');
    expect(BrowserController.resolveInput('123').isSearch, isTrue);
    expect(BrowserController.resolveInput('baidu').isSearch, isTrue);
  });

  test('IP、localhost 和域名仍按网址处理', () {
    expect(BrowserController.normalizeAddress('192.168.1.1')!.host, '192.168.1.1');
    expect(BrowserController.normalizeAddress('127.0.0.1:8080')!.host, '127.0.0.1');
    expect(BrowserController.normalizeAddress('localhost:8080')!.host, 'localhost');
    expect(BrowserController.normalizeAddress('example.com')!.host, 'example.com');
    expect(BrowserController.resolveInput('192.168.1.1').isSearch, isFalse);
  });

  test('back consumes WebView history before closing the route', () async {
    final browser = BrowserController();
    final engine = _Engine();
    await browser.attachEngine(engine);
    await browser.submitAddress('https://one.example');
    await browser.submitAddress('https://two.example');
    expect(await browser.requestBack(), BrowserBackDisposition.stayOnPage);
    expect(await browser.requestBack(), BrowserBackDisposition.closePage);
    browser.dispose();
  });

  test('loads a selected site when the WebView mounts after the start page', () async {
    final browser = BrowserController();
    await browser.submitAddress('https://bilibili.com');
    final engine = _Engine();
    await browser.attachEngine(engine);
    expect(engine.history, ['https://bilibili.com']);
    browser.dispose();
  });

  test('from the start page the overlay stays until the new page starts loading', () async {
    final browser = BrowserController();
    final engine = _Engine();
    await browser.attachEngine(engine);
    await browser.submitAddress('https://one.example');
    await browser.onLoadStop('https://one.example');
    await browser.showStartPage();

    await browser.submitAddress('https://two.example');
    expect(browser.awaitingFirstPaint, isTrue);

    browser.onLoadStart('https://two.example');
    expect(browser.awaitingFirstPaint, isFalse);
    browser.dispose();
  });

  test('a failed first load also releases the start page overlay', () async {
    final browser = BrowserController();
    await browser.attachEngine(_Engine());
    await browser.submitAddress('https://broken.example');
    expect(browser.awaitingFirstPaint, isTrue);

    browser.onLoadFailed();
    expect(browser.awaitingFirstPaint, isFalse);
    browser.dispose();
  });

  test('submitting a new address drops the previous page title', () async {
    final browser = BrowserController();
    await browser.attachEngine(_Engine());
    await browser.submitAddress('https://one.example');
    await browser.onLoadStop('https://one.example');
    expect(browser.title, isNotNull);

    await browser.submitAddress('https://two.example');
    expect(browser.title, isNull);
    browser.dispose();
  });

  test('cross-site navigation clears the stale title', () async {
    final browser = BrowserController();
    await browser.attachEngine(_Engine());
    await browser.submitAddress('https://www.bing.com');
    await browser.onLoadStop('https://www.bing.com');
    expect(browser.title, isNotNull);

    browser.onLoadStart('https://www.google.com/');
    expect(browser.title, isNull);
    browser.dispose();
  });

  test('a fresh session clears the previous site from WebView history', () async {
    final browser = BrowserController();
    final engine = _Engine();
    await browser.attachEngine(engine);
    await browser.submitAddress('https://bilibili.com');
    await browser.onLoadStop('https://bilibili.com');
    await browser.showStartPage();
    await browser.submitAddress('https://baidu.com');
    await browser.onLoadStop('https://baidu.com');
    expect(engine.history, ['https://baidu.com']);
    expect(await browser.requestBack(), BrowserBackDisposition.closePage);
    browser.dispose();
  });
}
