import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'psiphon_options.dart';
import 'package:flutter/services.dart' show MethodChannel, rootBundle;

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'proxy_core.dart';
import 'transports.dart';
import 'psiphon_config.dart';

const androidCoresChannel = MethodChannel('doomvpn/cores');

/// Psiphon's C API blocks during startup and frees its result on Stop.
/// A separate worker owns the entire native lifetime, including on Windows.
class AndroidCores {
  Process? _psiphon;
  int _generation = 0;

  String get worker => p.join(
    p.dirname(Platform.resolvedExecutable),
    'psiphon',
    'doom_psiphon.exe',
  );

  String get _dll => p.join(
    p.dirname(Platform.resolvedExecutable),
    'psiphon',
    'psiphontunnel.dll',
  );

  Future<bool> psiphonSupported() async {
    if (Platform.isWindows)
      return File(worker).existsSync() && File(_dll).existsSync();
    return Platform.isAndroid &&
        (await androidCoresChannel.invokeMethod<bool>('psiphonSupported') ??
            false);
  }

  Future<Map<String, String>?> _files() async {
    if (!await psiphonSupported()) return null;
    if (Platform.isWindows) {
      final support = await getApplicationSupportDirectory();
      final data = await Directory(
        p.join(support.path, 'psiphon'),
      ).create(recursive: true);
      return {'library': _dll, 'config': '', 'entries': '', 'data': data.path};
    }
    return androidCoresChannel.invokeMapMethod<String, String>('psiphon');
  }

  File _override(Map<String, String> files) =>
      File(p.join(files['data']!, 'distribution.json'));

  Future<void> configurePsiphon(String? configuration) async {
    final files = await _files();
    if (files == null) throw StateError('Unsupported Psiphon library');
    final target = _override(files);
    if (configuration == null) {
      if (await target.exists()) await target.delete();
      return;
    }
    final validated = parsePsiphonConfig(
      configuration,
      windows: Platform.isWindows,
    );
    final staging = File('${target.path}.tmp');
    await staging.writeAsString(validated, flush: true);
    await staging.rename(target.path);
  }

  Future<Map<String, String>?> _configuredFiles({
    bool withEntries = false,
  }) async {
    final files = await _files();
    if (files == null) return null;
    final saved = _override(files);
    if (await saved.exists()) {
      return {
        ...files,
        'config': parsePsiphonConfig(
          await saved.readAsString(),
          windows: Platform.isWindows,
        ),
        'entries': '',
      };
    }
    if (files['config']!.isNotEmpty) return files;
    final config = await rootBundle.loadString('assets/psiphon/defaults.json');
    var entries = '';
    if (withEntries) {
      // Local development can still use the signed remote list alone.
      try {
        entries = await rootBundle.loadString(
          'assets/psiphon/entries.txt',
          cache: false,
        );
      } catch (_) {}
    }
    final folder = Directory(p.join(files['data']!, 'public'));
    if (withEntries) await folder.create(recursive: true);
    return {
      ...files,
      'data': folder.path,
      'entries': entries,
      'config': parsePsiphonConfig(config, windows: Platform.isWindows),
    };
  }

  Future<bool> psiphonAvailable() async => await _configuredFiles() != null;

  Future<LocalProxyCore> startTor(TorBridges bridges) async {
    final port = await androidCoresChannel.invokeMethod<int>('startTor', {
      'mode': bridges.mode,
      'lines': bridges.lines,
    });
    if (port == null || port < 1 || port > 65535) {
      throw StateError('Tor did not provide a SOCKS listener.');
    }
    return LocalProxyCore(host: '127.0.0.1', port: port, label: 'Tor');
  }

  Future<LocalProxyCore> startPsiphon(
    PsiphonOptions options, {
    String? upstreamProxy,
    required void Function() onExit,
  }) async {
    final generation = _generation;
    final files = await _configuredFiles(withEntries: options.builtIn);
    if (files == null || generation != _generation || _psiphon != null) {
      throw StateError('No active Psiphon configuration.');
    }
    var config = jsonEncode(options.apply(jsonDecode(files['config']!)));
    if (upstreamProxy != null)
      config = withUpstreamProxy(config, upstreamProxy);
    final library = files['library']!;
    final executable = Platform.isWindows
        ? worker
        : p.join(p.dirname(library), 'libdoom_psiphon.so');
    final process = await Process.start(executable, [
      library,
    ], workingDirectory: files['data']);
    if (generation != _generation) {
      process.kill(ProcessSignal.sigkill);
      throw StateError('Cancelled');
    }
    _psiphon = process;
    final reply = Completer<int>();
    var running = false;
    unawaited(process.stderr.drain<void>());
    process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((line) {
          if (!line.startsWith('RESULT ') || reply.isCompleted) return;
          try {
            final response = jsonDecode(line.substring(7));
            if (response['Code'] == 0 &&
                response['SOCKSProxyPort'] == options.socks &&
                response['HTTPProxyPort'] == options.http) {
              reply.complete(options.socks);
              return;
            }
          } catch (_) {}
          reply.completeError(
            StateError('Psiphon could not start both listeners.'),
          );
        });
    unawaited(
      process.exitCode.then((_) {
        if (!reply.isCompleted)
          reply.completeError(StateError('Psiphon worker stopped.'));
        if (identical(_psiphon, process)) {
          _psiphon = null;
          if (running) onExit();
        }
      }),
    );
    // Attach an error handler before writing: an early loader failure closes
    // both pipes before the main isolate resumes.
    final ready = reply.future.timeout(const Duration(seconds: 105));
    unawaited(ready.then<void>((_) {}, onError: (_) {}));
    unawaited(process.stdin.done.catchError((_) {}));
    for (final field in [
      config,
      options.builtIn ? files['entries']! : '',
      files['data']!,
    ]) {
      final bytes = utf8.encode(field);
      final size = ByteData(4)..setUint32(0, bytes.length, Endian.little);
      process.stdin.add(size.buffer.asUint8List());
      process.stdin.add(bytes);
    }
    await process.stdin.flush();
    final port = await ready;
    if (generation != _generation || !identical(process, _psiphon))
      throw StateError('Cancelled');
    running = true;
    return LocalProxyCore(host: '127.0.0.1', port: port, label: 'Psiphon');
  }

  Future<void> stop() async {
    _generation++;
    final process = _psiphon;
    _psiphon = null;
    if (process != null) {
      unawaited(process.stdin.close().catchError((_) {}));
      try {
        await process.exitCode.timeout(const Duration(milliseconds: 1200));
      } on TimeoutException {
        process.kill(ProcessSignal.sigkill);
        await process.exitCode.timeout(
          const Duration(seconds: 1),
          onTimeout: () => -1,
        );
      }
    }
    if (Platform.isAndroid) {
      await androidCoresChannel
          .invokeMethod<void>('stopTor')
          .timeout(const Duration(seconds: 2));
    }
  }
}
