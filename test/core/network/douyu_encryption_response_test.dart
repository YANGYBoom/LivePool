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
    return ResponseBody.fromString(
      body,
      200,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>[contentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// 按顺序返回多个响应，并记录每次请求的头，用于验证 902 后改走游客请求。
final class _SequenceAdapter implements HttpClientAdapter {
  _SequenceAdapter(this.responses);

  final List<String> responses;
  final List<Map<String, dynamic>> requests = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(Map<String, dynamic>.from(options.headers));
    final body = responses.length > 1 ? responses.removeAt(0) : responses.first;
    return ResponseBody.fromString(
      body,
      200,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>['application/json; charset=utf-8'],
      },
    );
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

    test('登录态过期（error 902）时自动改走游客请求再取一次描述符', () async {
      final adapter = _SequenceAdapter(<String>[
        jsonEncode(<String, Object?>{'error': 902, 'msg': '登录信息已过期，请重新登录'}),
        jsonEncode(_descriptor()),
      ]);
      final dio = HttpClient.instance.dio;
      final previous = dio.httpClientAdapter;
      dio.httpClientAdapter = adapter;
      addTearDown(() => dio.httpClientAdapter = previous);

      final signed = await DouyuUtils.sign('123456', forceRefresh: true);

      expect(adapter.requests, hasLength(2));
      for (final headers in adapter.requests) {
        final cookie = headers['cookie']?.toString() ?? '';
        expect(cookie, contains('dy_did='));
        expect(cookie, isNot(contains('acf_auth')));
        expect(cookie, isNot(contains('acf_jwt_token')));
      }
      expect(signed, contains('enc_data=e'));
    });

    test('本地已过期的账号 Cookie 不再随请求发送账号字段', () {
      final payload = base64Url.encode(utf8.encode(jsonEncode(<String, Object?>{'exp': 1}))).replaceAll('=', '');
      final expired = 'acf_auth=a.$payload.s; dy_did=abc123; acf_uid=1';
      final header = DouyuUtils.cookieHeader(accountCookie: expired);

      expect(header, contains('dy_did=abc123'));
      expect(header, isNot(contains('acf_auth')));
      expect(header, isNot(contains('acf_uid')));
    });

    test('未过期的账号 Cookie 仍发送账号字段', () {
      final future = DateTime.now().add(const Duration(days: 3)).millisecondsSinceEpoch ~/ 1000;
      final payload = base64Url.encode(utf8.encode(jsonEncode(<String, Object?>{'exp': future}))).replaceAll('=', '');
      final valid = 'acf_auth=a.$payload.s; dy_did=abc123; acf_uid=1';
      final header = DouyuUtils.cookieHeader(accountCookie: valid);

      expect(header, contains('dy_did=abc123'));
      expect(header, contains('acf_auth='));
      expect(header, contains('acf_uid=1'));
    });
  });
}
