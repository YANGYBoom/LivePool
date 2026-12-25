import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/plugins/angel/model/remote_source.dart';

/// 记录每次请求、由用例决定何时/如何完成的适配器。
class _ScriptedAdapter implements HttpClientAdapter {
  _ScriptedAdapter();

  /// 所有请求都立即失败：用来验证「首轮全挂才走 gh-proxy 第二轮」。
  bool failFast = false;

  int calls = 0;
  final List<Completer<ResponseBody>> pending = <Completer<ResponseBody>>[];
  final List<String> urls = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) {
    calls++;
    urls.add(options.uri.toString());
    if (failFast) {
      return Future<ResponseBody>.error(
        DioException.connectionError(requestOptions: options, reason: 'blocked'),
        StackTrace.current,
      );
    }
    final Completer<ResponseBody> completer = Completer<ResponseBody>();
    pending.add(completer);
    return completer.future;
  }

  void completeAll() {
    for (final Completer<ResponseBody> completer in pending) {
      if (completer.isCompleted) continue;
      completer.complete(
        ResponseBody.fromString(
          _sourceJson(),
          200,
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>[Headers.jsonContentType],
          },
        ),
      );
    }
  }

  @override
  void close({bool force = false}) {}
}

String _sourceJson() => jsonEncode(<String, Object?>{
  'sourceName': '并行测试源',
  'plugins': <Object?>[
    <String, Object?>{
      'pluginId': 'demo',
      'version': '1.0.0',
      'platformName': '并行插件',
      'zipURL': 'https://example.com/demo-1.0.0.zip',
    },
  ],
});

const String _rawSourceUrl = 'https://raw.githubusercontent.com/demo/plugins/main/plugins.json';

void main() {
  group('插件源加载的镜像回退', () {
    test('首轮并发展开直连与 jsDelivr，不被首选超时拖住', () async {
      final Dio dio = Dio();
      final _ScriptedAdapter adapter = _ScriptedAdapter();
      dio.httpClientAdapter = adapter;

      final Future<AngelRemoteSource> loading = AngelRemoteSource.load(_rawSourceUrl, dio: dio);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // 串行实现这里是 1 个请求，要等它 5 秒超时才会打镜像。
      // 首轮 = 首选地址 + 三个 jsDelivr 接入点。
      expect(adapter.calls, 4, reason: '首轮应同时请求首选地址和 jsDelivr 各接入点');
      expect(adapter.urls.last.contains('jsdelivr.net'), isTrue);

      // 只让镜像回包，首选地址一直不回（模拟 DNS 污染后挂住），加载仍应立即成功。
      adapter.pending[1].complete(
        ResponseBody.fromString(
          _sourceJson(),
          200,
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>[Headers.jsonContentType],
          },
        ),
      );
      final AngelRemoteSource source = await loading.timeout(const Duration(seconds: 5));
      expect(source.plugins.single.pluginId, 'demo');

      // 收尾：不让另一个请求悬着，顺便验证取消后的失败不会冒成未捕获异常。
      adapter.completeAll();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });

    test('首轮全挂时才走 gh-proxy 第二轮', () async {
      final Dio dio = Dio();
      final _ScriptedAdapter adapter = _ScriptedAdapter()..failFast = true;
      dio.httpClientAdapter = adapter;

      await expectLater(AngelRemoteSource.load(_rawSourceUrl, dio: dio), throwsA(isA<Object>()));

      // 首轮四个直连候选（首选 + 三个 jsDelivr），全部失败才打四个 gh-proxy 前缀。
      expect(adapter.calls, 8);
      expect(
        adapter.urls.sublist(4).every((String url) => url.contains('gh-proxy') || url.contains('ghproxy.net')),
        isTrue,
      );
    });
  });
}