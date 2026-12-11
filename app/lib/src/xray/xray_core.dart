import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'xray_config.dart';

/// Where an Xray binary can come from, in priority order.
const _envVar = 'DOOM_XRAY_BIN';

/// Runs an Xray-core process next to the app and exposes it as a local proxy.
///
/// The app never ships a binary it cannot verify: [findBinary] only returns a
/// path that exists, and every platform other than Windows reports
/// [isSupported] false because Android needs a native library (libXray), not an
/// executable. The setting is therefore hidden where it would not work instead
/// of failing at connect time.
class XrayCore {
  XrayCore({this.socksPort = 10808, this.httpPort = 10809, Directory? workDir})
    : _injectedWorkDir = workDir;

  final int socksPort;
  final int httpPort;
  final Directory? _injectedWorkDir;

  Process? _process;

  static bool get isSupported => Platform.isWindows;

  /// Searches the documented locations for `xray.exe`.
  static Future<String?> findBinary() async {
    if (!isSupported) return null;
    final candidates = <String>[];
    final fromEnv = Platform.environment[_envVar];
    if (fromEnv != null && fromEnv.isNotEmpty) candidates.add(fromEnv);
    candidates.add(p.join(File(Platform.resolvedExecutable).parent.path, 'xray.exe'));
    candidates.add(
      p.join(File(Platform.resolvedExecutable).parent.path, 'xray', 'xray.exe'),
    );
    candidates.add(p.join(Directory.systemTemp.path, 'xray', 'xray.exe'));
    for (final candidate in candidates) {
      if (await File(candidate).exists()) return candidate;
    }
    return null;
  }

  bool get isRunning => _process != null;

  /// Starts Xray for [nodeTag] and resolves once the local proxy accepts TCP.
  ///
  /// Throws [XrayException] with a readable reason; the caller shows it instead
  /// of claiming the tunnel is up.
  Future<void> start({
    required String profileJson,
    required String nodeTag,
  }) async {
    await stop();
    final binary = await findBinary();
    if (binary == null) {
      throw const XrayException(
        'not_installed',
        'Xray is not installed. Place xray.exe next to the app or set DOOM_XRAY_BIN.',
      );
    }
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
    await configFile.writeAsString(jsonEncode(config), flush: true);

    final process = await Process.start(
      binary,
      ['run', '-c', configFile.path],
      workingDirectory: workDir.path,
      runInShell: false,
    );
    _process = process;
    var log = '';
    process.stderr.listen((chunk) {
      if (log.length < 4000) log += utf8.decode(chunk, allowMalformed: true);
    });
    unawaited(process.stdout.drain<void>());
    final exitCode = await _waitForPortOrExit(process);
    if (exitCode != null) {
      _process = null;
      throw XrayException(
        'xray_exited',
        'Xray stopped immediately (${log.trim().isEmpty ? 'exit $exitCode' : log.trim()}).',
      );
    }
  }

  Future<void> stop() async {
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
      try {
        final socket = await Socket.connect(
          InternetAddress.loopbackIPv4,
          socksPort,
          timeout: const Duration(milliseconds: 300),
        );
        socket.destroy();
        return null;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
    }
    await stop();
    return -1;
  }

  Future<Directory> _resolveWorkDir() async {
    final injected = _injectedWorkDir;
    if (injected != null) {
      await injected.create(recursive: true);
      return injected;
    }
    // The config only has to survive until the process starts, so the system
    // temp directory is enough and needs no plugin.
    final dir = Directory(p.join(Directory.systemTemp.path, 'doomvpn-xray'));
    await dir.create(recursive: true);
    return dir;
  }

  String get findProxy => 'PROXY 127.0.0.1:$socksPort';

  /// The Xray HTTP inbound, used for probes that speak HTTP proxying.
  int get probePort => httpPort;

  /// Minimal sing-box profile that keeps TUN, DNS and the local controller but
  /// sends everything to Xray's SOCKS inbound.
  ///
  /// Keeping `clash_api` means traffic totals and the throughput probe keep
  /// working; per-node latency is Xray's own concern, so the app skips the
  /// per-node sweep in this mode.
  static String singboxProfile({
    int mixedPort = 2080,
    int socksPort = 10808,
  }) {
    return jsonEncode({
      'log': {'level': 'warn'},
      'dns': {
        'servers': [{'tag': 'dns-local', 'type': 'local'}],
        'final': 'dns-local',
      },
      'inbounds': [
        {
          'type': 'tun',
          'tag': 'tun-in',
          'address': ['172.19.0.1/30', 'fdfe:dcba:9876::1/126'],
          'mtu': 1400,
          'auto_route': true,
          'stack': 'mixed',
        },
        {
          'type': 'mixed',
          'tag': 'mixed-in',
          'listen': '127.0.0.1',
          'listen_port': mixedPort,
        },
      ],
      'outbounds': [
        {
          'type': 'socks',
          'tag': 'xray',
          'server': '127.0.0.1',
          'server_port': socksPort,
          'version': '5',
        },
        {'type': 'direct', 'tag': 'direct'},
        {'type': 'block', 'tag': 'block'},
      ],
      'route': {
        'rules': [
          {'action': 'sniff'},
          {'protocol': 'dns', 'action': 'hijack-dns'},
          {'ip_is_private': true, 'outbound': 'direct'},
        ],
        'final': 'xray',
        'auto_detect_interface': true,
        'default_domain_resolver': 'dns-local',
      },
      'experimental': {
        'cache_file': {'enabled': true},
        'clash_api': {
          'external_controller': '127.0.0.1:9090',
          'default_mode': 'rule',
        },
      },
    });
  }
}

/// Failure from the Xray backend, with a stable [code] for the UI.
class XrayException implements Exception {
  const XrayException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'XrayException($code): $message';
}
