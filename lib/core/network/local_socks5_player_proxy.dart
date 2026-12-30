import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:livepool/core/network/proxy_http_client.dart';
import 'package:livepool/core/network/proxy_routing.dart';

/// Loopback HTTP proxy that forwards native player traffic through an upstream
/// SOCKS5 proxy (including username/password authentication).
///
/// media_kit/mpv only accepts an HTTP proxy URL in `http-proxy`, so a SOCKS5
/// player proxy is exposed to the kernel as `http://127.0.0.1:<port>`.
class LocalSocks5PlayerProxy {
  LocalSocks5PlayerProxy._();

  static final LocalSocks5PlayerProxy instance = LocalSocks5PlayerProxy._();

  ServerSocket? _server;
  String? _key;
  Future<void> _pending = Future<void>.value();

  String get url {
    final port = _server?.port;
    return port == null ? '' : 'http://127.0.0.1:$port';
  }

  Future<void> configure(ProxyConfig config) {
    final key = config.usable && config.isSocks5
        ? '${config.normalizedHost}:${config.port}:${config.username}:${config.password}'
        : '';
    _pending = _pending.then((_) => _apply(config, key));
    return _pending;
  }

  Future<void> _apply(ProxyConfig config, String key) async {
    if (key.isEmpty) {
      await _stop();
      return;
    }
    if (_server != null && _key == key) return;
    await _stop();
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0, shared: false);
    _server = server;
    _key = key;
    server.listen((client) => unawaited(_handle(client, config)));
  }

  Future<void> _stop() async {
    final server = _server;
    _server = null;
    _key = null;
    await server?.close();
  }

  Future<void> _handle(Socket client, ProxyConfig config) async {
    final reader = Socks5Reader(client);
    try {
      client.setOption(SocketOption.tcpNoDelay, true);
      final header = await reader.readUntilHeader();
      final headerText = latin1.decode(header);
      final lines = headerText.split('\r\n');
      final requestLine = lines.first.split(' ');
      if (requestLine.length < 3) throw const HttpException('Malformed proxy request');
      final method = requestLine[0].toUpperCase();
      final target = requestLine[1];

      late String host;
      late int port;
      late List<int> initialToUpstream;

      if (method == 'CONNECT') {
        final parsed = _parseHostPort(target);
        host = parsed.$1;
        port = parsed.$2;
        final tunnel = await openSocks5Tunnel(config, host, port);
        client.add(utf8.encode('HTTP/1.1 200 Connection Established\r\n\r\n'));
        await client.flush();
        initialToUpstream = reader.takeRemaining();
        tunnel.attachReader(reader, client, initialToUpstream: initialToUpstream);
        return;
      }

      final uri = Uri.parse(target);
      host = uri.host;
      port = uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
      final tunnel = await openSocks5Tunnel(config, host, port);
      final path = uri.hasQuery
          ? '${uri.path.isEmpty ? '/' : uri.path}?${uri.query}'
          : (uri.path.isEmpty ? '/' : uri.path);
      final rewritten = StringBuffer('$method $path ${requestLine[2]}\r\n');
      for (final line in lines.skip(1)) {
        if (line.isEmpty) break;
        final lower = line.toLowerCase();
        if (lower.startsWith('proxy-connection:') || lower.startsWith('proxy-authorization:')) continue;
        if (lower.startsWith('connection:')) continue;
        rewritten.write('$line\r\n');
      }
      rewritten.write('Connection: close\r\n\r\n');
      initialToUpstream = <int>[...utf8.encode(rewritten.toString()), ...reader.takeRemaining()];
      tunnel.attachReader(reader, client, initialToUpstream: initialToUpstream);
    } catch (_) {
      try {
        client.add(utf8.encode('HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n'));
        await client.flush();
      } catch (_) {}
      client.destroy();
      unawaited(reader.cancel());
    }
  }

  static (String, int) _parseHostPort(String value) {
    if (value.startsWith('[')) {
      final end = value.indexOf(']');
      if (end < 0 || end + 2 > value.length || value[end + 1] != ':') {
        throw const HttpException('Invalid CONNECT target');
      }
      return (value.substring(1, end), int.parse(value.substring(end + 2)));
    }
    final colon = value.lastIndexOf(':');
    if (colon <= 0) throw const HttpException('Invalid CONNECT target');
    return (value.substring(0, colon), int.parse(value.substring(colon + 1)));
  }
}
