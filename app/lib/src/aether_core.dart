import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'android_cores.dart';
import 'proxy_core.dart';

/// Transport Aether should try. MASQUE is the default upstream and hides the
/// tunnel inside ordinary HTTPS traffic; WireGuard is the fastest when UDP is
/// not throttled; gool and mim nest a second hop for a different exit address.
enum AetherProtocol { masque, gool, wireguard, mim }

/// How hard Aether looks for a reachable Cloudflare edge before it gives up.
enum AetherScan { turbo, balanced, thorough, verified, ironclad }

/// User choices that change Aether's command line.
///
/// Kept small on purpose: the defaults work on most networks, and the extra
/// switches cover the two cases users actually hit — UDP being throttled
/// ([http2]) and a firewall resetting the TLS handshake ([strict]).
class AetherOptions {
  const AetherOptions({
    this.protocol = AetherProtocol.masque,
    this.scan = AetherScan.balanced,
    this.http2 = false,
    this.strict = false,
  });

  final AetherProtocol protocol;
  final AetherScan scan;

  /// Carry MASQUE over TCP/TLS instead of QUIC when UDP is blocked.
  final bool http2;

  /// Fragment the ClientHello and use the `gfw` obfuscation profile.
  final bool strict;

  AetherOptions copyWith({
    AetherProtocol? protocol,
    AetherScan? scan,
    bool? http2,
    bool? strict,
  }) => AetherOptions(
    protocol: protocol ?? this.protocol,
    scan: scan ?? this.scan,
    http2: http2 ?? this.http2,
    strict: strict ?? this.strict,
  );

  Map<String, dynamic> toJson() => {
    'protocol': protocol.name,
    'scan': scan.name,
    'http2': http2,
    'strict': strict,
  };

  static AetherOptions fromJson(Object? value) {
    if (value is! Map) return const AetherOptions();
    final protocol = AetherProtocol.values
        .where((item) => item.name == value['protocol'])
        .firstOrNull;
    final scan = AetherScan.values
        .where((item) => item.name == value['scan'])
        .firstOrNull;
    final http2 = value['http2'];
    final strict = value['strict'];
    return AetherOptions(
      protocol: protocol ?? AetherProtocol.masque,
      scan: scan ?? AetherScan.balanced,
      http2: http2 is bool && http2,
      strict: strict is bool && strict,
    );
  }

  String get protocolFlag => switch (protocol) {
    AetherProtocol.masque => '--masque',
    AetherProtocol.gool => '--gool',
    AetherProtocol.wireguard => '--wg',
    AetherProtocol.mim => '--mim',
  };

  List<String> arguments({required int port, required String config}) => [
    protocolFlag,
    '--bind',
    '127.0.0.1:$port',
    '--config',
    config,
    // Answering every prompt explicitly keeps the process headless.
    '-4',
    '--scan',
    scan.name,
    if (strict) ...['--noize', 'gfw', '--fragment'],
    if (http2 && protocol != AetherProtocol.wireguard) '--h2',
    // The default MASQUE deadline is 30 s, which is short for a full scan on a
    // slow mobile network. The connect watchdog still owns the real deadline.
    '--startup-secs',
    '120',
    '--quick-reconnect',
    '--log-level',
    'info',
  ];
}

/// Runs the pinned Aether binary and exposes its local SOCKS5 listener.
///
/// Aether owns discovery, registration and the tunnel itself. This class only
/// starts and stops the sidecar process; sing-box still carries TUN, DNS and
/// routing, exactly like the Tor and Psiphon integrations.
class AetherCore {
  AetherCore({Directory? workDir, this.startupTimeout = const Duration(seconds: 180)})
    : _injectedWorkDir = workDir;

  static const _envVar = 'DOOM_AETHER_BIN';

  final Directory? _injectedWorkDir;
  final Duration startupTimeout;

  Process? _process;
  int _generation = 0;
  int _port = 0;
  String? _lastLine;
  String? executable;

  static bool get isSupported => Platform.isWindows || Platform.isAndroid;

  bool get isRunning => _process != null;
  int get port => _port;

  /// Last line Aether wrote, kept for diagnostics only. It can contain
  /// upstream endpoints, so it is never shown to the user verbatim.
  String? get lastLine => _lastLine;

  /// Finds `aether.exe` next to the client (release layout) or via the
  /// `DOOM_AETHER_BIN` override. Android ships the executable in the APK's
  /// native library directory, where the installer restores the exec bit.
  static Future<String?> findBinary({
    String? appDir,
    Map<String, String>? environment,
  }) async {
    if (!isSupported) return null;
    if (Platform.isAndroid) {
      try {
        return await androidCoresChannel.invokeMethod<String>('aetherPath');
      } on PlatformException {
        return null;
      } on MissingPluginException {
        return null;
      }
    }
    final env = environment ?? Platform.environment;
    final override = env[_envVar];
    final candidates = <String>[
      if (override != null && override.isNotEmpty) override,
      p.join(appDir ?? File(Platform.resolvedExecutable).parent.path, 'aether', 'aether.exe'),
      p.join(appDir ?? File(Platform.resolvedExecutable).parent.path, 'aether.exe'),
    ];
    for (final candidate in candidates) {
      if (await File(candidate).exists()) return candidate;
    }
    return null;
  }

