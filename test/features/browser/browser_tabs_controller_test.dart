import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/features/browser/browser_controller.dart';
import 'package:livepool/features/browser/browser_preferences.dart';
import 'package:livepool/features/browser/browser_tabs_controller.dart';

void main() {
  BrowserTabsController controller() {
    return BrowserTabsController(search: () => BrowserSearchConfig.defaults, onFindResult: (_, _, _) {});
  }

  BrowserTab tab(String id, [String? address]) {
    return BrowserTab(
      id: id,
      browser: BrowserController(initialAddress: address),
      find: null,
    );
  }

  test('添加标签后按创建顺序保留，激活项可切换', () {
    final tabs = controller();
    final first = tab('tab-0', 'https://first.example');
    final second = tab('tab-1', 'https://second.example');
    tabs.add(first);
    tabs.setActive(first);
    tabs.add(second);
    tabs.setActive(second);

    expect(tabs.length, 2);
    expect(tabs.active, same(second));
    expect(tabs.tabs, [first, second]);
    first.browser.dispose();
    second.browser.dispose();
  });

  test('关闭当前标签后激活相邻标签，关闭非当前标签不改变激活项', () {
    final tabs = controller();
    final first = tab('tab-0');
    final second = tab('tab-1');
    final third = tab('tab-2');
    tabs.add(first);
    tabs.add(second);
    tabs.add(third);
    tabs.setActive(second);

    expect(tabs.remove(first), isNull);
    expect(tabs.active, same(second));

    expect(tabs.remove(second), same(third));
    expect(tabs.active, same(third));
    expect(tabs.tabs, [third]);
    first.browser.dispose();
    second.browser.dispose();
    third.browser.dispose();
  });

  test('标签标题优先标题，其次域名，空地址回到起始页文案', () {
    final tabs = controller();
    final current = tab('tab-0', 'https://example.com/path');
    tabs.add(current);
    tabs.setActive(current);
    expect(tabs.labelOf(current), 'example.com');

    current.browser.title = '  Example  ';
    expect(tabs.labelOf(current), 'Example');

    current.browser.title = null;
    current.browser.address = '';
    expect(tabs.labelOf(current), 'browser_start_page');
    current.browser.dispose();
  });
}
