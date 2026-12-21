import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:livepool/core/models/live_message.dart';
import 'package:livepool/shared/platforms/live_danmaku.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'plugin_live_site.dart';

/// 用 Angel Live 插件驱动弹幕。
///
/// 协议是「宿主开门、插件解析」：宿主按 `getDanmaku` 给的 transport 建连，
/// 把打开/收帧/心跳三个时机交给插件（`onDanmakuOpen` / `onDanmakuFrame` /
/// `onDanmakuTick`），插件回一组「要写回的帧」和「解析出的消息」。
/// 平台私有协议（斗鱼 STT、B 站 protobuf、虎牙二进制）全在插件里，这里只做搬运。
class PluginDanmaku implements LiveDanmaku {
  PluginDanmaku({
    required this.invoker,
    this.userIdProvider,
    this.reconnectDelay = const Duration(seconds: 3),
    this.maxReconnects = 3,
  });

  final AngelPluginInvoker invoker;
  final String Function(String roomId)? userIdProvider;
  final Duration reconnectDelay;
  final int maxReconnects;

  @override
  int heartbeatTime = 0;

  bool _connected = false;

  @override
  bool get isConnected => _connected;

  @override
  void markConnected() => _connected = true;

  @override
  void markDisconnected() => _connected = false;

  @override
  Function(LiveMessage msg)? onMessage;
  @override
  Function(String msg)? onReconnect;
  @override
  Function(String msg)? onClose;
  @override
  Function()? onReady;

  String _roomId = '';
  String _connectionId = '';
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _tickTimer;
  Duration _tickInterval = Duration.zero;
  int _generation = 0;
  int _reconnectAttempts = 0;

  @override
  Future start(dynamic args) async {
    final int generation = ++_generation;
    await _teardown();
    _roomId = (args ?? '').toString().trim();
    if (_roomId.isEmpty) {
      onClose?.call('缺少房间号，无法订阅弹幕');
      return;
    }
    markDisconnected();
    await _connect(generation);
  }

  @override
  void heartbeat() {
    // 心跳节奏由插件通过 onDanmakuTick 的 timer 决定，这里不额外发。
  }

  @override
  Future stop() async {
    _generation += 1;
    await _teardown();
    markDisconnected();
  }

  // ---- 建连 ---------------------------------------------------------------

