import 'dart:convert';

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

  test('an endpoint without a host or port is not a probe target', () {
    final catalog = ServerCatalog.parse(
      jsonEncode(
        _profile([
          {'type': 'vless', 'tag': 'US-01', 'server': 'ok.io', 'server_port': 0},
          {'type': 'vless', 'tag': 'US-02', 'server': '', 'server_port': 443},
        ]),
      ),
    );

    expect(catalog.probeTargets, isEmpty);
    expect(catalog.count, 2, reason: 'the nodes still exist, they are just not dialable');
  });
}
