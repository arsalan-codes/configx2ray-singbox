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

  test('reachability detects a listening socket and refuses invalid ports', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      await server.close();
    });

    final proxy = LocalProxyCore(host: '127.0.0.1', port: server.port);
    expect(await proxy.isReachable(), isTrue);

    final unused = LocalProxyCore(host: '127.0.0.1', port: 1);
    expect(await unused.isReachable(), isFalse);
    expect(
      await LocalProxyCore(host: '', port: 0).isReachable(),
      isFalse,
    );
  });

  test('known core presets use the documented ports', () {
    expect(LocalProxyCore.tor.authority, '127.0.0.1:9050');
    expect(LocalProxyCore.psiphon.authority, '127.0.0.1:8080');
    expect(LocalProxyCore.psiphonCandidates, contains(1080));
  });
}
