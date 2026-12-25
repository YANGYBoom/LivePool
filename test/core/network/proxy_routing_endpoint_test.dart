import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/network/proxy_routing.dart';

/// 插件代理没有自己的地址（沿用应用代理的主机与端口），所以「软件应用层代理」
/// 卡片里的地址字段不能只跟着应用层代理开关走：否则用户打开「插件请求走代理」、
/// 关掉应用层代理时，页面上没有可填的地址，却提示「请先填写应用层代理地址」。
void main() {
  group('应用代理地址字段可见性', () {
    test('只关应用层代理、插件代理开着时也要显示', () {
      expect(showAppProxyEndpoint(appProxyEnabled: false, pluginProxyEnabled: true), isTrue);
    });

    test('应用层代理开着就显示', () {
      expect(showAppProxyEndpoint(appProxyEnabled: true, pluginProxyEnabled: false), isTrue);
      expect(showAppProxyEndpoint(appProxyEnabled: true, pluginProxyEnabled: true), isTrue);
    });

    test('两个都关着时不显示', () {
      expect(showAppProxyEndpoint(appProxyEnabled: false, pluginProxyEnabled: false), isFalse);
    });
  });
}