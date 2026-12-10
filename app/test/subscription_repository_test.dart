import 'dart:convert';

import 'package:arsalan_confs/src/errors.dart';
import 'package:arsalan_confs/src/subscription_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> profileJson() => {
  'inbounds': [
    {
      'type': 'tun',
      'tag': 'tun-in',
      'address': ['172.19.0.1/30'],
    },
  ],
  'outbounds': [
    {
      'type': 'selector',
      'tag': 'arsalanConfs',
      'outbounds': ['US-01'],
      'default': 'US-01',
    },
    {
      'type': 'vless',
      'tag': 'US-01',
      'server': '203.0.113.1',
      'server_port': 443,
      'uuid': '11111111-2222-3333-4444-555555555555',
    },
    {'type': 'direct', 'tag': 'direct'},
  ],
  'route': {'final': 'arsalanConfs'},
};

void main() {
  test('remote JSON profile is kept verbatim and counted', () async {
    final repository = SubscriptionRepository(
      client: MockClient((request) async {
        expect(request.url.toString(), 'https://example.com/sub.json');
        return http.Response(jsonEncode(profileJson()), 200);
      }),
      url: 'https://example.com/sub.json',
    );

    final bundle = await repository.loadRemote();

    expect(bundle.name, 'arsalanConfs');
    expect(bundle.nodes, 1);
    expect(
      (jsonDecode(bundle.json)['outbounds'] as List).first['type'],
      'selector',
    );
    expect(jsonDecode(bundle.json)['route']['final'], 'arsalanConfs');
  });

  test('non-2xx responses are reported as subscription errors', () async {
    final repository = SubscriptionRepository(
      client: MockClient((_) async => http.Response('nope', 404)),
      url: 'https://example.com/missing',
    );

    await expectLater(
      repository.loadRemote(),
      throwsA(
        isA<SubscriptionException>().having(
          (error) => error.error.kind,
          'kind',
          AppErrorKind.httpStatus,
        ),
      ),
    );
  });

  test('invalid URLs are rejected before any request', () async {
    final repository = SubscriptionRepository(
      client: MockClient((_) async => fail('must not be called')),
      url: 'not a url',
    );

    await expectLater(
      repository.loadRemote(),
      throwsA(
        isA<SubscriptionException>().having(
          (error) => error.error.kind,
          'kind',
          AppErrorKind.invalidUrl,
        ),
      ),
    );
  });
}
