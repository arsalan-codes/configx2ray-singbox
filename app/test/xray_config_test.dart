import 'dart:convert';

import 'package:arsalan_confs/src/xray/xray_config.dart';
import 'package:flutter_test/flutter_test.dart';

String _profile(List<Map<String, Object?>> outbounds) => jsonEncode({
  'outbounds': [
    {'type': 'selector', 'tag': 'arsalanConfs', 'outbounds': ['fast']},
    {'type': 'urltest', 'tag': 'fast', 'outbounds': ['US-01']},
    ...outbounds,
    {'type': 'direct', 'tag': 'direct'},
  ],
  'route': {'final': 'arsalanConfs'},
});

void main() {
  test('a vless reality node becomes an Xray outbound', () {
    final profile = _profile([
      {
        'type': 'vless',
        'tag': 'US-01',
        'server': '203.0.113.1',
        'server_port': 443,
        'uuid': '11111111-2222-3333-4444-555555555555',
        'flow': 'xtls-rprx-vision',
        'tls': {
          'enabled': true,
          'server_name': 'example.com',
          'utls': {'enabled': true, 'fingerprint': 'chrome'},
          'reality': {'enabled': true, 'public_key': 'pub', 'short_id': 'ab'},
        },
      },
    ]);

    final config = XrayConfig.build(profile, nodeTag: 'US-01')!;
    final outbound = (config['outbounds'] as List).first as Map;

    expect(outbound['protocol'], 'vless');
    expect(outbound['settings']['vnext'][0]['address'], '203.0.113.1');
    expect(outbound['settings']['vnext'][0]['users'][0]['flow'], 'xtls-rprx-vision');
    final stream = outbound['streamSettings'] as Map;
    expect(stream['security'], 'reality');
    expect(stream['realitySettings']['publicKey'], 'pub');
    expect(stream['realitySettings']['fingerprint'], 'chrome');
  });

  test('websocket transport and TLS are carried over', () {
    final profile = _profile([
      {
        'type': 'vmess',
        'tag': 'DE-02',
        'server': 'de.example.com',
        'server_port': 443,
        'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
        'alter_id': 0,
        'security': 'auto',
        'transport': {
          'type': 'ws',
          'path': '/ws',
          'headers': {'Host': 'cdn.example.com'},
        },
        'tls': {'enabled': true, 'server_name': 'cdn.example.com'},
      },
    ]);

    final outbound = (XrayConfig.build(profile, nodeTag: 'DE-02')!['outbounds'] as List)
        .first as Map;
    final stream = outbound['streamSettings'] as Map;

    expect(stream['network'], 'ws');
    expect(stream['wsSettings']['path'], '/ws');
    expect(stream['wsSettings']['headers']['Host'], 'cdn.example.com');
    expect(stream['security'], 'tls');
    expect(stream['tlsSettings']['serverName'], 'cdn.example.com');
  });

  test('shadowsocks and trojan map their credentials', () {
    final profile = _profile([
      {
        'type': 'shadowsocks',
        'tag': 'NL-01',
        'server': '185.0.0.1',
        'server_port': 8388,
        'method': 'aes-256-gcm',
        'password': 'secret',
      },
      {
        'type': 'trojan',
        'tag': 'FR-01',
        'server': 'fr.example.com',
        'server_port': 443,
        'password': 'pw',
        'tls': {'enabled': true, 'server_name': 'fr.example.com'},
      },
    ]);

    final ss = (XrayConfig.build(profile, nodeTag: 'NL-01')!['outbounds'] as List).first as Map;
    expect(ss['protocol'], 'shadowsocks');
    expect(ss['settings']['servers'][0]['method'], 'aes-256-gcm');

    final trojan = (XrayConfig.build(profile, nodeTag: 'FR-01')!['outbounds'] as List).first as Map;
    expect(trojan['protocol'], 'trojan');
    expect(trojan['settings']['servers'][0]['password'], 'pw');
  });

  test('the config exposes local socks and http inbounds only', () {
    final profile = _profile([
      {
        'type': 'socks',
        'tag': 'US-02',
        'server': '203.0.113.2',
        'server_port': 1080,
      },
    ]);

    final config = XrayConfig.build(profile, nodeTag: 'US-02', socksPort: 12080)!;
    final inbounds = (config['inbounds'] as List).cast<Map>();

    expect(inbounds.map((inbound) => inbound['port']), [12080, 10809]);
    expect(
      inbounds.every((inbound) => inbound['listen'] == '127.0.0.1'),
      isTrue,
    );
  });

  test('unsupported nodes and transports are refused, not guessed', () {
    final profile = _profile([
      {'type': 'wireguard', 'tag': 'CA-01', 'private_key': 'k'},
      {'type': 'hysteria2', 'tag': 'JP-01', 'server': '1.1.1.1', 'server_port': 443},
      {
        'type': 'vless',
        'tag': 'QU-01',
        'server': '1.1.1.1',
        'server_port': 443,
        'uuid': 'u',
        'transport': {'type': 'quic'},
      },
    ]);

    expect(XrayConfig.supportedTags(profile), isEmpty);
    expect(XrayConfig.build(profile, nodeTag: 'CA-01'), isNull);
    expect(XrayConfig.build(profile, nodeTag: 'JP-01'), isNull);
    expect(XrayConfig.build(profile, nodeTag: 'QU-01'), isNull);
    expect(XrayConfig.build(profile, nodeTag: 'missing'), isNull);
  });

  test('supportedTags lists only mapped nodes', () {
    final profile = _profile([
      {'type': 'vless', 'tag': 'US-01', 'server': '1.1.1.1', 'server_port': 443, 'uuid': 'u'},
      {'type': 'wireguard', 'tag': 'CA-01', 'private_key': 'k'},
      {'type': 'shadowsocks', 'tag': 'NL-01', 'server': '2.2.2.2', 'server_port': 8388, 'method': 'm', 'password': 'p'},
    ]);

    expect(XrayConfig.supportedTags(profile), ['US-01', 'NL-01']);
  });

  test('nodes that require skipping certificate checks are refused', () {
    // Xray 25.9+ dropped allowInsecure; such a node fails with a TLS error.
    final profile = _profile([
      {
        'type': 'vless',
        'tag': 'DE-01',
        'server': '216.106.187.170',
        'server_port': 443,
        'uuid': '03fcc618-b93d-6796-6aed-8a38c975d581',
        'tls': {
          'enabled': true,
          'server_name': 'kuruish.org',
          'insecure': true,
        },
      },
    ]);

    expect(XrayConfig.supportedTags(profile), isEmpty);
    expect(XrayConfig.build(profile, nodeTag: 'DE-01'), isNull);
  });
}
