import 'dart:async';
import 'dart:convert';
import 'dart:io';

enum LocalProxyProtocol { socks, http }

/// A proxy supplied by a service already running on the device.
class LocalProxyCore {
  const LocalProxyCore({
    required this.host,
    required this.port,
    this.label = '',
    this.protocol = LocalProxyProtocol.socks,
  });

  final String host;
  final int port;
  final String label;
  final LocalProxyProtocol protocol;

  static const tor = LocalProxyCore(host: '127.0.0.1', port: 9050, label: 'Tor');
  static const psiphonCandidates = [8080, 1080, 2020];
  static const psiphon = LocalProxyCore(
    host: '127.0.0.1',
    port: 8080,
    label: 'Psiphon',
    protocol: LocalProxyProtocol.http,
  );

  String get authority => host.contains(':') ? '[$host]:$port' : '$host:$port';

  /// Proves that the proxy accepts a real connection to [destination].
  ///
  /// [isReachable] only reads the SOCKS greeting, which a listener answers
  /// before it has a working upstream: Tor before its first circuit, Aether
  /// before its tunnel, a custom proxy before its own outbound is up. This
  /// method completes the CONNECT handshake instead, so a false "connected"
  /// state cannot survive it.
  Future<bool> canRelay() async =>
      await connectTest() || await connectTest(host_: 'www.gstatic.com');

  Future<bool> connectTest({
    Duration timeout = const Duration(milliseconds: 2500),
    String host_ = 'cp.cloudflare.com',
    int port_ = 443,
  }) async {
    if (host.isEmpty || port <= 0 || port > 65535) return false;
    Socket? socket;
    _SocketReader? reader;
    try {
      socket = await Socket.connect(host, port, timeout: timeout);
      if (protocol == LocalProxyProtocol.http) {
        socket.write('CONNECT $host_:$port_ HTTP/1.1\r\n'
            'Host: $host_:$port_\r\n\r\n');
        final received = <int>[];
        return await socket.timeout(timeout).any((chunk) {
          received.addAll(chunk);
          final end = received.indexOf(10);
          if (end < 0 && received.length < 1024) return false;
          final status = end < 0 ? '' : latin1.decode(received.take(end).toList());
          return RegExp(r'^HTTP/1\.[01] 200(?: |\r|$)').hasMatch(status);
        }).timeout(timeout);
      }
      // One reader for the whole exchange: a Socket stream accepts a single
      // subscription, so a second listen would fail with StateError.
      reader = _SocketReader(socket);
      socket.add(const [5, 1, 0]);
      final greeting = await reader.read(2, timeout);
      if (greeting == null || greeting[0] != 5 || greeting[1] != 0) return false;
      final name = utf8.encode(host_);
      socket.add([
        5, 1, 0, 3, name.length, ...name,
        (port_ >> 8) & 0xFF, port_ & 0xFF,
      ]);
      final reply = await reader.read(4, timeout);
      return reply != null && reply[0] == 5 && reply[1] == 0;
    } catch (_) {
      return false;
    } finally {
      await reader?.close();
      socket?.destroy();
    }
  }

  /// Requires a SOCKS5 greeting or a successful HTTP CONNECT response.
  Future<bool> isReachable({
    Duration timeout = const Duration(milliseconds: 1500),
  }) async {
    if (host.isEmpty || port <= 0 || port > 65535) return false;
    Socket? socket;
    try {
      socket = await Socket.connect(host, port, timeout: timeout);
      final received = <int>[];
      if (protocol == LocalProxyProtocol.socks) {
        socket.add(const [5, 1, 0]);
        return await socket.timeout(timeout).any((chunk) {
          received.addAll(chunk);
          if (received.length < 2) return false;
          if (received[0] != 5 || received[1] != 0) {
            throw const FormatException('Unsupported SOCKS5 greeting');
          }
          return true;
        }).timeout(timeout);
      }
      socket.write('CONNECT cp.cloudflare.com:443 HTTP/1.1\r\n'
          'Host: cp.cloudflare.com:443\r\n\r\n');
      return await socket.timeout(timeout).any((chunk) {
        received.addAll(chunk);
        final end = received.indexOf(10);
        if (end < 0 && received.length < 1024) return false;
        final status = end < 0 ? '' : latin1.decode(received.take(end).toList());
        if (!RegExp(r'^HTTP/1\.[01] 200(?: |\r|$)').hasMatch(status)) {
          throw const FormatException('HTTP CONNECT refused');
        }
        return true;
      }).timeout(timeout);
    } catch (_) {
      return false;
    } finally {
      socket?.destroy();
    }
  }

  /// A Windows helper is a separate process. Its upstream connections
  /// would re-enter TUN and recurse into its own SOCKS listener. Only
  /// packets from these exact executables on TUN may use the bootstrap route.
  ///
  /// A chain that stacks Aether and Psiphon needs more than one entry: the
  /// Aether sidecar dials out itself, and the in-process Psiphon library runs
  /// inside the app executable.
  static String protectHelper(
    String profile,
    Object executables, {
    String? transport,
  }) {
    final paths = executables is String
        ? <String>[executables]
        : List<String>.from(executables as Iterable);
    if (paths.isEmpty) return profile;
    final decoded = jsonDecode(profile) as Map<String, dynamic>;
    (decoded['outbounds'] as List).add({'type': 'direct', 'tag': 'helper-uplink'});
    final processPath = transport == null && paths.length == 1
        ? paths.single
        : <String>[...paths, if (transport != null) transport];
    (decoded['route']['rules'] as List).insert(0, {
      'inbound': 'tun-in',
      'process_path': processPath,
      'outbound': 'helper-uplink',
    });
    return jsonEncode(decoded);
  }