  /// Starts Aether and waits until its SOCKS5 listener answers.
  ///
  /// Throws [AetherException] when the binary is absent, the process exits, or
  /// no tunnel is established before [startupTimeout]. Nothing is reported as
  /// connected before the listener is actually serving.
  Future<LocalProxyCore> start({
    required AetherOptions options,
    void Function()? onExit,
  }) async {
    await stop();
    final generation = _generation;
    final binary = await findBinary();
    if (binary == null) {
      throw const AetherException(
        'not_installed',
        'Aether is unavailable for this installation or device architecture.',
      );
    }
    executable = File(binary).absolute.path;
    final workDir = await _resolveWorkDir();
    final config = p.join(workDir.path, 'aether.toml');
    final port = await _freePort();
    if (generation != _generation) {
      throw const AetherException('cancelled', 'Cancelled');
    }

    final Process process;
    try {
      process = await Process.start(
        binary,
        options.arguments(port: port, config: config),
        // Aether writes its identity and cached gateway next to the config;
        // the install directory may be read-only (Program Files, APK libs).
        workingDirectory: workDir.path,
        runInShell: false,
      );
    } on IOException {
      throw const AetherException(
        'launch_failed',
        'Aether could not start. Check the bundled executable and its permissions.',
      );
    }
    if (generation != _generation) {
      process.kill();
      await process.exitCode;
      throw const AetherException('cancelled', 'Cancelled');
    }

    _process = process;
    _port = port;
    var exited = false;
    var ready = false;
    process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(_remember);
    process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(_remember);
    unawaited(
      process.exitCode.then((_) async {
        exited = true;
        if (identical(_process, process)) {
          _process = null;
          if (ready) onExit?.call();
        }
      }),
    );

    final deadline = DateTime.now().add(startupTimeout);
    final proxy = LocalProxyCore(host: '127.0.0.1', port: port, label: 'Aether');
    while (DateTime.now().isBefore(deadline)) {
      if (exited || !identical(_process, process)) {
        if (identical(_process, process)) _process = null;
        throw const AetherException(
          'aether_exited',
          'Aether stopped before its tunnel was ready.',
        );
      }
      // A greeting only proves that the listener exists. A SOCKS CONNECT has
      // to succeed too, otherwise the app would report a tunnel that Aether
      // has not actually finished carrying traffic over.
      if (await _socksConnectWorks(port) &&
          !exited &&
          identical(_process, process)) {
        ready = true;
        return proxy;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    if (identical(_process, process)) await stop();
    throw const AetherException(
      'startup_timeout',
      'Aether could not establish a tunnel in time.',
    );
  }

  /// Issues a SOCKS5 CONNECT through Aether to a well-known HTTPS host.
  ///
  /// Only TCP is carried here, so no TLS stack or HTTP client is involved; the
  /// SOCKS success reply is the signal that the tunnel accepted real traffic.
  Future<bool> _socksConnectWorks(int port) async {
    Socket? socket;
    StreamIterator<List<int>>? iterator;
    try {
      socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(milliseconds: 500),
      );
      iterator = StreamIterator<List<int>>(socket);
      socket.add(const [5, 1, 0]);
      final greeting = await _readExact(iterator, 2);
      if (greeting == null || greeting[0] != 5 || greeting[1] != 0) {
        return false;
      }
      final host = utf8.encode('www.gstatic.com');
      // SOCKS5 carries the port as two bytes; 443 is 0x01 0xBB.
      socket.add([5, 1, 0, 3, host.length, ...host, 0x01, 0xBB]);
      final reply = await _readExact(iterator, 4);
      return reply != null && reply[0] == 5 && reply[1] == 0;
    } catch (_) {
      return false;
    } finally {
      await iterator?.cancel();
      socket?.destroy();
    }
  }

  Future<List<int>?> _readExact(StreamIterator<List<int>> iterator, int count) async {
    final bytes = <int>[];
    while (bytes.length < count) {
      if (!await iterator.moveNext().timeout(const Duration(seconds: 3))) {
        return null;
      }
      bytes.addAll(iterator.current);
    }
    return bytes;
  }

  void _remember(String line) {
    final trimmed = line.trim();
    if (trimmed.isNotEmpty) _lastLine = trimmed;
  }

  Future<void> stop() async {
    _generation++;
    final process = _process;
    _process = null;
    _port = 0;
    if (process == null) return;
    try {
      process.kill();
      await process.exitCode.timeout(const Duration(seconds: 4));
    } catch (_) {
      // A process that cannot be reaped is still not ours to keep running.
    }
  }

  /// A free loopback port that cannot collide with sing-box's own listeners.
  Future<int> _freePort() async {
    for (var attempt = 0; attempt < 8; attempt++) {
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = socket.port;
      await socket.close();
      if (port != 2080 && port != 9090) return port;
    }
    throw const AetherException('no_port', 'No local port is available for Aether.');
  }

  Future<Directory> _resolveWorkDir() async {
    final injected = _injectedWorkDir;
    if (injected != null) {
      await injected.create(recursive: true);
      return injected;
    }
    final support = await getApplicationSupportDirectory();
    final directory = Directory(p.join(support.path, 'aether'));
    await directory.create(recursive: true);
    return directory;
  }
}

/// Failure from the Aether backend, with a stable [code] for the UI.
class AetherException implements Exception {
  const AetherException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'AetherException($code): $message';
}