  Future<void> _connect(int generation) async {
    Map<String, Object?> plan;
    try {
      final String raw = await invoker('getDanmaku', <String, Object?>{
        'roomId': _roomId,
        'userId': userIdProvider?.call(_roomId) ?? '',
      });
      final Object? decoded = raw.isEmpty ? null : jsonDecode(raw);
      plan = decoded is Map<String, dynamic> ? decoded : <String, Object?>{};
    } on Object catch (error) {
      if (generation == _generation) {
        onClose?.call('弹幕初始化失败：$error');
      }
      return;
    }
    if (generation != _generation) {
      return;
    }

    final Map<String, Object?> runtime = _asMap(plan['runtime']);
    if ('${runtime['driver'] ?? ''}' != 'plugin_js_v1') {
      // 没有插件驱动器说明这个平台的弹幕不是由 JS 插件实现的，静默降级。
      onClose?.call('该平台插件未提供弹幕驱动');
      return;
    }
    final Map<String, Object?> transport = _asMap(plan['transport']);
    final Map<String, Object?> planArgs = _asMap(plan['args']);
    final String url = '${transport['url'] ?? planArgs['url'] ?? ''}';
    if (url.isEmpty) {
      onClose?.call('插件没有返回弹幕地址');
      return;
    }
    final Map<String, String> headers = <String, String>{
      for (final MapEntry<String, Object?> entry in _asMap(plan['headers']).entries)
        if (entry.value != null) entry.key: '${entry.value}',
    };

    _connectionId = 'pl_${DateTime.now().microsecondsSinceEpoch}_$_roomId';
    try {
      final String sessionRaw = await invoker('createDanmakuSession', <String, Object?>{
        'connectionId': _connectionId,
        'args': <String, Object?>{...planArgs, 'roomId': _roomId, 'url': url},
      });
      if (generation != _generation) {
        return;
      }
      final Object? sessionJson = sessionRaw.isEmpty ? null : jsonDecode(sessionRaw);
      if (sessionJson is Map<String, dynamic>) {
        _applyTimer(_asMap(sessionJson['timer']));
      }
    } on Object catch (error) {
      if (generation == _generation) {
        onClose?.call('弹幕会话创建失败：$error');
      }
      return;
    }

    try {
      final IOWebSocketChannel channel = IOWebSocketChannel.connect(Uri.parse(url), headers: headers);
      _channel = channel;
      await channel.ready;
      if (generation != _generation) {
        return;
      }
      markConnected();
      _reconnectAttempts = 0;
      onReady?.call();
    } on Object catch (error) {
      if (generation != _generation) {
        return;
      }
      _scheduleReconnect(generation, '弹幕连接失败：$error');
      return;
    }

    _subscription = _channel!.stream.listen(
      (Object? data) => _onSocketData(generation, data),
      onDone: () {
        if (generation != _generation) {
          return;
        }
        markDisconnected();
        _scheduleReconnect(generation, '弹幕连接已断开');
      },
      onError: (Object error) {
        if (generation != _generation) {
          return;
        }
        markDisconnected();
        _scheduleReconnect(generation, '弹幕连接出错：$error');
      },
      cancelOnError: true,
    );

    await _invokeDanmaku('onDanmakuOpen', <String, Object?>{'connectionId': _connectionId});
  }

  Future<void> _onSocketData(int generation, Object? data) async {
    if (generation != _generation) {
      return;
    }
    if (data is List<int>) {
      await _invokeDanmaku('onDanmakuFrame', <String, Object?>{
        'connectionId': _connectionId,
        'bytesBase64': base64Encode(data),
      });
      return;
    }
    if (data is String) {
      await _invokeDanmaku('onDanmakuFrame', <String, Object?>{'connectionId': _connectionId, 'text': data});
    }
  }

