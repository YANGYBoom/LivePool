import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/network/plugin_proxy_url.dart';

/// 插件自建代理的拆包规则（图片 + HLS）。
///
/// 小雅直播（xiaoya 2.1.9）把封面和 TW 频道的播放地址都包进自己的 CF Worker：
/// 图片是 `/?url=…`，HLS 是 `/hls?url=…`。Worker 停服后，封面整批占位、播放
/// 直接报「播放已中断 / 解码失败」——其实真地址（原图、原 m3u8）都能直连。
/// 拆包必须只动结构明确的包装，带签名参数的 CDN 链接一概不碰。
void main() {
  setUp(PluginProxyUrl.resetForTesting);

  const String innerImage = 'https://fnah.example.com/7701/live/images/973e265c';
  const String innerStream = 'http://15.204.105.50:25461/live/user/pass/117.m3u8';
  const String deadHost = 'xiaoye.6h8jr4dgcb.workers.dev';

  group('unwrapImage', () {
    test('根路径 + 唯一 url 参数才拆', () {
      expect(PluginProxyUrl.unwrapImage('https://proxy.example/?url=${Uri.encodeComponent(innerImage)}'), innerImage);
      expect(PluginProxyUrl.unwrapImage('https://proxy.example?url=${Uri.encodeComponent(innerImage)}'), innerImage);
    });

    test('带签名/缩放参数的 CDN 链接原样不动', () {
      expect(PluginProxyUrl.unwrapImage('https://cdn.example/a.jpg?x-oss-process=image/resize,w_200&sign=abc'), isNull);
    });

    test('不是 http(s) 的内层地址不拆', () {
      expect(PluginProxyUrl.unwrapImage('https://proxy.example/?url=data:image/png;base64,AAAA'), isNull);
    });
  });

  group('unwrapStream', () {
    test('/hls?url= 拆出真播放地址', () {
      expect(PluginProxyUrl.unwrapStream('https://$deadHost/hls?url=${Uri.encodeComponent(innerStream)}'), innerStream);
    });

    test('图片包装不会被当成播放地址', () {
      expect(PluginProxyUrl.unwrapStream('https://$deadHost/?url=${Uri.encodeComponent(innerStream)}'), isNull);
    });

    test('普通 m3u8 地址原样保留（没有包装可拆）', () {
      expect(PluginProxyUrl.unwrapStream(innerStream), isNull);
    });
  });

  group('playable · 死代理直接给内层真地址', () {
    test('内置黑名单里的 Worker 包装 -> 直连原 m3u8', () {
      final String wrapped = 'https://$deadHost/hls?url=${Uri.encodeComponent(innerStream)}';
      expect(PluginProxyUrl.isDead(wrapped), isTrue);
      expect(PluginProxyUrl.playable(wrapped), innerStream);
    });

    test('同一代理的图片式包装（`/?url=…`）也拆', () {
      final String wrapped = 'https://$deadHost/?url=${Uri.encodeComponent(innerStream)}';
      expect(PluginProxyUrl.playable(wrapped), innerStream);
    });

    test('还在工作的代理保持原样，交给它转发', () {
      final String wrapped = 'https://alive.example/hls?url=${Uri.encodeComponent(innerStream)}';
      expect(PluginProxyUrl.isDead(wrapped), isFalse);
      expect(PluginProxyUrl.playable(wrapped), wrapped);
    });

    test('连续失败两次才判死', () {
      final String wrapped = 'https://flaky.example/hls?url=${Uri.encodeComponent(innerStream)}';
      PluginProxyUrl.markFailure(wrapped);
      expect(PluginProxyUrl.playable(wrapped), wrapped, reason: '失败一次还不能下结论');
      PluginProxyUrl.markFailure(wrapped);
      expect(PluginProxyUrl.playable(wrapped), innerStream);
    });

    test('不是包装形态的地址一律原样返回', () {
      expect(PluginProxyUrl.playable(innerStream), innerStream);
      expect(PluginProxyUrl.playable(''), '');
      expect(PluginProxyUrl.isDead(innerStream), isFalse);
    });
  });
}