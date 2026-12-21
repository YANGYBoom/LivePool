import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;

// 模块内部相对导入。
import '../model/loaded_plugin.dart';
import 'host_contract.dart';

/// 插件抛出的结构化错误。
///
/// 插件用 `Host.raise(code, message, context)` 表达业务失败（例如未登录、
/// 平台限流）。这类错误要在界面上原样呈现，不能当成「插件坏了」。
class AngelPluginException implements Exception {
  AngelPluginException({required this.code, required this.message, this.context = const <String, Object?>{}});

  final String code;
  final String message;
  final Map<String, Object?> context;

  bool get isUnsupported => code == 'UNSUPPORTED';

  @override
  String toString() => 'AngelPluginException($code: $message)';
}

/// 一个插件包的运行期会话：加载脚本、注入宿主能力、调用导出函数。
///
/// 引擎实现放在具体平台（Android 用 QuickJS，iOS/macOS 用 JavaScriptCore），
/// 这一层只管协议，不关心引擎。
class AngelPluginSession {
  AngelPluginSession({
    required this.plugin,
    required this.engine,
    required this.hostDelegate,
    this.capabilities = const AngelHostCapabilities(),
  });

  final LoadedPlugin plugin;
  final AngelJsEngine engine;
  final AngelHostDelegate hostDelegate;

  /// 能力位。没实现的能力必须显式关掉，插件会据此降级而不是直接崩。
  final AngelHostCapabilities capabilities;

  bool _started = false;
  Future<void>? _startFuture;

  Future<void> start() {
    if (_started) {
      return Future<void>.value();
    }
    // 关注页启动刷新会并发调用同一插件：首个调用还在启动 JS 会话时，
    // 其余调用必须等同一次启动，不能各自重跑 bootstrap / 入口脚本。
    final Future<void>? pending = _startFuture;
    if (pending != null) {
      return pending;
    }
    late final Future<void> operation;
    operation = _startInternal().then(
      (_) => _started = true,
      onError: (Object error, StackTrace stackTrace) {
        if (identical(_startFuture, operation)) _startFuture = null;
        Error.throwWithStackTrace(error, stackTrace);
      },
    );
    _startFuture = operation;
    return operation;
  }

  Future<void> _startInternal() async {
    engine.setHostCallHandler(_dispatchHostCall);
    final String bootstrap = await rootBundle.loadString('lib/plugins/angel/runtime/bootstrap.js');
    await engine.execute(bootstrap, sourceName: 'bootstrap.js');
    await engine.evaluate('__lpSetCapabilities(${jsonEncode(capabilities.toJson())})');
    await engine.evaluate('__lpSetPreloads(${jsonEncode(plugin.manifest.preloadScripts)})');
    for (final File script in plugin.preloadFiles) {
      await engine.execute(await script.readAsString(), sourceName: script.path);
    }
    await engine.execute(await plugin.entryFile.readAsString(), sourceName: plugin.manifest.entry);
  }

  /// 调用插件导出函数，结果为原始 JSON 字符串。
  Future<String> callRaw(String function, Map<String, Object?> payload) async {
    await start();
    return engine.callPlugin(function, jsonEncode(payload));
  }

  Future<T> call<T>(String function, Map<String, Object?> payload, T Function(Object? json) parse) async {
    final String raw = await callRaw(function, payload);
    return parse(raw.isEmpty ? null : jsonDecode(raw));
  }

  /// 把 cookie 灌进 JS 侧，供 `Host.session.getCookieHeader` 同步读取。
  Future<void> setSessionCookies(Map<String, String> byPlatformId) async {
    await engine.evaluate('__lpSetSession(${jsonEncode(byPlatformId)})');
  }

  Future<void> dispose() async {
    await hostDelegate.closeAllSessions();
    await engine.dispose();
  }

  Future<void> _dispatchHostCall(String id, String method, String argsJson) async {
    Map<String, Object?> args = const <String, Object?>{};
    if (argsJson.isNotEmpty) {
      final Object? decoded = jsonDecode(argsJson);
      if (decoded is Map<String, dynamic>) {
        args = decoded;
      }
    }
    AngelHostResult result;
    if (!AngelHostMethods.asyncMethods.contains(method)) {
      result = AngelHostResult.failure(code: 'UNSUPPORTED', message: '宿主不支持异步方法 $method');
    } else {
      try {
        result = await hostDelegate.invoke(method, args);
      } on AngelPluginException catch (error) {
        result = AngelHostResult.failure(code: error.code, message: error.message, context: error.context);
      } on Object catch (error) {
        result = AngelHostResult.failure(code: 'HOST_ERROR', message: error.toString());
      }
    }
    if (result.isSuccess) {
      await engine.settle(id, ok: true, payloadJson: jsonEncode(result.value));
    } else {
      await engine.settle(
        id,
        ok: false,
        payloadJson: jsonEncode(<String, Object?>{
          'code': result.errorCode,
          'message': result.errorMessage,
          'context': result.errorContext ?? const <String, Object?>{},
        }),
      );
    }
  }
}

/// 宿主能力位。默认全关，按里程碑逐个打开。
class AngelHostCapabilities {
  const AngelHostCapabilities({
    this.loginTransaction = false,
    this.loginChallengeProtocol = 0,
    this.loginChallengePush = false,
  });

  final bool loginTransaction;
  final int loginChallengeProtocol;
  final bool loginChallengePush;

  Map<String, Object?> toJson() => <String, Object?>{
    'loginTransaction': loginTransaction,
    'loginChallengeProtocol': loginChallengeProtocol,
    'loginChallengePush': loginChallengePush,
  };
}

/// 具体 JS 引擎需要实现的接口。
///
/// 约定：
/// - [execute] 同步执行一段脚本，出错立即抛出；
/// - [callPlugin] 调 `LiveParsePlugin[function](payload)`，把返回值和异常都转成
///   JSON 字符串 / [AngelPluginException]；
/// - [setHostCallHandler] 之后，引擎必须把 JS 侧 `__lpHostCall(id, method, args)`
///   的调用转给这个处理器，并在处理器完成后调用 [settle]；
/// - [pushWsEvent] 对应 JS 侧的 `__lpWsEvent(handle, eventJson)`。
abstract interface class AngelJsEngine {
  void setHostCallHandler(Future<void> Function(String id, String method, String argsJson) handler);

  Future<void> execute(String source, {String sourceName});

  Future<Object?> evaluate(String expression);

  Future<String> callPlugin(String function, String payloadJson);

  Future<void> settle(String callId, {required bool ok, String? payloadJson});

  Future<void> pushWsEvent(String handle, String eventJson);

  Future<void> dispose();
}
