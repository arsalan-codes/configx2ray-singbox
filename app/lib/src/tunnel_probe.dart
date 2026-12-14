import 'dart:io';

/// Outcome of a real-traffic check through a local proxy.
enum TunnelProbeResult {
  /// A probe URL answered through the proxy.
  ok,

  /// The proxy accepted the connection but no request completed: its upstream
  /// is dead, so the route must not be reported as connected.
  noTraffic,

  /// Nothing is listening on the proxy port. The tunnel may still work (some
  /// engines do not expose a loopback inbound), so this is not evidence of a
  /// broken route.
  unreachable,
}

/// Proves that real traffic leaves the device through the active tunnel.
///
/// Every core can raise a listener that answers a handshake before its upstream
/// carries a single byte: a Tor SOCKS port with no circuit, an Aether sidecar
/// that has not finished registration, a sing-box selector pointed at a dead
/// node. The app must not paint "connected" in those states, but it also must
/// not tear down a working tunnel just because the engine does not expose a
/// loopback inbound — hence [TunnelProbeResult.unreachable] is kept apart from
/// [TunnelProbeResult.noTraffic].
class TunnelProbe {
  const TunnelProbe._();

  /// Plain-text endpoints that answer `204` without a body. More than one is
  /// kept because a single blocked domain must not look like a dead tunnel.
  static const urls = [
    'https://cp.cloudflare.com/generate_204',
    'https://www.gstatic.com/generate_204',
    'https://connectivitycheck.gstatic.com/generate_204',
  ];

  /// Convenience wrapper used by tests and callers that only need a boolean.
  static Future<bool> reachable({
    required String findProxy,
    List<String> targets = urls,
    Duration timeout = const Duration(seconds: 6),
  }) async =>
      await probe(findProxy: findProxy, targets: targets, timeout: timeout) ==
      TunnelProbeResult.ok;

  /// Classifies the route behind [findProxy] (`PROXY host:port`).
  static Future<TunnelProbeResult> probe({
    required String findProxy,
    List<String> targets = urls,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final authority = findProxy.replaceFirst(RegExp(r'^PROXY\s+'), '').trim();
    final separator = authority.lastIndexOf(':');
    if (separator <= 0) return TunnelProbeResult.unreachable;
    final host = authority.substring(0, separator);
    final port = int.tryParse(authority.substring(separator + 1));
    if (port == null || port < 1 || port > 65535) {
      return TunnelProbeResult.unreachable;
    }
    final listener = await _listening(host, port);
    if (!listener) return TunnelProbeResult.unreachable;

    for (final url in targets) {
      if (await _once(url, findProxy, timeout)) return TunnelProbeResult.ok;
    }
    return TunnelProbeResult.noTraffic;
  }

  static Future<bool> _listening(String host, int port) async {
    Socket? socket;
    try {
      socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(milliseconds: 900),
      );
      return true;
    } catch (_) {
      return false;
    } finally {
      socket?.destroy();
    }
  }

  static Future<bool> _once(
    String url,
    String findProxy,
    Duration timeout,
  ) async {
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
