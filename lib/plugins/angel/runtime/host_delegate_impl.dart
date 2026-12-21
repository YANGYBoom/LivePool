import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

// 模块内部相对导入。
import 'host_contract.dart';
import 'host_http_transport.dart';

/// 宿主能力的默认实现：HTTP 直通插件请求，WebSocket 用 `web_socket_channel`
/// 托管，两者都通过 [eventSink] 把结果回推给 JS 侧的会话对象。
///
/// `eventSink` 由 [AngelPluginRunner] 在引擎建好后注入，避免代理层反过来依赖
/// 具体引擎实现。
class AngelHostDelegateImpl implements AngelHostDelegate {
  AngelHostDelegateImpl({AngelHttpTransport? httpTransport}) : _http = httpTransport ?? AngelHttpTransport();

  final AngelHttpTransport _http;

  /// 推 WebSocket 事件给插件，参数是 `(handle, eventJson)`。
  void Function(String handle, String eventJson)? eventSink;

  final Map<String, _SocketSession> _sockets = <String, _SocketSession>{};
  int _socketSeq = 0;

  @override
  Future<AngelHostResult> invoke(String method, Map<String, Object?> args) {
    switch (method) {
      case AngelHostMethods.httpRequest:
        return _http.request(args);
      case AngelHostMethods.wsOpen:
        return _openSocket(args);
      case AngelHostMethods.wsSend:
        return _sendSocket(args);
      case AngelHostMethods.wsClose:
        return _closeSocket(args);
      case AngelHostMethods.sessionSeedTransactionCookies:
        return _seedTransactionCookies(args);
      case AngelHostMethods.log:
        _log(args);
        return Future<AngelHostResult>.value(const AngelHostResult.success(<String, Object?>{'ok': true}));
      default:
        return Future<AngelHostResult>.value(AngelHostResult.failure(code: 'UNSUPPORTED', message: '宿主不认识的方法 $method'));
    }
  }

  Future<AngelHostResult> _seedTransactionCookies(Map<String, Object?> args) {
    final String transactionId = (args['transactionId'] as String?)?.trim() ?? '';
    if (transactionId.isEmpty) {
      return Future<AngelHostResult>.value(
        AngelHostResult.failure(code: 'INVALID_ARGS', message: 'seedTransactionCookies 缺少 transactionId'),
      );
    }
    final Object? optionsRaw = args['options'];
    String? domain;
    String? path;
    if (optionsRaw is Map) {
      domain = (optionsRaw['domain'] as String?)?.trim();
      path = (optionsRaw['path'] as String?)?.trim();
    }
    _http.transactionJar.seed(transactionId, args['cookies'], domain: domain, path: path);
    return Future<AngelHostResult>.value(const AngelHostResult.success(<String, Object?>{'ok': true}));
  }

  @override
  Future<void> closeAllSessions() async {
    for (final _SocketSession session in _sockets.values.toList()) {
      await session.close(code: 1000, reason: 'host shutdown');
    }
    _sockets.clear();
  }

  // ---- WebSocket ----------------------------------------------------------

  Future<AngelHostResult> _openSocket(Map<String, Object?> args) async {
    final String url = (args['url'] as String?)?.trim() ?? '';
    final Uri? uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) {
      return AngelHostResult.failure(code: 'INVALID_ARGS', message: 'ws.open 缺少合法 url: $url');
    }
    final Map<String, String> headers = <String, String>{};
    final Object? rawHeaders = args['headers'];
    if (rawHeaders is Map) {
      rawHeaders.forEach((Object? key, Object? value) {
        if (key == null || value == null) {
          return;
        }
        headers['$key'] = '$value';
      });
    }
    final Duration timeout = Duration(milliseconds: _asInt(args['timeoutMs'], fallback: 15000));

