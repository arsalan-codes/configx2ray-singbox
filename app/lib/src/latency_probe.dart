import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'models/server_info.dart';

typedef ProbeConnector = Future<void> Function(
  String host,
  int port,
  Duration timeout,
);

/// Measures TCP handshake latency for the TCP-based servers in a profile.
///
/// Nodes that share an address and port are grouped, so a shared endpoint is
/// dialed once and every tag behind it receives the same sample. UDP-only
/// endpoints (WireGuard) are skipped; their latency comes from the engine's
/// URL test while connected.
class LatencyProbe {
  LatencyProbe({ProbeConnector? connector})
    : _connect = connector ?? _tcpConnect;

  final ProbeConnector _connect;

  static Future<void> _tcpConnect(
    String host,
    int port,
    Duration timeout,
  ) async {
    final socket = await Socket.connect(host, port, timeout: timeout);
    socket.destroy();
  }

  /// Probes one server endpoint for the active-connection watchdog.
  Future<int?> probe(
    ProbeTarget target, {
    Duration timeout = const Duration(milliseconds: 2500),
  }) async {
    final watch = Stopwatch()..start();
    try {
      await _connect(
        target.host,
        target.port,
        timeout,
      ).timeout(timeout + const Duration(milliseconds: 400));
      watch.stop();
      return math.max(1, watch.elapsedMilliseconds);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, int>> measure(
    ServerCatalog catalog, {
    int concurrency = 16,
    Duration timeout = const Duration(milliseconds: 1600),
  }) async {
    final groups = <String, List<ProbeTarget>>{};
    for (final target in catalog.probeTargets) {
      final key = '${target.host.toLowerCase()}:${target.port}';
      groups.putIfAbsent(key, () => []).add(target);
    }
    if (groups.isEmpty) return const {};

    final endpoints = groups.values.toList(growable: false);
    final results = <String, int>{};
    var next = 0;

    Future<void> worker() async {
      while (next < endpoints.length) {
        final targets = endpoints[next++];
        final sample = targets.first;
        final watch = Stopwatch()..start();
        try {
          await _connect(
            sample.host,
            sample.port,
            timeout,
          ).timeout(timeout + const Duration(milliseconds: 400));
          watch.stop();
          final milliseconds = math.max(1, watch.elapsedMilliseconds);
          for (final target in targets) {
            results[target.tag] = milliseconds;
          }
        } catch (_) {
          // Unreachable endpoints keep their previous or unknown latency.
        }
      }
    }

    await Future.wait(
      List.generate(math.min(concurrency, endpoints.length), (_) => worker()),
    );
    return results;
  }
}
