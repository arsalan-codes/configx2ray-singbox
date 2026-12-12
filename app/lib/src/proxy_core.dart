import 'dart:convert';
import 'dart:io';

/// A proxy supplied by an app/service already running on this device.
///
/// Tor (Orbot on Android, Tor daemon on desktop) and Psiphon both expose a local
/// SOCKS proxy. This app does not bundle their engines: it detects a running
/// proxy and hands the tunnel's traffic to it, so the user keeps using the real
/// Tor/Psiphon client and its own configuration.
class LocalProxyCore {
  const LocalProxyCore({required this.host, required this.port, this.label = ''});

  final String host;
  final int port;
  final String label;

  static const tor = LocalProxyCore(
    host: '127.0.0.1',
    port: 9050,
    label: 'Tor',
  );

  /// Psiphon's desktop/Android tunnel exposes different ports per build; probe
  /// the common ones in order and let the user override in Settings.
  static const psiphonCandidates = [8080, 1080, 2020];

  static const psiphon = LocalProxyCore(
    host: '127.0.0.1',
    port: 8080,
    label: 'Psiphon',
  );

  String get authority => '$host:$port';
  String get findProxy => 'PROXY $authority';

  /// True when something is listening on the proxy port.
  Future<bool> isReachable({Duration timeout = const Duration(milliseconds: 800)}) async {
    if (host.isEmpty || port <= 0 || port > 65535) return false;
    try {
      final socket = await Socket.connect(
        host,
        port,
        timeout: timeout,
      );
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Profile that keeps TUN/DNS/controller and sends traffic to this proxy.
  static String singboxProfile({
    String host = '127.0.0.1',
    required int port,
    int mixedPort = 2080,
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
          'tag': 'external',
          'server': host,
          'server_port': port,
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
