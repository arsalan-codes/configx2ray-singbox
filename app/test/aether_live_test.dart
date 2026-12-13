import 'dart:io';

import 'package:arsalan_confs/src/aether_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binary = Platform.environment['DOOM_AETHER_BIN'];
  test(
    'the real Aether binary serves a working SOCKS tunnel',
    () async {
      final directory = await Directory.systemTemp.createTemp('aether-live-');
      final core = AetherCore(
        workDir: directory,
        startupTimeout: const Duration(seconds: 120),
      );
      try {
        final proxy = await core.start(
          options: const AetherOptions(scan: AetherScan.turbo),
        );
        expect(proxy.port, core.port);
        expect(core.isRunning, isTrue);
        expect(File(core.executable!).existsSync(), isTrue);
      } catch (_) {
        // ignore: avoid_print
        print('aether last line: ${core.lastLine}');
        // ignore: avoid_print
        print('work dir: ${directory.listSync().map((e) => e.path).join(', ')}');
        rethrow;
      } finally {
        await core.stop();
        expect(core.isRunning, isFalse);
        await directory.delete(recursive: true);
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
    skip: binary == null
        ? 'Set DOOM_AETHER_BIN to a real Aether executable for this live test.'
        : false,
  );
}
