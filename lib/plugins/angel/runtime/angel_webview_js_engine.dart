import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'plugin_session.dart';

/// Runs Angel plugin JavaScript in the app's existing headless WebView.
///
/// The reference app uses `flutter_js` (QuickJS/JavaScriptCore), which has no
/// HarmonyOS implementation. The vendored InAppWebView has a HarmonyOS
/// headless implementation, so the Angel bridge can use the system WebView JS
/// engine without adding an unsupported native plugin to the HAP.
class AngelWebViewJsEngine implements AngelJsEngine {
  AngelWebViewJsEngine({this.callTimeout = const Duration(seconds: 60)});

  final Duration callTimeout;

  HeadlessInAppWebView? _webView;
  InAppWebViewController? _controller;
  Future<void>? _startFuture;
  Future<void> Function(String id, String method, String argsJson)? _hostCallHandler;
  final Map<String, Completer<String>> _pendingCalls = <String, Completer<String>>{};
  int _tokenSeq = 0;
  bool _disposed = false;
  Timer? _pollTimer;
  bool _draining = false;

  @override
  void setHostCallHandler(Future<void> Function(String id, String method, String argsJson) handler) {
    _hostCallHandler = handler;
  }

  Future<void> _ensureStarted() => _startFuture ??= _start();

  Future<void> _start() async {
    _ensureAlive();
    final Completer<void> ready = Completer<void>();
    final HeadlessInAppWebView webView = HeadlessInAppWebView(
      initialSize: const Size(1, 1),
      initialData: InAppWebViewInitialData(
        data: '<!doctype html><html><head><meta charset="utf-8"></head><body></body></html>',
      ),
      initialSettings: InAppWebViewSettings(javaScriptEnabled: true, javaScriptCanOpenWindowsAutomatically: false),
      onWebViewCreated: (InAppWebViewController controller) {
        _controller = controller;
        controller.addJavaScriptHandler(handlerName: 'angelRuntimeMessage', callback: _onBridgeMessage);
      },
      onLoadStop: (InAppWebViewController controller, WebUri? url) {
        if (!ready.isCompleted) ready.complete();
      },
      onReceivedError: (InAppWebViewController controller, WebResourceRequest request, WebResourceError error) {
        if (!ready.isCompleted) {
          ready.completeError(StateError('Angel JS WebView failed to load: ${error.description}'));
        }
      },
      onConsoleMessage: (InAppWebViewController controller, ConsoleMessage message) {
        if (kDebugMode) debugPrint('[Angel JS] ${message.message}');
      },
    );
    _webView = webView;
    try {
      await webView.run();
      await ready.future.timeout(const Duration(seconds: 15));
      await _eval(_sendMessageBridge);
      await _eval(_prologue);
      _schedulePoll();
    } on Object {
      await webView.dispose();
      rethrow;
    }
  }

  @override
  Future<void> execute(String source, {String sourceName = '<angel-plugin>'}) async {
    _ensureAlive();
    await _ensureStarted();
    final String safeSourceName = sourceName.replaceAll(RegExp(r'[\r\n]'), '_');
    final String sourceWithUrl = '$source\n//# sourceURL=$safeSourceName';
    final Object? result = await _eval('''(() => {
      try {
        globalThis.eval(${jsonEncode(sourceWithUrl)});
        return '';
      } catch (error) {
        return '__ANGEL_EVAL_ERROR__' + String(error && error.stack ? error.stack : error);
      }
    })()''');
    if (result is String && result.startsWith('__ANGEL_EVAL_ERROR__')) {
      throw AngelPluginException(
        code: 'JS_ERROR',
        message: '脚本执行失败（$sourceName）：${result.substring('__ANGEL_EVAL_ERROR__'.length)}',
      );
    }
  }

  @override
  Future<Object?> evaluate(String expression) async {
    _ensureAlive();
    await _ensureStarted();
    return _eval(expression);
  }

