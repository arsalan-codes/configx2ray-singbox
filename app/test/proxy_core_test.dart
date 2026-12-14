import 'dart:convert';
import 'dart:io';

import 'package:arsalan_confs/src/proxy_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('routes the tunnel through a local proxy and keeps the controller', () {
    final profile = jsonDecode(
      LocalProxyCore.singboxProfile(host: '127.0.0.1', port: 9050),
    ) as Map<String, dynamic>;
    final outbound = (profile['outbounds'] as List).firstWhere(
      (item) => item['type'] == 'socks',
    );

    expect(outbound['server'], '127.0.0.1');
    expect(outbound['server_port'], 9050);
    expect(profile['route']['final'], 'external');
    expect(
      profile['experimental']['clash_api']['external_controller'],
      '127.0.0.1:9090',
    );
  });

  test('a custom host and port are honoured', () {
    final profile = jsonDecode(
      LocalProxyCore.singboxProfile(host: '192.168.1.8', port: 8118, mixedPort: 2081),
    ) as Map<String, dynamic>;
    final outbound = (profile['outbounds'] as List).firstWhere(
      (item) => item['type'] == 'socks',
    );
    final mixed = (profile['inbounds'] as List).firstWhere(
      (item) => item['type'] == 'mixed',
    );

    expect(outbound['server'], '192.168.1.8');
    expect(outbound['server_port'], 8118);
    expect(mixed['listen_port'], 2081);
  });

  test('reachability requires SOCKS5 negotiation', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    var acceptsSocks = true;
    final subscription = server.listen((socket) {
      socket.listen((_) async {
        socket.add(acceptsSocks ? [5, 0] : [5, 255]);
        await socket.flush();
        socket.destroy();
      });
    });
    addTearDown(subscription.cancel);

    final proxy = LocalProxyCore(host: '127.0.0.1', port: server.port);
    expect(await proxy.isReachable(), isTrue);
    acceptsSocks = false;
    expect(await proxy.isReachable(), isFalse);
    expect(await const LocalProxyCore(host: '', port: 0).isReachable(), isFalse);
  });

  test('a connect test proves the upstream, not just the listener', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    var accepted = true;
    final subscription = server.listen((socket) {
      var stage = 0;
      socket.listen((chunk) async {
        if (stage == 0) {
          // Greeting: answer with "no authentication required".
          stage = 1;
          socket.add([5, 0]);
          await socket.flush();
          return;
        }
        if (stage == 1) {
          // CONNECT request: reply with success or "connection refused".
          stage = 2;
          socket.add(accepted ? [5, 0, 0, 1, 127, 0, 0, 1] : [5, 5, 0, 1, 0, 0, 0, 0]);
          await socket.flush();
          socket.destroy();
        }
      });
    });
    addTearDown(subscription.cancel);

    final proxy = LocalProxyCore(host: '127.0.0.1', port: server.port);
    expect(await proxy.connectTest(), isTrue);
    accepted = false;
    expect(await proxy.connectTest(), isFalse);
    expect(
      await const LocalProxyCore(host: '127.0.0.1', port: 1)
          .connectTest(timeout: const Duration(milliseconds: 300)),
      isFalse,
    );
  });

  test('helper protection accepts several executables for a stacked gateway', () {
    const profile = '{"inbounds":[{"type":"tun","tag":"tun-in"}],'
        '"outbounds":[{"type":"socks","tag":"external"}],'
        '"route":{"rules":[],"final":"external"}}';
    final decoded = jsonDecode(
      LocalProxyCore.protectHelper(
        profile,
        ['C:\\app\\aether.exe', 'C:\\app\\DoomVpn.exe'],
        transport: 'C:\\app\\lyrebird.exe',
      ),
    ) as Map<String, dynamic>;
    final rule = (decoded['route']['rules'] as List).first as Map;
    expect(rule['process_path'], [
      'C:\\app\\aether.exe',
      'C:\\app\\DoomVpn.exe',
      'C:\\app\\lyrebird.exe',
    ]);
    expect(rule['outbound'], 'helper-uplink');
  });

  test('a local proxy profile refuses IPv6 and UDP instead of black-holing', () {
    final profile = jsonDecode(
      LocalProxyCore.singboxProfile(port: 9050, tcpOnly: true, ipv6: false),
    ) as Map<String, dynamic>;

    final tun = (profile['inbounds'] as List).firstWhere(
      (item) => item['type'] == 'tun',
    );
    expect(tun['address'], ['172.19.0.1/30']);
    expect((profile['dns'] as Map)['strategy'], 'ipv4_only');

    final rules = (profile['route']['rules'] as List).cast<Map>();
    expect(
      rules.any((rule) => rule['action'] == 'reject' &&
          (rule['ip_cidr'] as List?)?.contains('::/0') == true),
      isTrue,
      reason: 'IPv6 destinations must be rejected, not dragged into a v4 tunnel',
    );
    expect(
      rules.any((rule) => rule['action'] == 'reject' && rule['network'] == 'udp'),
      isTrue,
      reason: 'UDP must be rejected so QUIC falls back to TCP',
    );
  });

  test('the IPv6 TUN address is kept when the upstream can carry it', () {
    final profile = jsonDecode(
      LocalProxyCore.singboxProfile(port: 9050),
    ) as Map<String, dynamic>;
    final tun = (profile['inbounds'] as List).firstWhere(
      (item) => item['type'] == 'tun',
    );
    expect((tun['address'] as List).length, 2);
    expect((profile['dns'] as Map).containsKey('strategy'), isFalse);
  });

  test('HTTP outbounds use CONNECT and tunnel DNS through the proxy', () {
    final profile = jsonDecode(LocalProxyCore.singboxProfile(
      port: 8080,
      protocol: LocalProxyProtocol.http,
      excludedPackages: ['com.psiphon3'],
    )) as Map;
    expect(profile['outbounds'][0]['type'], 'http');
    expect(profile['outbounds'][0].containsKey('version'), isFalse);
    expect(profile['dns']['servers'][1]['detour'], 'external');
    expect(profile['inbounds'][0]['exclude_package'], ['com.psiphon3']);
  });

  test('known core presets use the documented ports', () {
    expect(LocalProxyCore.tor.authority, '127.0.0.1:9050');
    expect(LocalProxyCore.psiphon.authority, '127.0.0.1:8080');
    expect(LocalProxyCore.psiphonCandidates, contains(1080));
  });
}
