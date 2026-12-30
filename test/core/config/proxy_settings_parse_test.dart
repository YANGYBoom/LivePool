import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/config/proxy_settings_controller.dart';

/// 插件代理开关要能跟着备份走。
///
/// 旧备份里没有 `enableAngelProxy`：解析必须落成"关闭"（插件请求直连），
/// 而不是抛类型错误或把整个备份判成损坏。
void main() {
  group('代理配置解析', () {
    test('旧备份缺少插件代理字段时按关闭处理', () {
      final parsed = ProxySettingsController.parseConfig(<String, dynamic>{
        'enableAppProxy': true,
        'appProxyHost': '127.0.0.1',
        'appProxyPort': 7897,
      });
      expect(parsed['enableAngelProxy'], isFalse);
      expect(parsed['appProxyHost'], '127.0.0.1');
    });

    test('备份里带了插件代理就照原值恢复', () {
      final parsed = ProxySettingsController.parseConfig(<String, dynamic>{'enableAngelProxy': true});
      expect(parsed['enableAngelProxy'], isTrue);
    });

    test('协议与账号密码随备份恢复，旧备份默认 HTTP 空账号', () {
      final old = ProxySettingsController.parseConfig(<String, dynamic>{
        'appProxyHost': '127.0.0.1',
        'appProxyPort': 1080,
      });
      expect(old['appProxyProtocol'], 'http');
      expect(old['proxyProtocol'], 'http');
      expect(old['appProxyUsername'], '');
      expect(old['proxyPassword'], '');

      final restored = ProxySettingsController.parseConfig(<String, dynamic>{
        'appProxyProtocol': 'socks5',
        'appProxyUsername': 'alice',
        'appProxyPassword': 'secret',
        'proxyProtocol': 'socks5',
        'proxyUsername': 'bob',
        'proxyPassword': 'pw',
      });
      expect(restored['appProxyProtocol'], 'socks5');
      expect(restored['appProxyUsername'], 'alice');
      expect(restored['appProxyPassword'], 'secret');
      expect(restored['proxyProtocol'], 'socks5');
      expect(restored['proxyUsername'], 'bob');
      expect(restored['proxyPassword'], 'pw');
    });

    test('备份段里的插件代理字段会出现在允许键集合中', () {
      expect(ProxySettingsController.extractConfig(<String, dynamic>{}).containsKey('enableAngelProxy'), isTrue);
      expect(
        ProxySettingsController.extractConfig(<String, dynamic>{
          'proxy': <String, dynamic>{'enableAngelProxy': true},
        })['enableAngelProxy'],
        isTrue,
      );
    });
  });
}
