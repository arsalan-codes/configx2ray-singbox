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
      _download = downloader ?? _defaultDownloader(findProxy ?? ProfileEndpoints.fallback.findProxy);

  final String _findProxy;
  final ThroughputDownloader _download;

  /// Cloudflare's speed endpoint serves an exact number of bytes, so a bounded
  /// download costs the same on every node.
  static Uri targetUri(int bytes) =>
      Uri.parse('https://speed.cloudflare.com/__down?bytes=$bytes');

  static ThroughputDownloader _defaultDownloader(String findProxy) {
    return ({required target, required maxBytes, required budget}) async {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 4)
        ..idleTimeout = const Duration(seconds: 8)
        ..autoUncompress = false
        ..findProxy = (_) => findProxy;

      Future<bool> read(Uri url, int size) async {
        final request = await client.getUrl(url);
        request.followRedirects = false;
        request.headers
          ..set(HttpHeaders.cacheControlHeader, 'no-cache')
          ..set(HttpHeaders.acceptEncodingHeader, 'identity');
        final response = await request.close();
        final type = response.headers.contentType?.mimeType;
        if (response.statusCode != 200 || type == 'text/html' ||
            type == 'application/json' ||
            (response.contentLength >= 0 && response.contentLength != size)) {
          return false;
        }
        var count = 0;
        await for (final chunk in response) {
          count += chunk.length;
          if (count > size) return false;
        }
        return count == size;
      }

      try {
        if (!await read(targetUri(1024), 1024).timeout(const Duration(seconds: 8))) {
          return const ThroughputSample.failed();
        }
        final watch = Stopwatch()..start();
        if (!await read(target, maxBytes).timeout(budget)) {
          return const ThroughputSample.failed();
        }
        watch.stop();
        return ThroughputSample(
          mbps: computeMbps(maxBytes, watch.elapsed),
          bytes: maxBytes,
        );
      } on IOException {
        return const ThroughputSample.failed();
      } on TimeoutException {
        return const ThroughputSample.failed();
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
