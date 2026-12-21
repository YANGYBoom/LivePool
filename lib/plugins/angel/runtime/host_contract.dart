/// 宿主 ↔ 插件之间的调用契约。
///
/// 只保留当前 11 个真实插件包实际用到的能力。新增能力时先确认插件里有没有
/// 调用点，避免造出一堆没人用的宿主函数。
abstract final class AngelHostMethods {
  /// 异步：发起一次 HTTP 请求，返回 `{status, statusCode, bodyText, url, headers}`。
  static const String httpRequest = 'http.request';

  /// 异步：建立 WebSocket，返回 `{handle}`；后续事件通过宿主推给插件。
  static const String wsOpen = 'ws.open';

  /// 异步：发送一帧（文本或二进制）。
  static const String wsSend = 'ws.send';

  /// 异步：关闭连接。
  static const String wsClose = 'ws.close';

  /// 异步：把 WebView 登录事务里拿到的 Set-Cookie 回灌到会话罐。
  static const String sessionSeedTransactionCookies = 'session.seedTransactionCookies';

  /// 异步：插件日志，只在开发者面板里展示。
  static const String log = 'log';

  /// 同步能力不进这条通道：`crypto.md5`、`crypto.base64Decode`、
  /// `session.getCookieHeader`、`time.nowMillis`、`runtime.inflate*`、
  /// `capabilities` 都由 bootstrap.js 在 JS 侧直接给出。原因是插件在普通函数
  /// 里同步调用它们，而 Dart 无法同步回调进 JS 上下文。
  static const Set<String> asyncMethods = <String>{
    httpRequest,
    wsOpen,
    wsSend,
    wsClose,
    sessionSeedTransactionCookies,
    log,
  };
}

/// 宿主对一次插件调用的处理结果。
class AngelHostResult {
  const AngelHostResult.success(this.value) : errorCode = null, errorMessage = null, errorContext = null;

  const AngelHostResult.failure({required String code, required String message, Map<String, Object?>? context})
    : value = const <String, Object?>{},
      errorCode = code,
      errorMessage = message,
      errorContext = context;

  final Object? value;
  final String? errorCode;
  final String? errorMessage;
  final Map<String, Object?>? errorContext;

  bool get isSuccess => errorCode == null;
}

/// 宿主实现方（Dart 侧）需要提供的异步能力。
abstract interface class AngelHostDelegate {
  Future<AngelHostResult> invoke(String method, Map<String, Object?> args);

  /// 插件通过 `Host.ws.open` 拿到的会话句柄，由宿主在收到事件时回调。
  Future<void> closeAllSessions();
}
