import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/network/http_client.dart';
import 'package:livepool/plugins/angel/runtime/host_http_transport.dart';

/// 插件请求的出口必须和后缀那个独立开关绑定。
///
/// 用户报的现象是「AngelLive 下面的平台都要科学上网才能拿到分区和房间列表」。
/// 插件本身没有问题，问题在出口：如果这里改回 `HttpClient.instance.dio`，
/// 「插件代理」开关就完全失效，境外平台又只能靠全局应用代理才刷得出来。
void main() {
  test('插件 HTTP 默认走插件专用出口', () {
    final transport = AngelHttpTransport();
    expect(identical(transport.dio, HttpClient.instance.pluginDio), isTrue);
    expect(identical(transport.dio, HttpClient.instance.dio), isFalse);
  });

  test('显式注入的 dio 优先（测试和登录事务用）', () {
    final transport = AngelHttpTransport(dio: HttpClient.instance.dio);
    expect(identical(transport.dio, HttpClient.instance.dio), isTrue);
  });
}