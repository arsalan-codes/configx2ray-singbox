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
  /// packets from this exact executable on TUN may use the bootstrap route.
  static String protectHelper(String profile, String executable, {String? transport}) {
    final decoded = jsonDecode(profile) as Map<String, dynamic>;
    (decoded['outbounds'] as List).add({'type': 'direct', 'tag': 'helper-uplink'});
    (decoded['route']['rules'] as List).insert(0, {
      'inbound': 'tun-in', 'process_path': transport == null ? executable : [executable, transport], 'outbound': 'helper-uplink',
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
    List<String> excludedPackages = const [],
  }) {
    return routedProfile(
      mixedPort: mixedPort,
      excludedPackages: excludedPackages,
      tcpOnly: tcpOnly,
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
    int mixedPort = 2080,
    List<String> excludedPackages = const [],
    bool chain = false,
    bool tcpOnly = false,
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
      },
      'inbounds': [
        {
          'type': 'tun',
          'tag': 'tun-in',
          'address': ['172.19.0.1/30', 'fdfe:dcba:9876::1/126'],
          'mtu': 1400,
          'auto_route': true,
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
      'route': {
        'rules': [
          {'action': 'sniff'},
          {'protocol': 'dns', 'action': 'hijack-dns'},
          if (chain || tcpOnly)
            {'network': 'udp', 'action': 'reject'},
          if (!chain)
            {'ip_is_private': true, 'outbound': 'direct'},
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
