import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:livepool/core/network/proxy_routing.dart';

typedef ProxyConfigResolver = ProxyConfig Function(Uri uri);

/// Applies proxy settings (HTTP / SOCKS5 + optional username/password) to a
/// `dart:io` [HttpClient].
///
/// `dart:io` only understands HTTP proxy directives in `findProxy`; SOCKS5 is
/// therefore tunnelled through a loopback socket pair created inside
/// `connectionFactory`. HTTP proxy credentials are supplied through the
/// standard 407 challenge callback so HTTPS CONNECT tunnels authenticate too.
void applyProxyToHttpClient(
  HttpClient client,
  ProxyConfigResolver resolve, {
  bool Function(Uri uri)? bypass,
  bool Function(X509Certificate certificate)? onBadCertificate,
}) {
  ProxyConfig? lastHttpProxy;
  String? addedCredentialsKey;

  ProxyConfig configFor(Uri uri) {
    if (bypass?.call(uri) == true) return const ProxyConfig();
    final config = resolve(uri);
    return config.usable ? config : const ProxyConfig();
  }

  client.findProxy = (uri) {
    final config = configFor(uri);
    if (config.usable && !config.isSocks5) {
      lastHttpProxy = config;
      if (config.hasCredentials) {
        final key = '${config.normalizedHost}:${config.port}:${config.username}:${config.password}';
        if (key != addedCredentialsKey) {
          addedCredentialsKey = key;
          client.addProxyCredentials(
            config.normalizedHost,
            config.port,
            '',
            HttpClientBasicCredentials(config.username, config.password),
          );
        }
      }
      return buildProxyDirectiveFromConfig(config);
    }
    return 'DIRECT';
  };

  client.authenticateProxy = (host, port, scheme, realm) async {
    final config = lastHttpProxy;
    if (config == null || !config.hasCredentials) return false;
    if (normalizeProxyHost(host) != config.normalizedHost || port != config.port) return false;
    client.addProxyCredentials(host, port, realm ?? '', HttpClientBasicCredentials(config.username, config.password));
    return true;
  };

  client.connectionFactory = (uri, proxyHost, proxyPort) async {
    // HTTP proxy: HttpClient owns CONNECT and TLS after receiving this socket.
    if (proxyHost != null && proxyPort != null) {
      final socketFuture = Socket.connect(proxyHost, proxyPort, timeout: const Duration(seconds: 15));
      return ConnectionTask.fromSocket(socketFuture, () {
        unawaited(socketFuture.then((socket) => socket.destroy(), onError: (_) {}));
      });
    }
    final config = configFor(uri);
    if (config.usable && config.isSocks5) {
      return _openSocks5Tunnel(uri, config, onBadCertificate: onBadCertificate);
    }
    return _openDirect(uri, onBadCertificate: onBadCertificate);
  };
}

Future<ConnectionTask<Socket>> _openDirect(
  Uri uri, {
  bool Function(X509Certificate certificate)? onBadCertificate,
}) async {
  final socket = await Socket.connect(uri.host, uri.port, timeout: const Duration(seconds: 20));
  socket.setOption(SocketOption.tcpNoDelay, true);
  if (uri.scheme != 'https') {
    return ConnectionTask.fromSocket(Future<Socket>.value(socket), () => socket.destroy());
  }
  final secure = await SecureSocket.secure(
    socket,
    host: uri.host,
    context: SecurityContext.defaultContext,
    onBadCertificate: onBadCertificate,
  );
  return ConnectionTask.fromSocket(Future<Socket>.value(secure), () => secure.destroy());
}

Future<ConnectionTask<Socket>> _openSocks5Tunnel(
  Uri uri,
  ProxyConfig config, {
  bool Function(X509Certificate certificate)? onBadCertificate,
}) async {
  final tunnel = await openSocks5Tunnel(config, uri.host, uri.port);
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0, shared: false);
  Socket? returned;
  Socket? serverSide;
  try {
    final accepted = server.first;
    returned = await Socket.connect(InternetAddress.loopbackIPv4, server.port, timeout: const Duration(seconds: 5));
    returned.setOption(SocketOption.tcpNoDelay, true);
    serverSide = await accepted;
    serverSide.setOption(SocketOption.tcpNoDelay, true);
    await server.close();

    tunnel.attach(serverSide);

    void cancel() {
      returned?.destroy();
      serverSide?.destroy();
      tunnel.destroy();
    }

    Socket clientSocket = returned;
    if (uri.scheme == 'https') {
      clientSocket = await SecureSocket.secure(
        returned,
        host: uri.host,
        context: SecurityContext.defaultContext,
        onBadCertificate: onBadCertificate,
      );
    }
    return ConnectionTask.fromSocket(Future<Socket>.value(clientSocket), cancel);
  } catch (error) {
    returned?.destroy();
    serverSide?.destroy();
    tunnel.destroy();
    await server.close();
    rethrow;
  }
}

