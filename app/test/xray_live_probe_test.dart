import 'dart:convert';
import 'dart:io';

import 'package:arsalan_confs/src/tunnel_probe.dart';
import 'package:arsalan_confs/src/xray/xray_config.dart';
import 'package:flutter_test/flutter_test.dart';

/// Real end-to-end check of the Xray mapping against the live subscription.
///
/// Run with:
///   DOOM_XRAY_BIN=<xray.exe> DOOM_TEST_PROFILE=<arsalanConfs.json> \
///     flutter test test/xray_live_probe_test.dart
void main() {
  final binary = Platform.environment['DOOM_XRAY_BIN'];
  final profilePath = Platform.environment['DOOM_TEST_PROFILE'];

  test(
    'xray carries real traffic for at least one mapped node',
    () async {
      final profile = File(profilePath!).readAsStringSync();
      final tags = XrayConfig.supportedTags(profile);
      expect(tags, isNotEmpty, reason: 'the profile has no node Xray can run');

      final work = await Directory.systemTemp.createTemp('xray-live-');
      final details = <String>[];
      var working = 0;
      try {
        for (final tag in tags.take(8)) {
          final config = XrayConfig.build(
            profile,
            nodeTag: tag,
            socksPort: 10808,
            httpPort: 10809,
          );
          expect(config, isNotNull, reason: 'mapping failed for $tag');
          final file = File('${work.path}/$tag.json');
          await file.writeAsString(jsonEncode(config));
          final process = await Process.start(
            binary!,
            ['run', '-c', file.path],
            workingDirectory: work.path,
            runInShell: false,
          );
          final stderr = StringBuffer();
          process.stderr
              .transform(const Utf8Decoder(allowMalformed: true))
              .listen(stderr.write);
          var ok = false;
          for (var attempt = 0; attempt < 6 && !ok; attempt++) {
            await Future<void>.delayed(const Duration(milliseconds: 700));
            ok = await TunnelProbe.reachable(
              findProxy: 'PROXY 127.0.0.1:10809',
              targets: const ['https://cp.cloudflare.com/generate_204'],
              timeout: const Duration(seconds: 5),
            );
          }
          details.add('$tag ${ok ? 'OK' : 'dead'}');
          if (ok) working++;
          process.kill();
          await process.exitCode.timeout(
            const Duration(seconds: 3),
            onTimeout: () => -1,
          );
          if (working >= 2) break;
        }
      } finally {
        await work.delete(recursive: true);
      }
      // ignore: avoid_print
      print('xray nodes: ${details.join(', ')}');
      expect(working, greaterThan(0), reason: 'no Xray node carried traffic');
    },
    timeout: const Timeout(Duration(minutes: 4)),
    skip: binary == null || profilePath == null
        ? 'Set DOOM_XRAY_BIN and DOOM_TEST_PROFILE for the live Xray check.'
        : false,
  );
}
