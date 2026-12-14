import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'proxy_core.dart';
import 'transports.dart';

/// Only publish a listener after Tor itself reports a completed circuit.
class WindowsTor {
  Process? _process;
  int _generation = 0;
  static String get _root => p.join(p.dirname(Platform.resolvedExecutable), 'tor-bundle');
  static String get binary => p.join(_root, 'tor', 'tor.exe');

  static String get helper => p.join(_root, 'tor', 'pluggable_transports', 'lyrebird.exe');
  static bool get installed => Platform.isWindows && File(binary).existsSync();

  static int? progress(String line) {
    final match = RegExp(r'Bootstrapped (\d{1,3})%').firstMatch(line);
    if (match == null) return null;
    final value = int.parse(match[1]!);
    return value <= 100 ? value : null;
  }

  Future<LocalProxyCore> start(void Function(int) onProgress, void Function() onExit, {TorBridges bridges = const TorBridges.direct()}) async {
    final generation = ++_generation;
    final directory = await getApplicationSupportDirectory();
    final data = await Directory(p.join(directory.path, 'tor')).create(recursive: true);
    final config = File(p.join(data.path, 'torrc'));
    if (bridges.needsHelper && !File(helper).existsSync()) throw StateError('Lyrebird missing');
    final options = bridges.torrc('./tor/pluggable_transports/lyrebird.exe');
    await config.writeAsString('SocksPort auto\nLog notice stdout\n$options');
    if (generation != _generation) throw StateError('Tor cancelled');
    final process = await Process.start(binary, [
      '-f', config.path, '--DataDirectory', data.path,
      '--GeoIPFile', p.join(_root, 'data', 'geoip'),
      '--GeoIPv6File', p.join(_root, 'data', 'geoip6'),
      '--__OwningControllerProcess', pid.toString(),
    ], workingDirectory: _root);
    if (generation != _generation) {
      process.kill();
      throw StateError('Tor cancelled');
    }
    _process = process;
    final ready = Completer<int>();
    var running = false;
    var port = 0;
    var percent = 0;
    process.stdout.transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter()).listen((line) {
      if (ready.isCompleted || generation != _generation) return;
      final listener = RegExp(r'Opened Socks listener .*127\.0\.0\.1:(\d+)').firstMatch(line);
      if (listener != null) port = int.parse(listener[1]!);
      final value = progress(line);
      if (value != null && value > percent) {
        percent = value;
        onProgress(value);
      }
      if (percent == 100 && port > 0) ready.complete(port);
    });
    unawaited(process.stderr.drain<void>());
    unawaited(process.exitCode.then((_) {
      if (!ready.isCompleted) ready.completeError(StateError('Tor stopped'));
      if (identical(_process, process)) {
        _process = null;
        if (running) onExit();
      }
    }));
    final proxy = LocalProxyCore(
      host: '127.0.0.1', label: 'Tor',
      port: await ready.future.timeout(const Duration(seconds: 150)),
    );
    // Bootstrapping to 100 % only means Tor has a directory consensus. A real
    // SOCKS CONNECT proves a circuit can carry traffic, which is what the user
    // sees as "connected".
    var usable = false;
    for (var attempt = 0; attempt < 8 && generation == _generation; attempt++) {
      if (await proxy.connectTest()) {
        usable = true;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 750));
    }
    if (!usable || generation != _generation || _process != process) {
      throw StateError('Tor listener unavailable');
    }
    running = true;
    return proxy;
  }

  Future<void> stop() async {
    _generation++;
    final process = _process;
    _process = null;
    if (process != null) {
      process.kill();
      await process.exitCode.timeout(const Duration(seconds: 4), onTimeout: () => -1);
    }
  }
}