/// Opens a SOCKS5 tunnel (including optional username/password auth) to the
/// target and returns the live upstream socket plus its unread stream buffer.
Future<Socks5Tunnel> openSocks5Tunnel(ProxyConfig config, String targetHost, int targetPort) async {
  final upstream = await Socket.connect(config.normalizedHost, config.port, timeout: const Duration(seconds: 15));
  upstream.setOption(SocketOption.tcpNoDelay, true);
  final reader = Socks5Reader(upstream);
  try {
    await _socks5Handshake(upstream, reader, config, targetHost, targetPort);
  } catch (_) {
    upstream.destroy();
    await reader.cancel();
    rethrow;
  }
  return Socks5Tunnel._(upstream, reader);
}

class Socks5Tunnel {
  Socks5Tunnel._(this._upstream, this._reader);

  final Socket _upstream;
  final Socks5Reader _reader;

  /// Pipes [peer] <-> upstream. Any bytes already read from the upstream during
  /// the SOCKS handshake are flushed to [peer] first.
  void attach(Socket peer, {List<int> initialToUpstream = const <int>[]}) {
    if (initialToUpstream.isNotEmpty) _upstream.add(initialToUpstream);
    final leftover = _reader.takeRemaining();
    if (leftover.isNotEmpty) peer.add(leftover);
    unawaited(() async {
      try {
        while (await _reader.moveNext()) {
          peer.add(_reader.current);
        }
        await peer.flush();
        await peer.close();
      } catch (_) {
        peer.destroy();
      }
    }());
    peer.listen(
      (data) => _upstream.add(data),
      onDone: () => _upstream.close(),
      onError: (Object _) => _upstream.destroy(),
      cancelOnError: true,
    );
  }

  /// Like [attach], but the peer stream has already been subscribed by
  /// [peerReader] (for example to parse an HTTP proxy request header).
  void attachReader(Socks5Reader peerReader, Socket peer, {List<int> initialToUpstream = const <int>[]}) {
    if (initialToUpstream.isNotEmpty) _upstream.add(initialToUpstream);
    final leftover = _reader.takeRemaining();
    if (leftover.isNotEmpty) peer.add(leftover);
    unawaited(() async {
      try {
        while (await peerReader.moveNext()) {
          _upstream.add(peerReader.current);
        }
        await _upstream.flush();
        await _upstream.close();
      } catch (_) {
        _upstream.destroy();
      }
    }());
    unawaited(() async {
      try {
        while (await _reader.moveNext()) {
          peer.add(_reader.current);
        }
        await peer.flush();
        await peer.close();
      } catch (_) {
        peer.destroy();
      }
    }());
  }

  void destroy() {
    _upstream.destroy();
    unawaited(_reader.cancel());
  }
}

