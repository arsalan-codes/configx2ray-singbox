import 'dart:async';
import 'dart:io';

import 'engine_api.dart';

/// One throughput measurement.
class ThroughputSample {
  const ThroughputSample({this.mbps, this.bytes = 0, this.failed = false});

  const ThroughputSample.failed()
    : mbps = null,
      bytes = 0,
      failed = true;

  /// Measured throughput in Mbit/s, or null when the transfer never started.
  final double? mbps;
  final int bytes;

  /// True when the node accepted the connection but moved (almost) no data.
  final bool failed;

  bool get usable => (mbps ?? 0) > 0;
}

typedef ThroughputDownloader =
    Future<ThroughputSample> Function({
      required Uri target,
      required int maxBytes,
      required Duration budget,
    });

/// Measures real throughput through the running tunnel.
///
/// Latency alone cannot detect the reported failure mode: a node answers a
/// 204 delay test in 40 ms and then delivers 3 kbit/s, so pages hang while the
/// health badge still says "excellent". This downloads a bounded slice through
/// the profile's local proxy inbound and reports Mbit/s.
class ThroughputProbe {
  ThroughputProbe({ThroughputDownloader? downloader, String? findProxy})
    : _findProxy = findProxy ?? ProfileEndpoints.fallback.findProxy,
      _download = downloader ?? _defaultDownloader(findProxy);

  final String _findProxy;
  final ThroughputDownloader _download;

  /// Cloudflare's speed endpoint serves an exact number of bytes, so a bounded
  /// download costs the same on every node.
  static Uri targetUri(int bytes) =>
      Uri.parse('https://speed.cloudflare.com/__down?bytes=$bytes');

  static ThroughputDownloader _defaultDownloader(String? findProxy) {
    return ({required target, required maxBytes, required budget}) async {
      final client = HttpClient();
      try {
        client
          ..connectionTimeout = const Duration(seconds: 4)
          ..idleTimeout = const Duration(seconds: 8)
          ..autoUncompress = false;
        if (findProxy != null) {
          client.findProxy = (_) => findProxy;
        }
        final watch = Stopwatch();
        final warmup = targetUri(1024);
        try {
          final warmRequest = await client
              .getUrl(warmup)
              .timeout(const Duration(seconds: 6));
          warmRequest.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
          final warmResponse = await warmRequest.close().timeout(
            const Duration(seconds: 8),
          );
          await warmResponse.drain<void>().timeout(const Duration(seconds: 8));
          if (warmResponse.statusCode != 200) {
            return const ThroughputSample.failed();
          }
        } catch (_) {
          // A broken tunnel fails the warm-up: that is a failed node, and the
          // measurement must not be reported as a slow-but-working one.
          return const ThroughputSample.failed();
        }

        final request = await client
            .getUrl(target)
            .timeout(const Duration(seconds: 8));
        request.headers
          ..set(HttpHeaders.cacheControlHeader, 'no-cache')
          ..set(HttpHeaders.acceptHeader, '*/*');
        final response = await request.close().timeout(
          const Duration(seconds: 10),
        );
        if (response.statusCode != 200) {
          return const ThroughputSample.failed();
        }
        var bytes = 0;
        final deadline = DateTime.now().add(budget);
        watch.start();
        try {
          await for (final chunk in response.timeout(
            budget + const Duration(seconds: 2),
          )) {
            bytes += chunk.length;
            if (bytes >= maxBytes) break;
            if (DateTime.now().isAfter(deadline)) break;
          }
        } catch (_) {
          // Timeouts and resets are judged from the bytes already received.
        }
        watch.stop();
        final elapsed = watch.elapsed;
        if (bytes < 4096 || elapsed.inMilliseconds < 40) {
          return ThroughputSample(bytes: bytes, failed: bytes < 4096);
        }
        final mbps = computeMbps(bytes, elapsed);
        return ThroughputSample(mbps: mbps, bytes: bytes);
      } finally {
        client.close(force: true);
      }
    };
  }

  /// Pure conversion used by the probe and by tests.
  static double computeMbps(int bytes, Duration elapsed) {
    final seconds = elapsed.inMicroseconds / 1000000;
    if (seconds <= 0 || bytes <= 0) return 0;
    return (bytes * 8) / seconds / 1e6;
  }

  /// Downloads at most [maxBytes] within [budget] through the tunnel.
  Future<ThroughputSample> measure({
    int maxBytes = 512 * 1024,
    Duration budget = const Duration(seconds: 12),
  }) {
    if (maxBytes <= 0) return Future.value(const ThroughputSample.failed());
    return _download(
      target: targetUri(maxBytes),
      maxBytes: maxBytes,
      budget: budget,
    );
  }

  String get proxy => _findProxy;
}
