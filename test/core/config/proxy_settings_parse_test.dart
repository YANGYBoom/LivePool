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

    test('旧备份会把应用与播放器代理迁移成可复用的代理配置', () {
      final parsed = ProxySettingsController.parseConfig(<String, dynamic>{
        'enableAppProxy': true,
        'appProxyHost': '127.0.0.1',
        'appProxyPort': 7897,
        'appProxyProtocol': 'http',
        'enableAngelProxy': true,
        'enableProxy': true,
        'proxyHost': '10.0.0.2',
        'proxyPort': 1080,
        'proxyProtocol': 'socks5',
        'proxyUsername': 'bob',
        'proxyPassword': 'pw',
      });
      final profiles = parsed['proxyProfiles'] as List;
      expect(profiles.length, 2);
      expect(parsed['appProxyProfileId'], 'legacy-app');
      expect(parsed['pluginProxyProfileId'], 'legacy-app');
      expect(parsed['playerProxyProfileId'], 'legacy-player');
      expect(parsed['proxyHost'], '10.0.0.2');
      expect(parsed['proxyProtocol'], 'socks5');
      expect(parsed['proxyUsername'], 'bob');
    });

    test('多代理配置和三条通道的独立选择可以随备份恢复', () {
      final backup = <String, dynamic>{
        'proxyProfiles': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'home',
            'name': '家里',
            'protocol': 'socks5',
            'host': '192.168.1.10',
            'port': 1080,
            'username': 'alice',
            'password': 'secret',
          },
          <String, dynamic>{'id': 'office', 'name': '', 'protocol': 'http', 'host': 'proxy.example.com', 'port': 8080},
        ],
        'appProxyProfileId': 'home',
        'pluginProxyProfileId': 'office',
        'playerProxyProfileId': 'home',
        'enableAppProxy': true,
        'enableAngelProxy': true,
        'enableProxy': true,
      };
      final parsed = ProxySettingsController.parseConfig(backup);
      final profiles = parsed['proxyProfiles'] as List;
      expect(profiles.length, 2);
      expect(parsed['appProxyProfileId'], 'home');
      expect(parsed['pluginProxyProfileId'], 'office');
      expect(parsed['playerProxyProfileId'], 'home');
      expect(parsed['appProxyHost'], '192.168.1.10');
      expect(parsed['appProxyProtocol'], 'socks5');
      expect(parsed['proxyPort'], 1080);
      expect(parsed['proxyPassword'], 'secret');
    });

    test('备份里选择不存在的代理配置时会清空对应选择', () {
      final parsed = ProxySettingsController.parseConfig(<String, dynamic>{
        'proxyProfiles': <Map<String, dynamic>>[
          <String, dynamic>{'id': 'home', 'host': '127.0.0.1', 'port': 7890},
        ],
        'appProxyProfileId': 'missing',
        'pluginProxyProfileId': 'home',
        'playerProxyProfileId': 'missing',
      });
      expect(parsed['appProxyProfileId'], '');
      expect(parsed['pluginProxyProfileId'], 'home');
      expect(parsed['playerProxyProfileId'], '');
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