Future<void> _socks5Handshake(
  Socket upstream,
  Socks5Reader reader,
  ProxyConfig config,
  String targetHost,
  int targetPort,
) async {
  final hostBytes = utf8.encode(targetHost);
  if (hostBytes.isEmpty || hostBytes.length > 255) {
    throw const SocketException('SOCKS5 target host name is invalid');
  }
  final usernameBytes = utf8.encode(config.username);
  final passwordBytes = utf8.encode(config.password);
  if (usernameBytes.length > 255 || passwordBytes.length > 255) {
    throw const SocketException('SOCKS5 credentials are too long');
  }

  final hasCredentials = config.hasCredentials;
  upstream.add(hasCredentials ? <int>[0x05, 0x02, 0x00, 0x02] : <int>[0x05, 0x01, 0x00]);
  await upstream.flush();
  final greeting = await reader.readExact(2);
  if (greeting[0] != 0x05) throw const SocketException('SOCKS5 proxy protocol mismatch');
  final method = greeting[1];
  if (method == 0xFF) throw const SocketException('SOCKS5 proxy rejected authentication methods');
  if (method == 0x02) {
    if (!hasCredentials) throw const SocketException('SOCKS5 proxy requires a username and password');
    upstream.add(<int>[0x01, usernameBytes.length, ...usernameBytes, passwordBytes.length, ...passwordBytes]);
    await upstream.flush();
    final authReply = await reader.readExact(2);
    if (authReply[0] != 0x01 || authReply[1] != 0x00) {
      throw const SocketException('SOCKS5 username or password was rejected');
    }
  } else if (method != 0x00) {
    throw SocketException('SOCKS5 proxy chose unsupported auth method $method');
  }

  upstream.add(<int>[
    0x05,
    0x01,
    0x00,
    0x03,
    hostBytes.length,
    ...hostBytes,
    (targetPort >> 8) & 0xFF,
    targetPort & 0xFF,
  ]);
  await upstream.flush();
  final head = await reader.readExact(4);
  if (head[0] != 0x05) throw const SocketException('SOCKS5 proxy protocol mismatch');
  if (head[1] != 0x00) {
    throw SocketException('SOCKS5 proxy could not connect to $targetHost:$targetPort (reply ${head[1]})');
  }
  final addressType = head[3];
  final remaining = switch (addressType) {
    0x01 => 4 + 2,
    0x03 => 0, // read length byte first below
    0x04 => 16 + 2,
    _ => throw SocketException('SOCKS5 proxy returned unknown address type $addressType'),
  };
  if (addressType == 0x03) {
    final length = (await reader.readExact(1))[0];
    await reader.readExact(length + 2);
  } else {
    await reader.readExact(remaining);
  }
}

class Socks5Reader {
  Socks5Reader(this._socket) : _iterator = StreamIterator<List<int>>(_socket);

  final Socket _socket;
  final StreamIterator<List<int>> _iterator;
  List<int> _chunk = const <int>[];
  int _offset = 0;

  Future<bool> moveNext() async {
    while (_offset >= _chunk.length) {
      final hasNext = await _iterator.moveNext();
      if (!hasNext) return false;
      _chunk = _iterator.current;
      _offset = 0;
    }
    return true;
  }

  List<int> get current {
    final rest = _chunk.sublist(_offset);
    _offset = _chunk.length;
    return rest;
  }

  List<int> takeRemaining() {
    if (_offset >= _chunk.length) return const <int>[];
    final rest = _chunk.sublist(_offset);
    _offset = _chunk.length;
    return rest;
  }

  Future<List<int>> readExact(int count) async {
    final builder = BytesBuilder();
    while (builder.length < count) {
      if (_offset >= _chunk.length) {
        final hasNext = await _iterator.moveNext();
        if (!hasNext) throw const SocketException('SOCKS5 proxy closed the connection');
        _chunk = _iterator.current;
        _offset = 0;
        continue;
      }
      final take = min(count - builder.length, _chunk.length - _offset);
      builder.add(_chunk.sublist(_offset, _offset + take));
      _offset += take;
    }
    return builder.takeBytes();
  }

  /// Reads bytes until the CRLFCRLF HTTP header terminator (consumed, not
  /// returned) and keeps any trailing payload buffered for later pumping.
  Future<List<int>> readUntilHeader() async {
    final out = <int>[];
    while (true) {
      if (_offset >= _chunk.length) {
        final hasNext = await _iterator.moveNext();
        if (!hasNext) throw const HttpException('Client closed before header');
        _chunk = _iterator.current;
        _offset = 0;
        continue;
      }
      final byte = _chunk[_offset++];
      out.add(byte);
      final n = out.length;
      if (n >= 4 && out[n - 4] == 13 && out[n - 3] == 10 && out[n - 2] == 13 && out[n - 1] == 10) {
        return out.sublist(0, n - 4);
      }
      if (n > 64 * 1024) throw const HttpException('Proxy request header too large');
    }
  }

  Future<void> cancel() async {
    try {
      await _iterator.cancel();
    } catch (_) {}
    try {
      _socket.destroy();
    } catch (_) {}
  }
}
