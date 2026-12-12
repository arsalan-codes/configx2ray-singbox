import 'dart:convert';
import 'dart:io';

import 'package:arsalan_confs/src/engine_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('EngineApi', () {
    test('returns the measured delay for a node', () async {
      late Uri seen;
      final api = EngineApi(
        baseUrl: 'http://127.0.0.1:9090',
        client: MockClient((request) async {
          seen = request.url;
          return http.Response(jsonEncode({'delay': 143}), 200);
        }),
      );

      final result = await api.proxyDelay('US-22');

      expect(result.delayMs, 143);
      expect(seen.path, '/proxies/US-22/delay');
      expect(seen.queryParameters['url'], EngineApi.probeUrl);
      expect(seen.queryParameters['timeout'], '4000');
    });

    test('samples both HTTPS endpoints and preserves failures', () async {
      final targets = <String?>[];
      final api = EngineApi(
        baseUrl: 'http://127.0.0.1:9090',
        client: MockClient((request) async {
          targets.add(request.url.queryParameters['url']);
          return switch (targets.length) {
            1 => http.Response('{"delay":100}', 200),
            2 => http.Response('{}', 504),
            _ => http.Response('{"delay":140}', 200),
          };
        }),
      );
      addTearDown(api.close);

      final result = await api.sampleLatency('node');
      expect(targets, [EngineApi.probeUrl, EngineApi.fallbackProbeUrl, EngineApi.probeUrl]);
      expect(result.medianMs, 120);
      expect(result.jitterMs, 40);
      expect(result.attempts, 3);
      expect(result.successes, 2);
    });

    test('a 404 means the node is not exposed, not that it is fast', () async {
      final api = EngineApi(
        baseUrl: 'http://127.0.0.1:9090',
        client: MockClient((_) async => http.Response('not found', 404)),
      );

      final result = await api.proxyDelay('CA-01');

      expect(result.delayMs, isNull);
      expect(result.unavailable, isTrue);
    });

    test('timeouts and engine errors stay unknown', () async {
      final api = EngineApi(
        baseUrl: 'http://127.0.0.1:9090',
        client: MockClient((_) async => http.Response('{}', 504)),
      );
      expect((await api.proxyDelay('DE-01')).delayMs, isNull);

      final broken = EngineApi(
        baseUrl: 'http://127.0.0.1:9090',
        client: MockClient((_) async => http.Response('nonsense', 200)),
      );
      expect((await broken.proxyDelay('DE-01')).delayMs, isNull);
    });

    test('reads group delays and ignores non-positive values', () async {
      final api = EngineApi(
        baseUrl: 'http://127.0.0.1:9090',
        client: MockClient(
          (request) async => http.Response(
            jsonEncode({'US-22': 90, 'DE-01': 0, 'JP-01': 210}),
            request.url.path.startsWith('/group') ? 200 : 404,
          ),
        ),
      );

      final delays = await api.groupDelays('auto');
      expect(delays, {'US-22': 90, 'JP-01': 210});
    });

    test('reads cumulative totals from the engine connections endpoint', () async {
      late Uri seen;
      final api = EngineApi(
        baseUrl: 'http://127.0.0.1:9090',
        client: MockClient((request) async {
          seen = request.url;
          return http.Response(
            jsonEncode({'downloadTotal': 2048, 'uploadTotal': 512, 'connections': []}),
            200,
          );
        }),
      );

      final totals = await api.trafficTotals();

      expect(seen.path, '/connections');
      expect(totals!.download, 2048);
      expect(totals.upload, 512);
    });

    test('a controller without totals yields null instead of zeroes', () async {      final missing = EngineApi(
        baseUrl: 'http://127.0.0.1:9090',
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      expect(await missing.trafficTotals(), isNull);

      final failing = EngineApi(
        baseUrl: 'http://127.0.0.1:9090',
        client: MockClient((_) async => http.Response('down', 503)),
      );
      expect(await failing.trafficTotals(), isNull);
    });

    test('selection reports whether the engine accepted it', () async {
      final calls = <String>[];
      final api = EngineApi(
        baseUrl: 'http://127.0.0.1:9090',
        client: MockClient((request) async {
          calls.add('${request.method} ${request.url.path} ${request.body}');
          return http.Response('', 204);
        }),
      );

      expect(await api.select('arsalanConfs', 'DE-03'), isTrue);
      expect(calls.single, contains('PUT /proxies/arsalanConfs'));

      final refusing = EngineApi(
        baseUrl: 'http://127.0.0.1:9090',
        client: MockClient((_) async => http.Response('nope', 400)),
      );
      expect(await refusing.select('arsalanConfs', 'DE-03'), isFalse);
    });
  });

  group('EngineApi.resolveBaseUrl', () {
    test('finds the port that actually answers', () async {
      final api = EngineApi(
        baseUrl: 'http://127.0.0.1:9090',
        client: MockClient((request) async {
          if (request.url.port == 9090) {
            return http.Response('<html>Another local application</html>', 200);
          }
          if (request.url.port == 9099) {
            return http.Response('{"version":"sing-box 1.14"}', 200);
          }
          throw const SocketException('refused');
        }),
      );

      final resolved = await api.resolveBaseUrl(force: true);

      expect(resolved, 'http://127.0.0.1:9099');
      expect(api.baseUrl, 'http://127.0.0.1:9099');
    });

    test('returns null when nothing answers', () async {
      final api = EngineApi(
        baseUrl: 'http://127.0.0.1:9090',
        client: MockClient((_) async {
          throw const SocketException('refused');
        }),
      );

      expect(await api.resolveBaseUrl(force: true), isNull);
    });
  });

  group('ProfileEndpoints', () {
    test('uses the loopback proxy inbound from the profile', () {
      final profile = jsonEncode({
        'inbounds': [
          {'type': 'tun', 'tag': 'tun-in'},
          {'type': 'mixed', 'tag': 'mixed-in', 'listen': '127.0.0.1', 'listen_port': 2080},
        ],
      });

      final endpoints = ProfileEndpoints.fromProfile(profile);

      expect(endpoints.proxyPort, 2080);
      expect(endpoints.findProxy, 'PROXY 127.0.0.1:2080');
    });

    test('falls back to the documented default for unusable profiles', () {
      expect(ProfileEndpoints.fromProfile('not json').proxyPort, 2080);
      expect(
        ProfileEndpoints.fromProfile(jsonEncode({'inbounds': []})).proxyPort,
        2080,
      );
      expect(
        ProfileEndpoints.fromProfile(
          jsonEncode({
            'inbounds': [
              {'type': 'mixed', 'listen_port': 0},
            ],
          }),
        ).proxyPort,
        2080,
      );
    });
  });
}
