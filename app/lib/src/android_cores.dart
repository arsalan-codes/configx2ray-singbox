import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart' show MethodChannel;

import 'proxy_core.dart';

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
      ..platform = 'Android'.toNativeUtf8(allocator: arena)
      ..timeoutSeconds = (arena<Int32>()..value = 55);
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

  Future<bool> psiphonAvailable() async =>
      await androidCoresChannel.invokeMethod<bool>('psiphonAvailable') ?? false;

  Future<LocalProxyCore> startTor() async {
    final port = await androidCoresChannel.invokeMethod<int>('startTor');
    if (port == null || port < 1 || port > 65535) {
      throw StateError('Tor did not provide a SOCKS listener.');
    }
    return LocalProxyCore(host: '127.0.0.1', port: port, label: 'Tor');
  }

  Future<LocalProxyCore> startPsiphon() async {
    final generation = _generation;
    final files = await androidCoresChannel.invokeMapMethod<String, String>(
      'psiphon',
    );
    if (files == null || generation != _generation) {
      throw StateError('This APK has no active Psiphon provisioning.');
    }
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
      await androidCoresChannel.invokeMethod<void>('stopTor');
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
