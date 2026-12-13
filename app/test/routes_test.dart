import 'dart:convert';
import 'dart:io';
import 'package:arsalan_confs/src/engine_api.dart';
import 'package:arsalan_confs/src/transports.dart';
import 'package:arsalan_confs/src/subscription_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('public bridges validate and keep one pinned executable', () {
    final bridges =
        jsonDecode(File('assets/tor/public.json').readAsStringSync()) as Map;
    for (final entry in bridges.entries) {
      final config = TorBridges.parse(
        entry.key,
        (entry.value as List).join('\n'),
      );
      expect(
        config.torrc('helper'),
        contains('ClientTransportPlugin ${entry.key} exec helper\n'),
      );
      expect(config.lines.length, entry.value.length);
    }
    expect(const TorBridges.direct().torrc('unused'), isEmpty);
    expect(
      TorBridges.parse('vanilla', 'Bridge [2001:db8::1]:443').torrc('unused'),
      'UseBridges 1\nBridge [2001:db8::1]:443\n',
    );
  });
  test('reject malformed addresses, mixed transports and torrc injection', () {
    for (final input in [
      '127.0.0.1:0',
      '127.0.0.1:70000',
      '1.2.3.4:80\nSocksPort 0',
      '1.2.3.4:80 #x',
      'obfs2 1.2.3.4:80',
    ]) {
      expect(() => TorBridges.parse('vanilla', input), throwsFormatException);
    }
    expect(
      () => TorBridges.parse('obfs4', 'obfs4 127.0.0.1:80'),
      throwsFormatException,
    );
    expect(
      () => TorBridges.parse(
        'webtunnel',
        'webtunnel 127.0.0.1:80 url=file:///tmp/',
      ),
      throwsFormatException,
    );
  });
  test('Psiphon identifiers exclude disabled modes', () {
    expect(psiphonProtocols.toSet().length, 23);
    expect(psiphonProtocols, contains('INPROXY-WEBRTC-QUIC-OSSH'));
    expect(psiphonProtocols, isNot(contains('INPROXY-WEBRTC-CONJURE-OSSH')));
    expect(psiphonProtocols.join(), isNot(contains('TAPDANCE')));
  });
  test('automatic ranking rejects lone hits and penalizes loss and jitter', () {
    LatencySeries series(List<int?> values) =>
        LatencySeries([for (final value in values) DelayResult(value)]);
    expect(series([2, null, null]).confirmedScore, isNull);
    expect(series([null, null]).confirmedScore, isNull);
    expect(
      series([70, 75]).confirmedScore,
      lessThan(series([30, null, 50]).confirmedScore!),
    );
    expect(
      series([70, 75]).confirmedScore,
      lessThan(series([10, 190]).confirmedScore!),
    );
  });
  test(
    'custom subscription keeps trusted local listeners, isolates caches and imports once',
    () async {
      var calls = 0;
      final repo = SubscriptionRepository(
        client: MockClient((_) async {
          calls++;
          return http.Response(
            jsonEncode({
              'inbounds': [
                {'listen': '0.0.0.0'},
              ],
              'outbounds': [
                {
                  'type': 'socks',
                  'tag': 'one',
                  'server': '192.0.2.1',
                  'server_port': 1080,
                },
                {'type': 'direct', 'tag': 'leak'},
                {
                  'type': 'ssh',
                  'tag': 'key',
                  'private_key_path': '/tmp/key',
                  'server': '192.0.2.2',
                  'server_port': 22,
                },
              ],
              'route': {'final': 'leak'},
            }),
            200,
          );
        }),
      );
      const feed = Feed('a', 'https://example.com/sub', 'singbox');
      expect(
        feed.id,
        isNot(const Feed('a', 'https://example.com/sub', 'xray').id),
      );
      final result = await repo.loadRemote(source: feed);
      expect(calls, 1);
      expect(result.nodes, 1);
      expect(result.json, isNot(contains('0.0.0.0')));
      expect(jsonDecode(result.json)['route']['final'], 'external');
    },
  );
}
