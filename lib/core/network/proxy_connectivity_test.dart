import 'dart:async';
import 'dart:io';

import 'package:livepool/core/network/proxy_http_client.dart';
import 'package:livepool/core/network/proxy_routing.dart';

enum ProxyTestFailure { incomplete, auth, timeout, unreachable, unknown }

class ProxyTestResult {
  const ProxyTestResult.success({required this.latencyMs, this.statusCode})
    : success = true,
      failure = null,
      detail = null;

  const ProxyTestResult.failure(this.failure, {this.detail}) : success = false, latencyMs = null, statusCode = null;

  final bool success;
  final int? latencyMs;
  final int? statusCode;
  final ProxyTestFailure? failure;
  final String? detail;
}

/// Checks whether [config] can carry a real HTTPS request end to end.
///
/// A SOCKS5 authentication rejection arrives as a [SocketException] from the
/// handshake, while an HTTP proxy rejection arrives as status 407.
Future<ProxyTestResult> testProxyConnectivity(
  ProxyConfig config, {
  Duration timeout = const Duration(seconds: 7),
}) async {
  if (!config.usable) {
    return const ProxyTestResult.failure(ProxyTestFailure.incomplete);
  }

  final targets = <Uri>[Uri.parse('https://www.gstatic.com/generate_204'), Uri.parse('https://www.baidu.com/')];
  ProxyTestResult? lastFailure;

  for (final target in targets) {
    final client = HttpClient();
    client.connectionTimeout = timeout;
    client.userAgent = 'LivePoolProxyTest';
    // Proxies such as Clash re-sign TLS; the test only checks reachability.
    client.badCertificateCallback = (_, _, _) => true;
    applyProxyToHttpClient(client, (_) => config, onBadCertificate: (_) => true);
    final watch = Stopwatch()..start();
    try {
      final request = await client.getUrl(target).timeout(timeout);
      request.followRedirects = false;
      final response = await request.close().timeout(timeout);
      final status = response.statusCode;
      await response.drain<void>().timeout(timeout);
      if (status == 407) {
        return const ProxyTestResult.failure(ProxyTestFailure.auth);
      }
      return ProxyTestResult.success(latencyMs: watch.elapsedMilliseconds, statusCode: status);
    } on TimeoutException {
      lastFailure = const ProxyTestResult.failure(ProxyTestFailure.timeout);
    } on HandshakeException catch (error) {
      lastFailure = ProxyTestResult.failure(ProxyTestFailure.unknown, detail: error.message);
    } on SocketException catch (error) {
      lastFailure = _classifySocketError(error);
      if (lastFailure.failure == ProxyTestFailure.auth) return lastFailure;
    } on HttpException catch (error) {
      lastFailure = ProxyTestResult.failure(ProxyTestFailure.unknown, detail: error.message);
    } catch (error) {
      lastFailure = ProxyTestResult.failure(ProxyTestFailure.unknown, detail: '$error');
    } finally {
      client.close(force: true);
    }
  }

  return lastFailure ?? const ProxyTestResult.failure(ProxyTestFailure.unreachable);
}

ProxyTestResult _classifySocketError(SocketException error) {
  final text = '${error.message} ${error.osError?.message ?? ''}'.toLowerCase();
  if (text.contains('rejected') || text.contains('auth') || text.contains('credential')) {
    return const ProxyTestResult.failure(ProxyTestFailure.auth);
  }
  if (text.contains('timed out') || text.contains('timeout')) {
    return const ProxyTestResult.failure(ProxyTestFailure.timeout);
  }
  return ProxyTestResult.failure(ProxyTestFailure.unreachable, detail: error.message);
}