    _socketSeq += 1;
    final String handle = 'ws_$_socketSeq';
    try {
      final IOWebSocketChannel channel = IOWebSocketChannel.connect(uri, headers: headers, connectTimeout: timeout);
      final _SocketSession session = _SocketSession(handle: handle, channel: channel);
      _sockets[handle] = session;
      unawaited(session.start(onEvent: (String eventJson) => eventSink?.call(handle, eventJson)));
      // 打开结果异步回来；插件侧已经拿到 handle，事件通过 onMessage 补齐。
      return AngelHostResult.success(<String, Object?>{'handle': handle});
    } on Object catch (error) {
      return AngelHostResult.failure(code: 'WS_OPEN_FAILED', message: 'WebSocket 建立失败：$error');
    }
  }

  Future<AngelHostResult> _sendSocket(Map<String, Object?> args) async {
    final String handle = '${args['handle'] ?? ''}';
    final _SocketSession? session = _sockets[handle];
    if (session == null) {
      return AngelHostResult.failure(code: 'WS_NOT_OPEN', message: '未知的 ws handle: $handle');
    }
    final String type = '${args['type'] ?? 'text'}';
    try {
      if (type == 'binary') {
        final String base64Text = '${args['bytesBase64'] ?? ''}';
        final Uint8List bytes = base64Text.isEmpty ? Uint8List(0) : base64Decode(base64Text);
        session.channel.sink.add(bytes);
      } else {
        session.channel.sink.add('${args['text'] ?? ''}');
      }
      return const AngelHostResult.success(<String, Object?>{'ok': true});
    } on Object catch (error) {
      return AngelHostResult.failure(code: 'WS_SEND_FAILED', message: 'WebSocket 发送失败：$error');
    }
  }

  Future<AngelHostResult> _closeSocket(Map<String, Object?> args) async {
    final String handle = '${args['handle'] ?? ''}';
    final _SocketSession? session = _sockets.remove(handle);
    if (session == null) {
      return const AngelHostResult.success(<String, Object?>{'ok': true});
    }
    await session.close(code: _asInt(args['code'], fallback: 1000), reason: '${args['reason'] ?? ''}');
    return const AngelHostResult.success(<String, Object?>{'ok': true});
  }

  void _log(Map<String, Object?> args) {
    final String message = '${args['message'] ?? args['text'] ?? ''}';
    final String level = '${args['level'] ?? 'info'}';
    if (kDebugMode) {
      debugPrint('[Angel 插件][$level] $message');
    }
  }
}

int _asInt(Object? value, {required int fallback}) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.round();
  }
  if (value is String) {
    return int.tryParse(value.trim()) ?? fallback;
  }
  return fallback;
}

/// 一条 WebSocket 连接的生命周期：ready → 事件 → close。
class _SocketSession {
  _SocketSession({required this.handle, required this.channel});

  final String handle;
  final WebSocketChannel channel;
  StreamSubscription<dynamic>? _subscription;
  bool _closed = false;

  Future<void> start({required void Function(String eventJson) onEvent}) async {
    try {
      await channel.ready;
      onEvent(jsonEncode(<String, Object?>{'type': 'open'}));
    } on Object catch (error) {
      if (_closed) {
        return;
      }
      _closed = true;
      onEvent(jsonEncode(<String, Object?>{'type': 'error', 'message': 'WebSocket 连接失败：$error'}));
      return;
    }
    _subscription = channel.stream.listen(
      (Object? data) {
        if (data is String) {
          onEvent(jsonEncode(<String, Object?>{'type': 'text', 'text': data}));
          return;
        }
        if (data is List<int>) {
          onEvent(jsonEncode(<String, Object?>{'type': 'binary', 'bytesBase64': base64Encode(data)}));
          return;
        }
        onEvent(jsonEncode(<String, Object?>{'type': 'text', 'text': '$data'}));
      },
      onDone: () {
        if (_closed) {
          return;
        }
        _closed = true;
        onEvent(
          jsonEncode(<String, Object?>{'type': 'closed', 'code': channel.closeCode, 'reason': channel.closeReason}),
        );
      },
      onError: (Object error) {
        if (_closed) {
          return;
        }
        _closed = true;
        onEvent(jsonEncode(<String, Object?>{'type': 'error', 'message': 'WebSocket 流错误：$error'}));
      },
      cancelOnError: true,
    );
  }

  Future<void> close({required int code, required String reason}) async {
    if (_closed) {
      return;
    }
    _closed = true;
    await _subscription?.cancel();
    try {
      await channel.sink.close(code, reason);
    } on Object catch (error) {
      debugPrint('Angel WebSocket 关闭失败 $handle: $error');
    }
  }
}
