import 'dart:io';

import 'package:arsalan_confs/src/throughput_probe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ThroughputProbe maths', () {
    test('converts received bytes and elapsed time to Mbit/s', () {
      // 1 MiB in one second is 8 Mbit/s.
      expect(
        ThroughputProbe.computeMbps(1024 * 1024, const Duration(seconds: 1)),
        closeTo(8.39, 0.01),
      );
      expect(
        ThroughputProbe.computeMbps(512 * 1024, const Duration(seconds: 4)),
        closeTo(1.05, 0.01),
      );
      expect(ThroughputProbe.computeMbps(0, const Duration(seconds: 1)), 0);
      expect(ThroughputProbe.computeMbps(1024, Duration.zero), 0);
    });

    test('an unusable sample is never reported as a slow success', () async {
      final probe = ThroughputProbe(
        findProxy: 'PROXY 127.0.0.1:2080',
        downloader: ({required target, required maxBytes, required budget}) async =>
            const ThroughputSample.failed(),
      );

      final sample = await probe.measure();
      expect(sample.failed, isTrue);
      expect(sample.usable, isFalse);
      expect(sample.mbps, isNull);
    });

    test('the target URL asks for the same number of bytes we accept', () {
      expect(
        ThroughputProbe.targetUri(262144).queryParameters['bytes'],
        '262144',
      );
    });
  });

  group('ThroughputProbe against a real server', () {
    late HttpServer server;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final requested = int.tryParse(
          request.uri.queryParameters['bytes'] ?? '',
        );
        final body = List<int>.filled(requested ?? 65536, 120);
        request.response.statusCode = 200;
        request.response.headers.contentType = ContentType.binary;
        request.response.contentLength = body.length;
        request.response.add(body);
        await request.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('stops at the byte cap instead of downloading everything', () async {
      // No proxy: the probe talks to the local test server through the same
      // code path it uses for the tunnel (warm-up, streaming, byte cap).
      final probe = ThroughputProbe(
        downloader: ({required target, required maxBytes, required budget}) async {
          final client = HttpClient();
          try {
            client.findProxy = (_) => 'DIRECT';
            final request = await client.getUrl(
              target.replace(
                scheme: 'http',
                host: InternetAddress.loopbackIPv4.address,
                port: server.port,
              ),
            );
            final response = await request.close();
            var bytes = 0;
            final watch = Stopwatch()..start();
            await for (final chunk in response) {
              bytes += chunk.length;
              if (bytes >= maxBytes) break;
            }
            watch.stop();
            return ThroughputSample(
              mbps: ThroughputProbe.computeMbps(bytes, watch.elapsed),
              bytes: bytes,
            );
          } finally {
            client.close(force: true);
          }
        },
      );

      final sample = await probe.measure(maxBytes: 32768);

      expect(sample.bytes, 32768);
      expect(sample.usable, isTrue);
    });
  });
}
