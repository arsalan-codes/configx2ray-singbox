import 'dart:io';

/// Proves that real traffic leaves the device through the active tunnel.
///
/// Every core can raise a listener that answers a handshake before its upstream
/// carries a single byte: a Tor SOCKS port with no circuit, an Aether sidecar
/// that has not finished registration, a sing-box selector pointed at a dead
/// node. The app must not paint "connected" in those states, so the connect
/// flow asks this class for a real HTTPS response through the engine's own
/// mixed inbound.
class TunnelProbe {
  const TunnelProbe._();

  /// Plain-text endpoints that answer `204` without a body. More than one is
  /// kept because a single blocked domain must not look like a dead tunnel.
  static const urls = [
    'https://cp.cloudflare.com/generate_204',
    'https://www.gstatic.com/generate_204',
    'https://connectivitycheck.gstatic.com/generate_204',
  ];

  /// Returns true when one probe URL answers through [findProxy].
  ///
  /// [findProxy] uses Dart's `PROXY host:port` form. Failures are expected on a
  /// dead route, so they are reported as `false` rather than thrown.
  static Future<bool> reachable({
    required String findProxy,
    List<String> targets = urls,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    for (final url in targets) {
      if (await _once(url, findProxy, timeout)) return true;
    }
    return false;
  }

  static Future<bool> _once(String url, String findProxy, Duration timeout) async {
    final client = HttpClient();
    client.findProxy = (_) => findProxy;
    client.connectionTimeout = timeout;
    client.idleTimeout = timeout;
    try {
      final request = await client.getUrl(Uri.parse(url)).timeout(timeout);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      final response = await request.close().timeout(timeout);
      final ok = response.statusCode >= 200 && response.statusCode < 300;
      // Drain a small body so the connection is not reset mid-flight.
      await response.drain<void>().timeout(timeout);
      return ok;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }
}
