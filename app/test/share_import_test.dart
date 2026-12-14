import 'dart:async';
import 'package:arsalan_confs/src/vpn_controller.dart';
import 'dart:convert';
import 'dart:io';
import 'package:arsalan_confs/src/models/server_info.dart';
import 'package:arsalan_confs/src/proxy_core.dart';
import 'package:arsalan_confs/src/subscription_repository.dart';
import 'package:arsalan_confs/src/transports.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> validate(String config) async {
  final exe = Platform.environment['DOOM_VALIDATOR'];
  if (exe == null) return;
  final dir = await Directory.systemTemp.createTemp('profile-test-');
  try {
    final path = File('${dir.path}/test.json');
    await path.writeAsString(config);
    final check = await Process.run(exe, [
      'check',
      '-c',
      path.path,
    ], workingDirectory: dir.path);
    expect(check.exitCode, 0, reason: check.stderr.toString());
  } finally {
    await dir.delete(recursive: true);
  }
}

void main() {
  test(
    'cancel interrupts a stalled subscription and skips subsequent downloads',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final received = Completer<void>();
      var hits = 0;
      server.listen((request) {
        hits++;
        if (!received.isCompleted) received.complete();
      });
      final repo = SubscriptionRepository(
        url: 'http://127.0.0.1:${server.port}/',
      );
      final c = VpnController(repository: repo);
      addTearDown(c.dispose);
      final batch = c.importFeeds([null, null]);
      await received.future.timeout(const Duration(seconds: 5));
      expect(c.importing, isTrue);
      c.cancelImport();
      expect(await batch.timeout(const Duration(seconds: 1)), 0);
      expect(hits, 1);
      expect(c.canConnect, isTrue);
      expect(c.error, isNull);
    },
  );
  const uuid = '13ee2ea9-754b-4c08-b31a-a27b713a241e';
  final key = base64Encode(List.generate(32, (i) => i));
  final pub = base64Encode(List.generate(32, (i) => i + 10));
  test(
    'batch subscriptions use unique per-core sources and hide pasted material from metadata',
    () {
      final feeds = Feed.fromLines(
        'A | https://example.org/a\nhttps://example.org/b\nhttps://example.org/b',
        '',
        'singbox',
      );
      expect(feeds.map((f) => f.name), ['A', 'example.org']);
      expect(feeds.first.id, isNot(Feed('A', feeds.first.url, 'chain').id));
      expect(
        jsonEncode(Feed.pasted('new', key, 'singbox')),
        isNot(contains(key)),
      );
      for (final url in [
        'http://example.org',
        'https://user:pass@example.org',
        'file:///etc/hosts',
      ]) {
        expect(() => Feed.fromLines(url, '', 'singbox'), throwsFormatException);
      }
    },
  );
  test(
    'mixed base64 subscription retains REALITY, VMess, Trojan and native WireGuard',
    () async {
      final vmess = base64Encode(
        utf8.encode(
          jsonEncode({
            'add': '192.0.2.2',
            'port': '443',
            'id': uuid,
            'net': 'ws',
            'path': '/test',
            'tls': 'tls',
            'ps': 'test',
          }),
        ),
      );
      final pbk = base64Url.encode(base64Decode(pub)).replaceAll('=', '');
      final lines = [
        'vless://$uuid@192.0.2.1:443?security=reality&sni=example.org&pbk=$pbk&sid=ab01&flow=xtls-rprx-vision#test',
        'vmess://$vmess',
        'vless://bad',
        'trojan://p%40ss@192.0.2.3:443?type=grpc&serviceName=tunnel&sni=example.org#third',
        'wireguard://$key@192.0.2.4:51820?address=10.1.1.1/32&publickey=$pub&reserved=1,2,3#fourth',
      ].join('\n');
      final bundle = await SubscriptionRepository.importText(
        base64Encode(utf8.encode(lines)),
        'example',
      );
      expect(bundle.nodes, 4);
      final profile = jsonDecode(bundle.json);
      final nodes = profile['outbounds'];
      expect(nodes.first['outbounds'], ['test', 'test #2', 'third', 'fourth']);
      expect(nodes[1]['tls']['reality']['public_key'], pbk);
      expect(nodes[2]['transport']['type'], 'ws');
      expect(nodes[3]['password'], 'p@ss');
      expect(profile['endpoints'].single['peers'].single['reserved'], [
        1,
        2,
        3,
      ]);
      expect(ServerCatalog.parse(bundle.json).isEmpty, isFalse);
      await validate(bundle.json);
    },
  );
  test('wg-quick preserves peer details but never runs scripts', () async {
    final bundle = await SubscriptionRepository.importText('''[Interface]
PrivateKey = $key
Address = 10.1.1.1/32, fd00::1/128
PostUp = forbidden
[Peer]
PublicKey = $pub
Endpoint = [2001:db8::1]:51820
AllowedIPs = 0.0.0.0/0, ::/0
PresharedKey = $key
PersistentKeepalive = 25
''', 'wg');
    expect(bundle.json, isNot(contains('forbidden')));
    expect(ServerCatalog.parse(bundle.json).isEmpty, isFalse);
    expect(
      jsonDecode(
        bundle.json,
      )['endpoints'].single['peers'].single['persistent_keepalive_interval'],
      25,
    );
    await validate(bundle.json);
  });
  test(
    'third-party profiles cannot replace routing or add local paths',
    () async {
      final b = await SubscriptionRepository.importText(
        jsonEncode({
          'inbounds': [
            {'listen': '0.0.0.0'},
          ],
          'outbounds': [
            {
              'type': 'socks',
              'tag': 'a',
              'server': '192.0.2.1',
              'server_port': 1080,
            },
            {
              'type': 'ssh',
              'tag': 'b',
              'server': '192.0.2.1',
              'server_port': 22,
              'private_key_path': 'forbidden',
            },
          ],
          'route': {'final': 'direct'},
        }),
        'safe',
      );
      expect(b.nodes, 1);
      expect(b.json, isNot(contains('forbidden')));
      expect(jsonDecode(b.json)['route']['final'], 'external');
    },
  );
  test('real sing-box accepts the TCP helper and DNS rules', () async {
    await validate(
      LocalProxyCore.singboxProfile(port: 9050, tcpOnly: true, ipv6: false),
    );
  });
  test('Tor mixed bridges declare each validated transport once', () {
    final public =
        jsonDecode(File('assets/tor/public.json').readAsStringSync()) as Map;
    final b = TorBridges.parse(
      'mixed',
      [
        '# a comment',
        'Bridge [2001:db8::1]:443',
        'obfs2 192.0.2.1:80',
        'obfs3 192.0.2.2:443',
        'scramblesuit 192.0.2.3:80 password=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
        'webtunnel 192.0.2.4:443 url=https://example.org/bridge ver=0.0.1',
        ...public.values.whereType<List>().expand((l) => l),
      ].join('\n'),
    );
    expect(
      b.transports,
      unorderedEquals([
        'obfs2',
        'obfs3',
        'scramblesuit',
        'webtunnel',
        'obfs4',
        'snowflake',
        'meek_lite',
      ]),
    );
    expect('ClientTransportPlugin'.allMatches(b.torrc('lyrebird')).length, 1);
    expect(
      () => TorBridges.parse('mixed', 'Bridge 192.0.2.1:80\nControlPort 9051'),
      throwsFormatException,
    );
  });
}