  /// Profile that keeps TUN/DNS/controller and sends traffic to this proxy.
  static String singboxProfile({
    String host = '127.0.0.1',
    required int port,
    int mixedPort = 2080,
    LocalProxyProtocol protocol = LocalProxyProtocol.socks,
    bool tcpOnly = false,
    bool ipv6 = true,
    List<String> excludedPackages = const [],
  }) {
    return routedProfile(
      mixedPort: mixedPort,
      excludedPackages: excludedPackages,
      tcpOnly: tcpOnly,
      ipv6: ipv6,
      outbounds: [
        {
          'type': protocol.name,
          'tag': 'external',
          'server': host,
          'server_port': port,
          if (protocol == LocalProxyProtocol.socks) 'version': '5',
        },
        {'type': 'direct', 'tag': 'direct'},
      ],
    );
  }

  static String routedProfile({
    required List<Map<String, dynamic>> outbounds,
    List<Map<String,dynamic>> endpoints=const [],
    int mixedPort = 2080,
    List<String> excludedPackages = const [],
    bool chain = false,
    bool tcpOnly = false,
    bool ipv6 = true,
  }) {
    return jsonEncode({
      'log': {'level': 'warn'},
      'dns': {
        'servers': [
          {'tag': 'dns-local', 'type': 'local'},
          {
            'tag': 'dns-remote',
            'type': 'https',
            'server': '1.1.1.1',
            'detour': 'external',
          },
        ],
        'final': 'dns-remote',
        // A v4-only upstream must not hand out AAAA records the tunnel cannot
        // carry: apps then dial an unusable IPv6 address and hang instead of
        // falling back to IPv4.
        if (!ipv6) 'strategy': 'ipv4_only',
      },
      'inbounds': [
        {
          'type': 'tun',
          'tag': 'tun-in',
          // Advertising an IPv6 address makes Android install a v6 default
          // route into a tunnel that only speaks IPv4 (Telegram is v6-first and
          // stops loading). Leave it out and reject v6 explicitly below.
          'address': [
            '172.19.0.1/30',
            if (ipv6) 'fdfe:dcba:9876::1/126',
          ],
          'mtu': 1400,
          'auto_route': true,
          if (!ipv6) 'route_address': ['0.0.0.0/0'],
          'stack': 'mixed',
          if (excludedPackages.isNotEmpty) 'exclude_package': excludedPackages,
        },
        {
          'type': 'mixed',
          'tag': 'mixed-in',
          'listen': '127.0.0.1',
          'listen_port': mixedPort,
        },
      ],
      'outbounds': outbounds,
      if(endpoints.isNotEmpty) 'endpoints':endpoints,
      'route': {
        'rules': [
          // Never send the device resolver to the UDP reject or private bypass.
          {'port': 53, 'action': 'hijack-dns'},
          // Resolve the test hostname inside sing-box using the very same DoH
          // upstream that answers apps. SOCKS remote DNS alone can mask a
          // completely broken device resolver.
          if (!ipv6) {
            'inbound': 'mixed-in',
            'domain': ['cp.cloudflare.com', 'www.gstatic.com', 'connectivitycheck.gstatic.com'],
            'action': 'resolve', 'server': 'dns-remote', 'strategy': 'ipv4_only',
          },
          // Rejected immediately so the client retries over IPv4 instead of
          // waiting for a timeout.
          if (!ipv6) {'ip_cidr': ['::/0'], 'action': 'reject'},
          if (chain || tcpOnly)
            {'network': 'udp', 'action': 'reject'},
          if (!chain)
            {'inbound':'tun-in','ip_is_private': true, 'outbound': 'direct'},
        ],
        'final': 'external',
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

/// Buffered reader over a single-subscription socket stream.
///
/// A [Socket] stream can only be listened to once, so a SOCKS handshake that
/// needs two reads must share one subscription. Cancelling that subscription
/// would close the connection, hence [close] is only called when the socket is
/// about to be destroyed anyway.
class _SocketReader {
  _SocketReader(Socket socket) {
    _subscription = socket.listen(
      (chunk) {
        _buffer.addAll(chunk);
        final waiter = _waiter;
        _waiter = null;
        waiter?.complete();
      },
      onError: (Object _) {
        _finished = true;
        final waiter = _waiter;
        _waiter = null;
        waiter?.complete();
      },
      onDone: () {
        _finished = true;
        final waiter = _waiter;
        _waiter = null;
        waiter?.complete();
      },
    );
  }

  late final StreamSubscription<List<int>> _subscription;
  final _buffer = <int>[];
  Completer<void>? _waiter;
  bool _finished = false;

  Future<List<int>?> read(int count, Duration timeout) async {
    while (_buffer.length < count) {
      if (_finished) return null;
      if (_waiter == null) {
        final completer = Completer<void>();
        _waiter = completer;
        try {
          await completer.future.timeout(timeout);
        } on TimeoutException {
          return null;
        }
      } else {
        await _waiter!.future.timeout(timeout, onTimeout: () {});
      }
    }
    final result = _buffer.sublist(0, count);
    _buffer.removeRange(0, count);
    return result;
  }

  Future<void> close() => _subscription.cancel();
}
