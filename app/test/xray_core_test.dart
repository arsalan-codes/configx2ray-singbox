import 'dart:convert';

import 'package:arsalan_confs/src/xray/xray_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the sing-box side profile routes everything to Xray over loopback', () {
    final profile = jsonDecode(
      XrayCore.singboxProfile(mixedPort: 2080, socksPort: 10808),
    ) as Map<String, dynamic>;

    final outbound = (profile['outbounds'] as List).firstWhere(
      (item) => item['type'] == 'socks',
    );
    expect(outbound['server'], '127.0.0.1');
    expect(outbound['server_port'], 10808);
    expect(profile['route']['final'], 'external');

    final inbound = (profile['inbounds'] as List).firstWhere(
      (item) => item['type'] == 'mixed',
    );
    expect(inbound['listen_port'], 2080);

    // The controller must stay on so traffic totals keep working.
    expect(
      profile['experimental']['clash_api']['external_controller'],
      '127.0.0.1:9090',
    );
  });

  test('the tun MTU is the conservative value, not 9000', () {
    final profile = jsonDecode(XrayCore.singboxProfile()) as Map<String, dynamic>;
    final tun = (profile['inbounds'] as List).firstWhere(
      (item) => item['type'] == 'tun',
    );

    expect(tun['mtu'], 1400);
  });
}
