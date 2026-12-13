import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../android_cores.dart';

import '../proxy_core.dart';
import 'xray_config.dart';

/// Where an Xray binary can come from, in priority order.
const _envVar = 'DOOM_XRAY_BIN';

/// Runs a packaged Android Xray or an installed Windows Xray process.
class XrayCore {
  XrayCore({this.socksPort = 10808, this.httpPort = 10809, Directory? workDir})
    : _injectedWorkDir = workDir;

  int socksPort;
  int httpPort;
  int _generation = 0;
  void Function()? onUnexpectedExit;

  /// Keep the chosen pair across in-session server changes. A different
  /// process may already be using the conventional 10808/10809 ports.
  Future<void> allocatePorts() async {
    final first = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    try {
      final second = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      socksPort = first.port;
      httpPort = second.port;
      await second.close();
    } finally {
      await first.close();
    }
  }

  /// A listener alone says nothing about reachability of the selected exit.
  Future<bool> verifyExit(Iterable<String> targets) async {
    final process = _process;
    for (final url in targets) {
      if (process == null || process != _process) return false;
      final client = HttpClient()..findProxy = (_) => findProxy;
      try {
        Future<bool> test() async {
          final request = await client.getUrl(Uri.parse(url));
          request.followRedirects = false;
          final result = await request.close();
          return result.statusCode == 204 && process == _process;
        }
        if (await test().timeout(const Duration(seconds: 5))) return true;
      } catch (_) {
        // Retry on a second independent HTTPS endpoint.
      } finally {
        client.close(force: true);
      }
    }
    return false;
  }
  final Directory? _injectedWorkDir;

  Process? _process;
  String? executable;

  static bool get isSupported => Platform.isWindows || Platform.isAndroid;

  /// Searches the documented locations for `xray.exe`.
  static Future<String?> findBinary() async {
    if (!isSupported) return null;
    if (Platform.isAndroid) {
      try {
        return await androidCoresChannel.invokeMethod<String>('xrayPath');
      } on PlatformException {
        return null;
      } on MissingPluginException {
        return null;
      }
    }
    final candidates = <String>[];
    final fromEnv = Platform.environment[_envVar];
    if (fromEnv != null && fromEnv.isNotEmpty) candidates.add(fromEnv);
    final appDir = File(Platform.resolvedExecutable).parent.path;
    candidates.add(p.join(appDir, 'xray', 'xray.exe'));
    candidates.add(p.join(appDir, 'xray.exe'));
    for (final candidate in candidates) {
      if (await File(candidate).exists()) return candidate;
    }
    return null;
  }

  bool get isRunning => _process != null;

