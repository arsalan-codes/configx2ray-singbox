import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../lib/src/proxy_core.dart';
import '../lib/src/transports.dart';
import '../lib/src/xray/xray_config.dart';

/// Exercise the packaged binaries with a loopback-only origin. No real
/// subscription credentials or remote servers are required for this check.
Future<void> main(List<String> args) async {
  final root = Directory(args.single).absolute.path;
  final tor = '$root/tor-bundle/tor/tor.exe';
  final xray = '$root/xray/xray.exe';
  final temp = await Directory.systemTemp.createTemp('doom-qa-');
  final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final socks = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final http = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final socksPort = socks.port;
  final httpPort = http.port;
  var requests = 0;
  origin.listen((request) async {
    requests++;
    request.response.statusCode = 204;
    await request.response.close();
  });
  final client = HttpClient()..findProxy = (_) => 'PROXY 127.0.0.1:$httpPort';
  Process? process;
  try {
    final library = File('$root/psiphon/psiphontunnel.dll');
    if (await library.exists()) {
      // Check the packaged C/Go ABI without contacting live Psiphon servers.
      final worker = await Process.start('$root/psiphon/doom_psiphon.exe', [library.absolute.path]);
      try {
        final reply = worker.stdout.transform(utf8.decoder).join();
        worker.stderr.drain<void>();
        for (final value in ['{}', '', temp.path]) {
          final data = utf8.encode(value);
          worker.stdin.add((ByteData(4)..setUint32(0, data.length, Endian.little)).buffer.asUint8List());
          worker.stdin.add(data);
        }
        await worker.stdin.close();
        final code = await worker.exitCode.timeout(const Duration(seconds: 20));
        if (code != 0 || !(await reply).contains('RESULT {"Code":2')) {
          throw StateError('Psiphon worker ABI check failed (exit $code)');
        }
      } finally {
        worker.kill();
      }
    }
    final torrc = File('${temp.path}/torrc');
    final bridgeMap = jsonDecode(await File('assets/tor/public.json').readAsString());
    final bridges = TorBridges.parse('mixed', (bridgeMap as Map).values.whereType<List>().expand((l) => l).join('\n'));
    final transport = bridges.torrc('./tor/pluggable_transports/lyrebird.exe');
    await torrc.writeAsString('SocksPort auto\nLog notice stdout\n$transport');
    final torResult = await Process.run(tor, [
      '--verify-config', '-f', torrc.path, '--DataDirectory', temp.path,
      '--GeoIPFile', '$root/tor-bundle/data/geoip',
      '--GeoIPv6File', '$root/tor-bundle/data/geoip6',
      '--__OwningControllerProcess', pid.toString(),
    ], workingDirectory: '$root/tor-bundle');
    if (torResult.exitCode != 0) throw StateError('Tor config failed: ${torResult.stdout}');
    final profile = jsonEncode({'outbounds': [
      {'tag':'qa', 'type':'socks', 'server':'127.0.0.1', 'server_port': 1},
    ]});
    final config = XrayConfig.build(profile, nodeTag: 'qa',
        socksPort: socksPort, httpPort: httpPort)!;
    final file = File('${temp.path}/test.json');
    await file.writeAsString(jsonEncode(config));
    await socks.close();
    await http.close();
    process = await Process.start(xray, ['run', '-c', file.path],
        workingDirectory: temp.path, environment: {'XRAY_LOCATION_ASSET': '$root/xray'});
    final proxy = LocalProxyCore(host: '127.0.0.1', port: socksPort);
    var ready = false;
    for (var i = 0; i < 50 && !ready; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      ready = await proxy.isReachable();
    }
    if (!ready) throw StateError('Xray SOCKS handshake failed');
    final request = await client.getUrl(Uri.parse('http://127.0.0.1:${origin.port}/'));
    final response = await request.close().timeout(const Duration(seconds: 6));
    if (requests != 1 || response.statusCode != 204) throw StateError('Xray HTTP check failed');
  } finally {
    process?.kill();
    await process?.exitCode;
    client.close(force: true);
    await origin.close(force: true);
    await temp.delete(recursive: true);
  }
}
