import 'dart:convert';
import 'dart:io';

import 'package:arsalan_confs/src/aether_core.dart';
import 'package:arsalan_confs/src/models/server_info.dart';
import 'package:arsalan_confs/src/proxy_chain.dart';
import 'package:arsalan_confs/src/proxy_core.dart';
import 'package:arsalan_confs/src/tunnel_probe.dart';
import 'package:flutter_test/flutter_test.dart';

/// End-to-end check of the `Aether → server` chain with the real pieces:
/// the Aether sidecar, the chain profile builder and sing-box.
///
/// Run with:
///   DOOM_AETHER_BIN=<aether.exe> DOOM_SINGBOX_BIN=<sing-box.exe> \
///   DOOM_TEST_PROFILE=<arsalanConfs.json> flutter test test/chain_live_test.dart
void main() {
  final aetherBinary = Platform.environment['DOOM_AETHER_BIN'];
  final singboxBinary = Platform.environment['DOOM_SINGBOX_BIN'];
  final profilePath = Platform.environment['DOOM_TEST_PROFILE'];

  test(
    'an Aether gateway carries traffic to a subscription server',
    () async {
      final profile = File(profilePath!).readAsStringSync();
      final feed = ChainCatalog.parse(profile, ServerCatalog.parse(profile));
      expect(feed.nodes, isNotEmpty, reason: 'no chain-capable node');

      final work = await Directory.systemTemp.createTemp('chain-live-');
      final aether = AetherCore(
        workDir: Directory('${work.path}/aether'),
        startupTimeout: const Duration(seconds: 120),
      );
      final tried = <String>[];
      var working = false;
      try {
        final gateway = await aether.start(
          options: const AetherOptions(scan: AetherScan.turbo),
        );
        expect(gateway.protocol, LocalProxyProtocol.socks);

        for (final id in feed.nodes.keys.take(4)) {
          final plan = ProxyChain(entry: ChainEntry.aether, ids: [id]);
          final profileJson = _withoutTun(feed.build(plan, gateway: gateway));
          final file = File('${work.path}/chain.json');
          await file.writeAsString(profileJson);
          final process = await Process.start(
            singboxBinary!,
            ['run', '-c', file.path, '-D', work.path],
            workingDirectory: work.path,
            runInShell: false,
          );
          final errors = StringBuffer();
          process.stderr
              .transform(const Utf8Decoder(allowMalformed: true))
              .listen(errors.write);
          var ok = false;
          for (var attempt = 0; attempt < 5 && !ok; attempt++) {
            await Future<void>.delayed(const Duration(milliseconds: 900));
            ok = await TunnelProbe.reachable(
              findProxy: 'PROXY 127.0.0.1:2080',
              timeout: const Duration(seconds: 5),
            );
          }
          process.kill();
          await process.exitCode.timeout(
            const Duration(seconds: 3),
            onTimeout: () => -1,
          );
          tried.add('$id ${ok ? 'OK' : 'dead'}');
          if (ok) {
            working = true;
            break;
          }
        }
      } finally {
        await aether.stop();
        await work.delete(recursive: true);
      }
      // ignore: avoid_print
      print('aether chain: ${tried.join(', ')}');
      expect(working, isTrue, reason: 'the Aether gateway carried no traffic');
    },
    timeout: const Timeout(Duration(minutes: 6)),
    skip: aetherBinary == null || singboxBinary == null || profilePath == null
        ? 'Set DOOM_AETHER_BIN, DOOM_SINGBOX_BIN and DOOM_TEST_PROFILE.'
        : false,
  );
}

/// The chain profile is written for the OS tunnel; a local probe only needs
/// the mixed inbound, and a TUN device requires administrator rights.
String _withoutTun(String profile) {
  final decoded = jsonDecode(profile) as Map<String, dynamic>;
  final inbounds = (decoded['inbounds'] as List)
      .whereType<Map<String, dynamic>>()
      .where((inbound) => inbound['type'] != 'tun')
      .toList();
  decoded['inbounds'] = inbounds;
  decoded['log'] = {'level': 'info', 'timestamp': true};
  return jsonEncode(decoded);
}