  @override
  Future<String> callPlugin(String function, String payloadJson) async {
    _ensureAlive();
    await _ensureStarted();
    _tokenSeq += 1;
    final String token = 'call_$_tokenSeq';
    final Completer<String> completer = Completer<String>();
    _pendingCalls[token] = completer;
    try {
      final Object? result;
      try {
        // evaluateJavascript 自己在鸿蒙上也可能迟迟不回（WebView 主线程被占时），
        // 那样超时连计时都开始不了，界面就一直转圈，所以整段调用都要有超时兜底。
        result = await _eval(
          '__lpInvokePlugin(${jsonEncode(function)}, ${jsonEncode(payloadJson)}, ${jsonEncode(token)})',
        ).timeout(callTimeout);
      } on TimeoutException {
        throw AngelPluginException(code: 'TIMEOUT', message: '插件调用超时（${callTimeout.inSeconds}s）：$function');
      }
      if (result is String && result.startsWith('__ANGEL_EVAL_ERROR__')) {
        throw AngelPluginException(code: 'JS_ERROR', message: result);
      }
      _schedulePoll();
      return await completer.future.timeout(
        callTimeout,
        onTimeout: () =>
            throw AngelPluginException(code: 'TIMEOUT', message: '插件调用超时（${callTimeout.inSeconds}s）：$function'),
      );
    } finally {
      _pendingCalls.remove(token);
    }
  }

  @override
  Future<void> settle(String callId, {required bool ok, String? payloadJson}) async {
    if (_disposed) return;
    await _ensureStarted();
    await _eval('__lpSettle(${jsonEncode(callId)}, ${ok ? 'true' : 'false'}, ${jsonEncode(payloadJson ?? 'null')})');
  }

  @override
  Future<void> pushWsEvent(String handle, String eventJson) async {
    if (_disposed) return;
    await _ensureStarted();
    await _eval('__lpWsEvent(${jsonEncode(handle)}, ${jsonEncode(eventJson)})');
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _pollTimer?.cancel();
    _pollTimer = null;
    for (final Completer<String> completer in _pendingCalls.values) {
      if (!completer.isCompleted) {
        completer.completeError(AngelPluginException(code: 'DISPOSED', message: '插件会话已关闭'));
      }
    }
    _pendingCalls.clear();
    final HeadlessInAppWebView? webView = _webView;
    if (webView != null) {
      try {
        await webView.dispose();
      } on Object catch (error) {
        debugPrint('Angel WebView 引擎释放失败: $error');
      }
    }
    _controller = null;
  }

  Object? _onBridgeMessage(List<dynamic> args) {
    if (_disposed || args.length < 2) return null;
    _dispatchMessage('${args[0]}', '${args[1]}');
    return null;
  }

  /// 空闲时拉得慢一点，有调用在等结果时拉得勤一点，避免空转打扰 WebView。
  void _schedulePoll() {
    if (_disposed) return;
    _pollTimer?.cancel();
    final Duration interval = _pendingCalls.isEmpty
        ? const Duration(milliseconds: 400)
        : const Duration(milliseconds: 50);
    _pollTimer = Timer(interval, () {
      unawaited(_drainBridgeMessages());
    });
  }

