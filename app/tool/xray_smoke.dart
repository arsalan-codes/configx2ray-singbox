// End-to-end smoke test for the Xray backend against the real binary.
//
// Development-only. Usage:
//   set DOOM_XRAY_BIN=<path to xray.exe>
//   dart run tool/xray_smoke.dart <profile.json> <nodeTag>
import 'dart:io';

import 'package:arsalan_confs/src/xray/xray_core.dart';

Future<void> main(List<String> args) async {
  if (args.length < 2) {
    stderr.writeln('usage: dart run tool/xray_smoke.dart <profile> <nodeTag>');
    exitCode = 64;
    return;
  }
  final profile = await File(args[0]).readAsString();
  final tag = args[1];
  final binary = await XrayCore.findBinary();
  if (binary == null) {
    stderr.writeln('xray.exe not found (set DOOM_XRAY_BIN)');
    exitCode = 2;
    return;
  }
  stdout.writeln('binary=$binary');

  final work = Directory(
    '${Directory.systemTemp.path}${Platform.pathSeparator}xray-smoke',
  );
  final core = XrayCore(workDir: work);
  final watch = Stopwatch()..start();
  try {
    await core.start(profileJson: profile, nodeTag: tag);
    stdout.writeln('started in ${watch.elapsedMilliseconds} ms');

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..findProxy = (_) => core.findProxy.replaceFirst('PROXY ', 'PROXY ');
    // Probes must use the HTTP inbound, not the SOCKS one.
    client.findProxy = (_) => 'PROXY 127.0.0.1:${core.probePort}';
    final request = await client.getUrl(
      Uri.parse('https://cp.cloudflare.com/generate_204'),
    );
    final response = await request.close();
    await response.drain<void>();
    stdout.writeln('generate_204 status=${response.statusCode}');

    final speedRequest = await client.getUrl(
      Uri.parse('https://speed.cloudflare.com/__down?bytes=131072'),
    );
    final speedResponse = await speedRequest.close();
    var bytes = 0;
    final speedWatch = Stopwatch()..start();
    await for (final chunk in speedResponse) {
      bytes += chunk.length;
      if (bytes >= 131072) break;
    }
    speedWatch.stop();
    final mbps =
        bytes * 8 / (speedWatch.elapsedMicroseconds / 1e6) / 1e6;
    stdout.writeln(
      'download status=${speedResponse.statusCode} bytes=$bytes mbps=${mbps.toStringAsFixed(2)}',
    );
    client.close(force: true);
  } on XrayException catch (error) {
    stderr.writeln('failed: ${error.code} ${error.message}');
    exitCode = 3;
  } finally {
    await core.stop();
    stdout.writeln('stopped');
  }
}
