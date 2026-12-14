import 'package:arsalan_confs/src/psiphon_options.dart';
import 'package:arsalan_confs/src/vpn_controller.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:async';

class _Hung extends FlutterSingBox {
  int stops = 0;
  @override
  Future<void> stopVpn() {
    stops++;
    return Completer<void>().future;
  }
}

void main() {
  test('presets only send supported protocols and opt in to LAN', () {
    final base = const PsiphonOptions().apply({
      'ListenInterface': 'any',
      'LimitTunnelProtocols': ['SSH'],
    });
    expect(base.containsKey('ListenInterface'), isFalse);
    expect(base.containsKey('LimitTunnelProtocols'), isFalse);
    const settings = PsiphonOptions(
      mode: PsiMode.cdn_fronting,
      country: 'GB',
      aggressive: true,
      cdn: {'TLS', 'QUIC'},
      lan: true,
      socks: 21000,
      http: 21001,
    );
    final config = PsiphonOptions.decode(settings.encode()).apply({});
    expect(config['ListenInterface'], 'any');
    expect(config['EgressRegion'], 'GB');
    expect(config['LocalHttpProxyPort'], 21001);
    expect(config['LimitTunnelProtocols'], [
      'FRONTED-MEEK-OSSH',
      'FRONTED-MEEK-QUIC-OSSH',
    ]);
    expect(
      const PsiphonOptions(
        mode: PsiMode.conduit,
      ).protocols.every((p) => p.startsWith('INPROXY-WEBRTC-')),
      isTrue,
    );
    expect(
      const PsiphonOptions(mode: PsiMode.normal).protocols,
      contains('OSSH'),
    );
    expect(
      () => const PsiphonOptions(socks: 20809).validate(),
      throwsFormatException,
    );
    expect(
      () =>
          const PsiphonOptions(mode: PsiMode.cdn_fronting, cdn: {}).validate(),
      throwsFormatException,
    );
  });
  test(
    'simultaneous cancellations share cleanup and leave the switch usable',
    () async {
      final engine = _Hung();
      final c = VpnController(engine: engine);
      final first = c.disconnect(), second = c.disconnect();
      expect(identical(first, second), isTrue);
      await first.timeout(const Duration(seconds: 5));
      expect(engine.stops, 1);
      expect(c.canConnect, isTrue);
      expect(c.isTransitioning, isFalse);
      c.dispose();
    },
  );
}