  /// Starts Xray for [nodeTag] and waits for SOCKS5 negotiation.
  ///
  /// Throws [XrayException] with a readable reason; the caller shows it instead
  /// of claiming the tunnel is up.
  Future<void> start({
    required String profileJson,
    required String nodeTag,
  }) async {
    final previous = _generation;
    await stop();
    if (_generation != previous + 1) throw const XrayException('cancelled', 'Cancelled');
    final generation = _generation;
    final android = Platform.isAndroid
        ? await androidCoresChannel.invokeMapMethod<String, String>('xray')
        : null;
    final binary = Platform.isAndroid
        ? (android?['executable'])
        : await findBinary();
    if (binary == null) {
      throw const XrayException(
        'not_installed',
        'Xray is unavailable for this installation or device architecture.',
      );
    }
    executable = File(binary).absolute.path;
    final config = XrayConfig.build(
      profileJson,
      nodeTag: nodeTag,
      socksPort: socksPort,
      httpPort: httpPort,
    );
    if (config == null) {
      throw XrayException(
        'unsupported_node',
        'Xray cannot run node $nodeTag (unsupported protocol or transport).',
      );
    }

    final workDir = await _resolveWorkDir();
    final configFile = File(p.join(workDir.path, 'xray-config.json'));
    final Process process;
    try {
      await configFile.writeAsString(jsonEncode(config), flush: true);
      process = await Process.start(
        binary,
        ['run', '-c', configFile.path],
        workingDirectory: workDir.path,
        environment: {
          'XRAY_LOCATION_ASSET':
              android?['assets'] ?? File(binary).absolute.parent.path,
        },
        runInShell: false,
      );
    } on IOException {
      await _removeOwnedWorkDir(workDir);
      throw const XrayException(
        'launch_failed',
        'Xray could not start. Check the executable and its permissions.',
      );
    }
    if (generation != _generation) {
      process.kill();
      await process.exitCode;
      await _removeOwnedWorkDir(workDir);
      throw const XrayException('cancelled', 'Cancelled');
    }
    var ready = false;
    _process = process;
    unawaited(
      process.exitCode.then((_) async {
        if (identical(_process, process)) {
          _process = null;
          if (ready) onUnexpectedExit?.call();
        }
        await _removeOwnedWorkDir(workDir);
      }),
    );
    var log = '';
    process.stderr.listen((chunk) {
      if (log.length < 4000) log += utf8.decode(chunk, allowMalformed: true);
    });
    unawaited(process.stdout.drain<void>());
    final exitCode = await _waitForPortOrExit(process);
    ready = exitCode == null && _process == process;
    if (!ready) {
      if (identical(_process, process)) _process = null;
      throw XrayException(
        'xray_exited',
        'Xray stopped immediately (${log.trim().isEmpty ? 'exit $exitCode' : log.trim()}).',
      );
    }
  }

  Future<void> stop() async {
    _generation++;
    final process = _process;
    _process = null;
    if (process == null) return;
    try {
      process.kill();
      await process.exitCode.timeout(const Duration(seconds: 3));
    } catch (_) {
      // A process that cannot be reaped is still not ours to keep running.
    }
  }

  /// Returns the exit code when the process died, or null when the port opened.
  Future<int?> _waitForPortOrExit(Process process) async {
    final deadline = DateTime.now().add(const Duration(seconds: 8));
    var exited = false;
    int? exitCode;
    unawaited(
      process.exitCode.then((code) {
        exited = true;
        exitCode = code;
      }),
    );
    while (DateTime.now().isBefore(deadline)) {
      if (exited) return exitCode ?? -1;
      if (!identical(_process, process)) return -1;
      final proxy = LocalProxyCore(host: '127.0.0.1', port: socksPort);
      if (await proxy.isReachable(timeout: const Duration(milliseconds: 300)) &&
          !exited &&
          identical(_process, process)) {
        return null;
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    if (identical(_process, process)) await stop();
    return -1;
  }

  Future<Directory> _resolveWorkDir() async {
    final injected = _injectedWorkDir;
    if (injected != null) {
      await injected.create(recursive: true);
      return injected;
    }
    return Directory.systemTemp.createTemp('doomvpn-xray-');
  }

  Future<void> _removeOwnedWorkDir(Directory workDir) async {
    if (_injectedWorkDir != null) return;
    try {
      await workDir.delete(recursive: true);
    } on FileSystemException {
      // The process may still be releasing file handles on Windows.
    }
  }

  String get findProxy => 'PROXY 127.0.0.1:$httpPort';

  /// The Xray HTTP inbound, used for probes that speak HTTP proxying.
  int get probePort => httpPort;

  /// Minimal sing-box profile that keeps TUN, DNS and the local controller but
  /// sends everything to Xray's SOCKS inbound.
  ///
  /// Keeping `clash_api` means traffic totals and the throughput probe keep
  /// working; per-node latency is Xray's own concern, so the app skips the
  /// per-node sweep in this mode.
  static String singboxProfile({int mixedPort = 2080, int socksPort = 10808}) =>
      LocalProxyCore.singboxProfile(
        host: '127.0.0.1',
        port: socksPort,
        mixedPort: mixedPort,
      );
}

/// Failure from the Xray backend, with a stable [code] for the UI.
class XrayException implements Exception {
  const XrayException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'XrayException($code): $message';
}
