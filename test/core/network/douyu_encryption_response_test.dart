import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/network/douyu_utils.dart';
import 'package:livepool/core/network/http_client.dart';

/// 真机失败时 getEncryption 回的是 200 + 非 JSON（或没有 data 的 JSON），dio
/// 在 `ResponseType.json` 下会原样返回字符串，于是调用方拿到的是
/// 「Douyu encryption response is missing data」。这个桩固定住三种响应形态。
final class _FixedResponseAdapter implements HttpClientAdapter {
  _FixedResponseAdapter(this.body, {this.contentType = 'application/json; charset=utf-8'});

  final String body;
  final String contentType;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(body, 200, headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>[contentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

void _serve(String body, {String contentType = 'application/json; charset=utf-8'}) {
  final dio = HttpClient.instance.dio;
  final previous = dio.httpClientAdapter;
  dio.httpClientAdapter = _FixedResponseAdapter(body, contentType: contentType);
  addTearDown(() => dio.httpClientAdapter = previous);
}

Map<String, Object?> _descriptor({int expiresInSeconds = 600}) => <String, Object?>{
  'error': 0,
  'data': <String, Object?>{
    'expire_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + expiresInSeconds,
    'enc_time': 1,
    'key': 'k',
    'rand_str': 'r',
    'enc_data': 'e',
  },
};

void main() {
  group('斗鱼 getEncryption 响应形态', () {
    test('风控页/HTML 以 200 返回时报缺 data，而不是把 HTML 当描述符', () async {
      _serve('<html><body>访问异常</body></html>', contentType: 'text/html; charset=utf-8');

      await expectLater(
        DouyuUtils.sign('123456', forceRefresh: true),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('missing data'))),
      );
    });

    test('JSON 里没有 data 字段同样报缺 data', () async {
      _serve(jsonEncode(<String, Object?>{'error': 0, 'data': null}));

      await expectLater(
        DouyuUtils.sign('123456', forceRefresh: true),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('missing data'))),
      );
    });

    test('正常描述符能签出带 did 的请求串', () async {
      _serve(jsonEncode(_descriptor()));

      final signed = await DouyuUtils.sign('123456', forceRefresh: true);

      expect(signed, contains('did=${DouyuUtils.effectiveDeviceId()}'));
      expect(signed, contains('enc_data=e'));
    });
  });
}