  Future<void> _invokeDanmaku(String function, Map<String, Object?> payload) async {
    try {
      final String raw = await invoker(function, payload);
      final Object? decoded = raw.isEmpty ? null : jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return;
      }
      await _sendWrites(decoded['writes']);
      _emitMessages(decoded['messages']);
      if (decoded.containsKey('timer')) {
        _applyTimer(_asMap(decoded['timer']));
      }
    } on Object catch (error) {
      debugPrint('Angel 弹幕驱动失败 $function: $error');
    }
  }

  Future<void> _sendWrites(Object? writes) async {
    if (writes is! List) {
      return;
    }
    for (final Object? write in writes) {
      if (write is! Map) {
        continue;
      }
      // 插件用 `kind` 标记帧类型（Angel Live 的写法），老一点的包用 `type`，
      // 两种都认，否则一帧登录包都发不出去。
      final String type = '${write['kind'] ?? write['type'] ?? 'text'}';
      try {
        if (type == 'binary') {
          final String bytes = '${write['bytesBase64'] ?? ''}';
          if (bytes.isEmpty) {
            continue;
          }
          _channel?.sink.add(base64Decode(bytes));
        } else {
          final String text = '${write['text'] ?? ''}';
          if (text.isNotEmpty) {
            _channel?.sink.add(text);
          }
        }
      } on Object catch (error) {
        debugPrint('Angel 弹幕写回失败: $error');
      }
    }
  }

  void _emitMessages(Object? messages) {
    if (messages is! List) {
      return;
    }
    for (final Object? raw in messages) {
      if (raw is! Map) {
        continue;
      }
      final String text = '${raw['text'] ?? ''}';
      if (text.isEmpty) {
        continue;
      }
      final String nickname = '${raw['nickname'] ?? ''}';
      final Object? colorValue = raw['color'];
      final LiveMessageColor color = colorValue is num
          ? LiveMessageColor.numberToColor(colorValue.toInt())
          : LiveMessageColor.white;
      onMessage?.call(
        LiveMessage(
          type: text.startsWith('醒目留言') ? LiveMessageType.superChat : LiveMessageType.chat,
          userName: nickname,
          message: text,
          color: color,
          emotes: _emotesOf(raw),
        ),
      );
    }
  }

  List<LiveEmote> _emotesOf(Map<dynamic, dynamic> message) {
    final Object? segments = message['segments'];
    final List<LiveEmote> emotes = <LiveEmote>[];
    if (segments is List) {
      for (final Object? segment in segments) {
        if (segment is Map && '${segment['type'] ?? ''}' == 'image') {
          final String url = '${segment['url'] ?? ''}';
          if (url.isEmpty) {
            continue;
          }
          emotes.add(LiveEmote(code: '${segment['alt'] ?? '[表情]'}', url: url));
        }
      }
    }
    if (emotes.isEmpty) {
      final Object? image = message['image'];
      if (image is Map) {
        final String url = '${image['url'] ?? ''}';
        if (url.isNotEmpty) {
          emotes.add(LiveEmote(code: '${image['alt'] ?? '[图片]'}', url: url));
        }
      }
    }
    return emotes;
  }

  void _applyTimer(Map<String, Object?> timer) {
    _tickTimer?.cancel();
    _tickTimer = null;
    final String mode = '${timer['mode'] ?? 'off'}';
    final int intervalMs = _asInt(timer['intervalMs']);
    if (mode == 'off' || intervalMs <= 0) {
      _tickInterval = Duration.zero;
      return;
    }
    _tickInterval = Duration(milliseconds: intervalMs);
    final int generation = _generation;
    _tickTimer = Timer.periodic(_tickInterval, (_) {
      if (generation != _generation || !_connected) {
        return;
      }
      unawaited(_invokeDanmaku('onDanmakuTick', <String, Object?>{'connectionId': _connectionId}));
    });
  }

  void _scheduleReconnect(int generation, String reason) {
    if (generation != _generation) {
      return;
    }
    if (_reconnectAttempts >= maxReconnects) {
      onClose?.call(reason);
      return;
    }
    _reconnectAttempts += 1;
    onReconnect?.call('$reason，正在重连（$_reconnectAttempts/$maxReconnects）');
    unawaited(_teardown());
    Timer(reconnectDelay, () {
      if (generation != _generation) {
        return;
      }
      unawaited(_connect(generation));
    });
  }

  Future<void> _teardown() async {
    _tickTimer?.cancel();
    _tickTimer = null;
    _tickInterval = Duration.zero;
    final StreamSubscription<dynamic>? subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
    final WebSocketChannel? channel = _channel;
    _channel = null;
    if (channel != null) {
      try {
        await channel.sink.close();
      } on Object catch (error) {
        debugPrint('Angel 弹幕关闭失败: $error');
      }
    }
    if (_connectionId.isNotEmpty) {
      final String connectionId = _connectionId;
      _connectionId = '';
      try {
        await invoker('destroyDanmakuSession', <String, Object?>{'connectionId': connectionId});
      } on Object catch (error) {
        debugPrint('Angel 弹幕会话回收失败: $error');
      }
    }
  }
}

Map<String, Object?> _asMap(Object? value) {
  if (value is Map<String, dynamic>) {
    return value;
  }
  if (value is Map) {
    return value.map<String, Object?>((Object? key, Object? item) => MapEntry<String, Object?>('$key', item));
  }
  return const <String, Object?>{};
}

int _asInt(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.round();
  }
  if (value is String) {
    return int.tryParse(value.trim()) ?? 0;
  }
  return 0;
}
