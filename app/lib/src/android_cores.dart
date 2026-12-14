import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart' show MethodChannel, rootBundle;

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'proxy_core.dart';
import 'transports.dart';
import 'psiphon_config.dart';

const androidCoresChannel = MethodChannel('doomvpn/cores');

final class _PsiphonParameters extends Struct {
  @Size()
  external int size;

  external Pointer<Utf8> dataDirectory;
  external Pointer<Utf8> platform;
  external Pointer<Utf8> networkId;
  external Pointer<Int32> timeoutSeconds;
}

typedef _NativeStart =
    Pointer<Utf8> Function(
      Pointer<Utf8>,
      Pointer<Utf8>,
      Pointer<_PsiphonParameters>,
    );
typedef _NativeStop = Void Function();

int _startPsiphon(Map<String, String> files) {
  final library = DynamicLibrary.open(files['library']!);
  final start = library.lookupFunction<_NativeStart, _NativeStart>(
    'PsiphonTunnelStart',
  );
  final stop = library.lookupFunction<_NativeStop, void Function()>(
    'PsiphonTunnelStop',
  );
  return using((arena) {
    final config = jsonDecode(files['config']!) as Map<String, dynamic>
      ..remove('ListenInterface')
      ..['DisableLocalHTTPProxy'] = true
      ..['DisableLocalSocksProxy'] = false
      ..['LocalSocksProxyPort'] = 0
      ..['UseUnixDomainSockets'] = false;
    final options = arena<_PsiphonParameters>();
    options.ref
      ..size = sizeOf<_PsiphonParameters>()
      ..dataDirectory = files['data']!.toNativeUtf8(allocator: arena)
      ..platform = (Platform.isWindows ? 'Windows' : 'Android').toNativeUtf8(allocator: arena)
      ..networkId = 'UNKNOWN'.toNativeUtf8(allocator: arena)
      ..timeoutSeconds = (arena<Int32>()..value = 100);
    final response = start(
      jsonEncode(config).toNativeUtf8(allocator: arena),
      files['entries']!.toNativeUtf8(allocator: arena),
      options,
    );
    final value = response == nullptr
        ? null
        : jsonDecode(response.toDartString());
    final port = value is Map && value['Code'] == 0
        ? value['SOCKSProxyPort']
        : null;
    if (port is int && port > 0 && port <= 65535) return port;
    stop();
    throw StateError('Psiphon could not establish a tunnel.');
  });
}

/// Local backends for Android. The C ABI avoids loading a second gomobile
/// Java runtime into the app. Native start/stop calls run off the UI isolate.
class AndroidCores {
  Future<int>? _startingPsiphon;
  String? _psiphonLibrary;
  int _generation = 0;

  String get _dll => p.join(
    p.dirname(Platform.resolvedExecutable), 'psiphon', 'psiphontunnel.dll',
  );

  Future<bool> psiphonSupported() async {
    if (Platform.isWindows) return File(_dll).exists();
    return Platform.isAndroid &&
        (await androidCoresChannel.invokeMethod<bool>('psiphonSupported') ?? false);
  }

  Future<Map<String, String>?> _files() async {
    if (!await psiphonSupported()) return null;
    if (Platform.isWindows) {
      final support = await getApplicationSupportDirectory();
      final data = await Directory(p.join(support.path, 'psiphon')).create(recursive: true);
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
    final validated = parsePsiphonConfig(configuration, windows: Platform.isWindows);
    final staging = File('${target.path}.tmp');
    await staging.writeAsString(validated, flush: true);
    await staging.rename(target.path);
  }

  Future<Map<String, String>?> _configuredFiles({bool withEntries = false}) async {
    final files = await _files();
    if (files == null) return null;
    final saved = _override(files);
    if (await saved.exists()) {
      return {...files, 'config': parsePsiphonConfig(await saved.readAsString(), windows: Platform.isWindows), 'entries': ''};
    }
    if (files['config']!.isNotEmpty) return files;
    final config = await rootBundle.loadString('assets/psiphon/defaults.json');
    var entries = '';
    if (withEntries) {
      // Local development can still use the signed remote list alone.
      try {
        entries = await rootBundle.loadString('assets/psiphon/entries.txt', cache: false);
      } catch (_) {}
    }
    final folder = Directory(p.join(files['data']!, 'public'));
    if (withEntries) await folder.create(recursive: true);
    return {
      ...files, 'data': folder.path, 'entries': entries,
      'config': parsePsiphonConfig(config, windows: Platform.isWindows),
    };
  }

  Future<bool> psiphonAvailable() async => await _configuredFiles() != null;

  Future<LocalProxyCore> startTor(TorBridges bridges) async {
    final port = await androidCoresChannel.invokeMethod<int>('startTor', {
      'mode': bridges.mode, 'lines': bridges.lines,
    });
    if (port == null || port < 1 || port > 65535) {
      throw StateError('Tor did not provide a SOCKS listener.');
    }
    return LocalProxyCore(host: '127.0.0.1', port: port, label: 'Tor');
  }

  Future<LocalProxyCore> startPsiphon(
    List<String> protocols, {
    String? upstreamProxy,
  }) async {
    final generation = _generation;
    final files = await _configuredFiles(withEntries: true);
    if (files == null || generation != _generation) {
      throw StateError('No active Psiphon configuration.');
    }
    var config = files['config']!;
    final decoded = jsonDecode(config) as Map<String, dynamic>;
    decoded.remove('LimitTunnelProtocols');
    if (protocols.isNotEmpty) {
      if (!protocols.every(psiphonProtocols.contains)) throw const FormatException();
      decoded['LimitTunnelProtocols'] = protocols;
    }
    config = jsonEncode(decoded);
    if (upstreamProxy != null) {
      // Aether is the transport: Psiphon dials its brokers through the WARP
      // tunnel, so its tunnel is built from a censored-visible-free path.
      config = withUpstreamProxy(config, upstreamProxy);
    }
    files['config'] = config;
    final start = Isolate.run(() => _startPsiphon(files));
    _startingPsiphon = start;
    _psiphonLibrary = files['library'];
    try {
      final port = await start;
      if (generation != _generation)
        throw StateError('Psiphon startup cancelled.');
      return LocalProxyCore(host: '127.0.0.1', port: port, label: 'Psiphon');
    } finally {
      if (identical(_startingPsiphon, start)) _startingPsiphon = null;
    }
  }

  Future<void> stop() async {
    _generation++;
    final pending = _startingPsiphon;
    final libraryPath = _psiphonLibrary;
    _psiphonLibrary = null;
    try {
      if (Platform.isAndroid) await androidCoresChannel.invokeMethod<void>('stopTor');
    } finally {
      if (libraryPath != null) {
        // The upstream C API owns the result buffer until Stop. Wait for
        // Start to finish reading it before freeing it on a worker isolate.
        try {
          await pending;
        } catch (_) {
          // A failed Start is still followed by native cleanup.
        }
        await Isolate.run(() {
          DynamicLibrary.open(
            libraryPath,
          ).lookupFunction<_NativeStop, void Function()>('PsiphonTunnelStop')();
        });
      }
    }
  }
}
