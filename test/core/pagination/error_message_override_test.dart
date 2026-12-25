import 'dart:io' show SocketException;

import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/pagination/base_controller.dart';
import 'package:livepool/plugins/angel/runtime/plugin_session.dart' show AngelPluginException;

/// 列表页把异常变成文案的那一步。
///
/// AngelLive 插件覆盖的境外平台在国内网络下拿不到分区和房间列表，插件报的是
/// `NETWORK`。原来这条文案是原样抛出的技术错误，用户看到的是
/// 「AngelPluginException(NETWORK: 网络请求失败)」，很容易被当成「这个平台没有
/// 房间」。这里锁住「换成可执行提示」的映射，以及不该被换掉的业务错误。
void main() {
  group('列表页失败文案', () {
    test('插件网络失败换成代理提示', () {
      expect(
        BaseController.errorMessageKeyOverride(AngelPluginException(code: 'NETWORK', message: '网络请求失败')),
        'site_unreachable_hint',
      );
      expect(
        BaseController.errorMessageKeyOverride(AngelPluginException(code: 'TIMEOUT', message: '插件调用超时')),
        'site_unreachable_hint',
      );
    });

    test('原始连接错误同样换成代理提示', () {
      expect(
        BaseController.errorMessageKeyOverride(const SocketException('connection refused')),
        'site_unreachable_hint',
      );
    });

    test('断网仍是自己的文案', () {
      expect(BaseController.errorMessageKeyOverride('network_disconnected'), 'network_disconnected_msg');
    });

    test('插件答了话就保留原样', () {
      // 未登录、房间不存在、插件内部报错都说明平台答话了，把用户支到代理
      // 设置上只会让人白改一遍配置。
      expect(
        BaseController.errorMessageKeyOverride(AngelPluginException(code: 'PLUGIN_ERROR', message: 'boom')),
        isNull,
      );
      expect(
        BaseController.errorMessageKeyOverride(AngelPluginException(code: 'NOT_FOUND', message: 'room')),
        isNull,
      );
      expect(BaseController.errorMessageKeyOverride('该分区没有内容'), isNull);
    });
  });
}