  /// 从 JS 侧队列里取走消息。
  ///
  /// 鸿蒙的 Headless WebView 不保证 JavaScriptProxy 可用（CEF 只会打
  /// `native proxy object not found` 然后丢掉消息），那样插件调用永远等不到结果，
  /// 界面就一直转圈。走队列轮询只依赖 evaluateJavascript 的返回值。
  Future<void> _drainBridgeMessages() async {
    if (_disposed || _draining) return;
    final InAppWebViewController? controller = _controller;
    if (controller == null) return;
    _draining = true;
    try {
      final Object? raw = await controller.evaluateJavascript(source: '__lpDrainOutbox()');
      if (raw is String && raw.isNotEmpty) {
        final Object? decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final Object? item in decoded) {
            if (item is List && item.length >= 2) {
              _dispatchMessage('${item[0]}', '${item[1]}');
            }
          }
        }
      }
    } on Object catch (error) {
      if (kDebugMode) debugPrint('[Angel JS] 拉取桥接消息失败: $error');
    } finally {
      _draining = false;
      _schedulePoll();
    }
  }

  void _dispatchMessage(String channel, String payloadJson) {
    if (_disposed) return;
    Object? decoded;
    try {
      decoded = jsonDecode(payloadJson);
    } on FormatException {
      return;
    }
    if (decoded is! List) return;

    if (channel == 'angelHostCall' && decoded.length >= 3) {
      final Future<void> Function(String, String, String)? handler = _hostCallHandler;
      if (handler == null) return;
      final String id = '${decoded[0]}';
      final String method = '${decoded[1]}';
      final String argsJson = '${decoded[2]}';
      Future<void>.microtask(() async {
        try {
          await handler(id, method, argsJson);
        } on Object catch (error, stackTrace) {
          debugPrint('Angel 插件宿主调用失败 $method: $error\n$stackTrace');
        }
      });
    } else if (channel == 'angelEngineResolve' && decoded.length >= 3) {
      final Completer<String>? completer = _pendingCalls['${decoded[0]}'];
      if (completer == null) return;
      final bool ok = decoded[1] == true;
      final String payload = '${decoded[2]}';
      Future<void>.microtask(() {
        if (completer.isCompleted) return;
        if (ok) {
          completer.complete(payload);
        } else {
          completer.completeError(_errorFromPayload(payload));
        }
      });
    }
  }

  Future<Object?> _eval(String script) async {
    final InAppWebViewController? controller = _controller;
    if (controller == null) throw StateError('Angel JS WebView is not ready');
    return controller.evaluateJavascript(source: script);
  }

  void _ensureAlive() {
    if (_disposed) throw AngelPluginException(code: 'DISPOSED', message: '插件会话已关闭');
  }

  AngelPluginException _errorFromPayload(String payload) {
    try {
      final Object? decoded = jsonDecode(payload);
      if (decoded is Map<String, dynamic>) {
        return AngelPluginException(
          code: '${decoded['code'] ?? 'PLUGIN_ERROR'}',
          message: '${decoded['message'] ?? ''}',
          context: decoded['context'] is Map<String, dynamic>
              ? decoded['context'] as Map<String, dynamic>
              : const <String, Object?>{},
        );
      }
    } on FormatException {
      // Fall through and retain the plugin's original message.
    }
    return AngelPluginException(code: 'PLUGIN_ERROR', message: payload);
  }

  static const String _sendMessageBridge = '''
    // 鸿蒙 Headless WebView 的 JavaScriptProxy 不稳（CEF 只报
    // "native proxy object not found" 就把消息丢掉），所以 JS 侧只排队，
    // 由 Dart 定时调用 __lpDrainOutbox 取走，只依赖 evaluateJavascript 的返回值。
    globalThis.__lpOutbox = globalThis.__lpOutbox || [];
    globalThis.sendMessage = function (channel, message) {
      globalThis.__lpOutbox.push([String(channel), String(message)]);
    };
    globalThis.__lpDrainOutbox = function () {
      var queue = globalThis.__lpOutbox || [];
      if (queue.length === 0) {
        return '';
      }
      globalThis.__lpOutbox = [];
      return JSON.stringify(queue);
    };
  ''';

  static const String _prologue = '''
    function post(channel, payload) {
      sendMessage(channel, JSON.stringify(payload));
    }
    globalThis.__lpHostCall = function (id, method, argsJson) {
      post('angelHostCall', [String(id), String(method), String(argsJson == null ? '{}' : argsJson)]);
    };
    globalThis.__lpEngineResolve = function (token, ok, payloadJson) {
      post('angelEngineResolve', [String(token), ok === true, String(payloadJson == null ? 'null' : payloadJson)]);
    };
    globalThis.__lpBridgeReady = true;
  ''';
}
