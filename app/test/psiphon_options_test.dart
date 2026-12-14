import 'package:arsalan_confs/src/psiphon_options.dart';
import 'package:arsalan_confs/src/vpn_controller.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:arsalan_confs/src/i18n/language.dart';
import 'package:arsalan_confs/src/i18n/app_strings.dart';
import 'package:arsalan_confs/src/ui/psiphon_settings.dart';

class _Hung extends FlutterSingBox {
  int stops = 0;
  @override
  Future<void> stopVpn() {
    stops++;
    return Completer<void>().future;
  }
}

void main() {
  testWidgets(
    'phone settings expose the presets and update the CDN selection',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = VpnController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: const Scaffold(),
          initialRoute: '/settings',
          routes: {
            '/settings': (_) => PsiphonSettings(controller, const AppStrings(AppLanguage.en)),
          },
        ),
      );
      await tester.tap(find.byKey(const ValueKey('psi-mode')));
      await tester.pumpAndSettle();
      for (final name in ['normal', 'conduit', 'cdn_fronting']) {
        expect(find.text(name), findsWidgets);
      }
      await tester.tap(find.text('cdn_fronting').last);
      await tester.pumpAndSettle();
      final chip = find.widgetWithText(FilterChip, 'QUIC');
      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(tester.widget<FilterChip>(chip).selected, isFalse);
      await tester.tap(find.text('Save Psiphon Settings'));
      await tester.pumpAndSettle();
      expect(controller.psi.mode, PsiMode.cdn_fronting);
      expect(controller.psi.cdn, {'TLS', 'HTTP'});
      expect(tester.takeException(), isNull);
    },
  );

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
