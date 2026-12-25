import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/network/network_image_url.dart';
import 'package:livepool/core/network/plugin_proxy_url.dart';

/// 图片代理地址的拆包规则。
///
/// 社区 Angel 插件把封面/头像包进自建图片代理（`https://<worker>/?url=<原图>`）。
/// 代理域名一下线（小雅 xiaoya 的 `xiaoye...workers.dev` 就是这样），整批封面
/// 全部变成占位图，而原图其实好好的。宿主不修插件，只在图片加载失败后回源，
/// 所以这里的规则必须「只拆确定是包装的地址」，不能动带签名/缩放参数的 CDN 链接。
void main() {
  setUp(PluginProxyUrl.resetForTesting);

  group('wrapImageProxy · 只拆确定是包装的地址', () {
    test('标准包装：路径为空、唯一参数是 url', () {
      const inner = 'https://fnah.example.com/7701/live/images/973e265c';
      final wrapped = 'https://xiaoye.example.workers.dev/?url=${Uri.encodeComponent(inner)}';
      expect(unwrapImageProxyUrl(wrapped), inner);
    });

    test('根路径 `/` 也算包装', () {
      const inner = 'http://cdn.example.com/img/qianshou.jpg';
      expect(unwrapImageProxyUrl('https://proxy.example.com/?url=${Uri.encodeComponent(inner)}'), inner);
    });

    test('参数名大小写不敏感', () {
      const inner = 'https://cdn.example.com/a.jpg';
      expect(unwrapImageProxyUrl('https://proxy.example.com/?URL=${Uri.encodeComponent(inner)}'), inner);
    });

    test('带签名/缩放参数的 CDN 链接原样保留', () {
      const signed = 'https://cdn.example.com/a.jpg?x-oss-process=image/resize,w_200&sign=abc';
      expect(unwrapImageProxyUrl(signed), isNull);
    });

    test('路径不是根的处理接口（例如 /hls）不拆，交给视频侧', () {
      const inner = 'http://example.com/live/a.m3u8';
      expect(unwrapImageProxyUrl('https://proxy.example.com/hls?url=${Uri.encodeComponent(inner)}'), isNull);
    });

    test('内层不是 http(s) 时不拆', () {
      expect(unwrapImageProxyUrl('https://proxy.example.com/?url=data:image/png;base64,AAAA'), isNull);
    });

    test('没有 url 参数、或普通图片地址返回 null', () {
      expect(unwrapImageProxyUrl('https://cdn.example.com/a.jpg'), isNull);
      expect(unwrapImageProxyUrl('https://cdn.example.com/?v=1'), isNull);
      expect(unwrapImageProxyUrl(''), isNull);
      expect(unwrapImageProxyUrl(null), isNull);
    });
  });

  group('networkImageCandidates · 主地址在前，回源地址兜底', () {
    test('包装地址给出两个候选，顺序是「先代理后原图」', () {
      const inner = 'https://cdn.example.com/a.jpg';
      final wrapped = 'https://proxy.example.com/?url=${Uri.encodeComponent(inner)}';
      expect(networkImageCandidates(wrapped), <String>[wrapped, inner]);
    });

    test('普通地址只有一个候选', () {
      expect(networkImageCandidates('https://cdn.example.com/a.jpg'), <String>['https://cdn.example.com/a.jpg']);
    });

    test('协议相对地址先补协议，再判断是否包装', () {
      const inner = 'https://cdn.example.com/a.jpg';
      final candidates = networkImageCandidates('//proxy.example.com/?url=${Uri.encodeComponent(inner)}');
      expect(candidates.first.startsWith('https://proxy.example.com/'), isTrue);
      expect(candidates.last, inner);
    });

    test('空地址没有候选', () {
      expect(networkImageCandidates(''), isEmpty);
      expect(networkImageCandidates(null), isEmpty);
    });
  });

  group('死代理只回源 · 不再先等一轮超时', () {
    const String inner = 'https://fnah.example.com/7701/live/images/973e265c';

    test('内置黑名单里的代理直接跳过（小雅 xiaoya 的 Worker）', () {
      final wrapped = 'https://xiaoye.6h8jr4dgcb.workers.dev/?url=${Uri.encodeComponent(inner)}';
      expect(isDeadImageProxyUrl(wrapped), isTrue);
      expect(networkImageCandidates(wrapped), <String>[inner]);
    });

    test('普通代理第一次仍然先试代理，连续失败两次后只给原图', () {
      final wrapped = 'https://proxy.example.com/?url=${Uri.encodeComponent(inner)}';
      expect(networkImageCandidates(wrapped), <String>[wrapped, inner]);

      markImageProxyFailure(wrapped);
      expect(networkImageCandidates(wrapped), <String>[wrapped, inner], reason: '失败一次还不能下结论');

      markImageProxyFailure(wrapped);
      expect(isDeadImageProxyUrl(wrapped), isTrue);
      expect(networkImageCandidates(wrapped), <String>[inner]);
    });

    test('记录失败不影响普通图片地址', () {
      markImageProxyFailure('https://cdn.example.com/a.jpg');
      expect(networkImageCandidates('https://cdn.example.com/a.jpg'), <String>['https://cdn.example.com/a.jpg']);
    });
  });
}