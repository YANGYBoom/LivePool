import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/features/browser/browser_navigation_controller.dart';

void main() {
  const navigation = BrowserNavigationController();

  test('相对链接按当前页面补全，普通地址原样返回', () {
    final relative = navigation.resolveTarget('../next?q=1', currentAddress: 'https://example.com/a/b/page');
    expect(relative.url, 'https://example.com/a/next?q=1');
    expect(relative.externalOnly, isFalse);

    final absolute = navigation.resolveTarget(' https://other.example/x ', currentAddress: 'https://example.com');
    expect(absolute.url, 'https://other.example/x');
    expect(absolute.externalOnly, isFalse);
  });

  test('mailto 和 tel 标记为交给系统处理', () {
    expect(
      navigation.resolveTarget('mailto:a@example.com', currentAddress: 'https://example.com').externalOnly,
      isTrue,
    );
    expect(navigation.resolveTarget('tel:10086', currentAddress: 'https://example.com').externalOnly, isTrue);
  });
}
