import 'dart:convert';
import 'dart:io';

import 'package:arsalan_confs/src/latency_probe.dart';
import 'package:arsalan_confs/src/models/server_info.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _profile(List<Map<String, Object?>> nodes) => {
  'outbounds': [
    {
      'type': 'selector',
      'tag': 'arsalanConfs',
      'outbounds': ['fast'],
      'default': 'fast',
    },
    {
      'type': 'urltest',
      'tag': 'fast',
      'outbounds': [for (final node in nodes) node['tag']],
    },
    ...nodes,
  ],
  'route': {'final': 'arsalanConfs'},
};

void main() {
  test('parses probe targets only for nodes with a dialable address', () {
    final catalog = ServerCatalog.parse(
      jsonEncode(
        _profile([
          {
            'type': 'vless',
            'tag': 'US-07',
            'server': 'example.com',
            'server_port': 443,
          },
          {
            'type': 'shadowsocks',
            'tag': 'DE-02',
            'server': '10.0.0.2',
            'server_port': 8443,
          },
          {'type': 'wireguard', 'tag': 'CA-01'},
        ]),
      ),
    );

    expect(catalog.probeTargets.length, 2);
    expect(
      catalog.probeTargets.map((target) => '${target.host}:${target.port}'),
      containsAll(<String>['example.com:443', '10.0.0.2:8443']),
    );
  });

  test('shared endpoints are dialed once and fan out to every tag', () async {
    final catalog = ServerCatalog.parse(
      jsonEncode(
        _profile([
          {
            'type': 'vmess',
            'tag': 'US-01',
            'server': 'shared.io',
            'server_port': 18000,
            'uuid': '11111111-1111-1111-1111-111111111111',
          },
          {
            'type': 'vmess',
            'tag': 'US-02',
            'server': 'shared.io',
            'server_port': 18000,
            'uuid': '22222222-2222-2222-2222-222222222222',
          },
          {
            'type': 'trojan',
            'tag': 'JP-01',
            'server': 'jp.io',
            'server_port': 443,
            'password': 'secret',
          },
        ]),
      ),
    );

    final dialed = <String>[];
    final probe = LatencyProbe(
      connector: (host, port, timeout) async {
        dialed.add('$host:$port');
        if (host == 'jp.io') throw const SocketException('unreachable');
      },
    );

    final delays = await probe.measure(catalog, concurrency: 2);

    expect(dialed.length, 2, reason: 'shared.io must be dialed only once');
    expect(delays.keys, containsAll(<String>['US-01', 'US-02']));
    expect(delays['US-01'], delays['US-02']);
    expect(delays.containsKey('JP-01'), isFalse);
  });

  test('an empty catalog never dials anything', () async {
    var calls = 0;
    final probe = LatencyProbe(
      connector: (host, port, timeout) async => calls++,
    );

    final delays = await probe.measure(ServerCatalog.empty);

    expect(delays, isEmpty);
    expect(calls, 0);
  });
}
