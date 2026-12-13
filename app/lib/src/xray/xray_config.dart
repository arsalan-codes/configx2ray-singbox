import 'dart:convert';

/// Translates the app's sing-box catalog into an Xray-core configuration.
///
/// The app keeps sing-box as the TUN/route layer (it owns the Android
/// VpnService and the Windows service) and runs Xray beside it as the actual
/// proxy outbound. That way the routing, DNS and per-app behaviour that already
/// works is unchanged, while protocol support comes from Xray.
///
/// Only nodes Xray can express are included; anything else is reported so the UI
/// can explain why a node is missing from that core.
class XrayConfig {
  const XrayConfig._();

  /// Protocols with a direct Xray mapping.
  static const supportedTypes = {'vless', 'vmess', 'trojan', 'shadowsocks', 'socks'};

  static bool supportsType(String type) => supportedTypes.contains(type);

  /// Node tags in [profileJson] that Xray can actually run, in profile order.
  ///
  /// This asks the mapper, not just the protocol name: a vless node over an
  /// unsupported transport cannot be built either, so it must not be offered.
  static List<String> supportedTags(String profileJson) {
    final profile = _decode(profileJson);
    if (profile == null) return const [];
    final tags = <String>[];
    for (final node in _nodes(profile)) {
      final tag = node['tag']?.toString();
      if (tag == null || tag.isEmpty) continue;
      if (_outbound(node) == null) continue;
      tags.add(tag);
    }
    return tags;
  }

  /// Builds a config that exposes one local SOCKS+HTTP inbound and sends it to
  /// [nodeTag].
  ///
  /// Returns null when the node is missing or unsupported by Xray, including
  /// nodes that need certificate verification to be skipped: Xray 25.9+ removed
  /// `allowInsecure`, so such a node fails with a TLS error and must not be
  /// offered as if it worked.
  static Map<String, dynamic>? build(
    String profileJson, {
    required String nodeTag,
    int socksPort = 10808,
    int httpPort = 10809,
  }) {
    final profile = _decode(profileJson);
    if (profile == null) return null;

    Map? node;
    for (final candidate in _nodes(profile)) {
      if (candidate['tag']?.toString() == nodeTag) {
        node = candidate;
        break;
      }
    }
    if (node == null) return null;

    final outbound = _outbound(node);
    if (outbound == null) return null;

    return {
      'log': {'loglevel': 'warning'},
      'inbounds': [
        {
          'tag': 'socks-in',
          'listen': '127.0.0.1',
          'port': socksPort,
          'protocol': 'socks',
          'settings': {'auth': 'noauth', 'udp': true},
          'sniffing': {
            'enabled': true,
            'destOverride': ['http', 'tls', 'quic'],
          },
        },
        {
          'tag': 'http-in',
          'listen': '127.0.0.1',
          'port': httpPort,
          'protocol': 'http',
          'settings': {'allowTransparent': false},
        },
      ],
      'outbounds': [
        outbound,
        {'tag': 'direct', 'protocol': 'freedom', 'settings': {}},
        {'tag': 'block', 'protocol': 'blackhole', 'settings': {}},
      ],
      'routing': {
        'domainStrategy': 'AsIs',
        'rules': [
          {
            'type': 'field',
            'ip': ['geoip:private'],
            'outboundTag': 'direct',
          },
        ],
      },
    };
  }

  static List<Map> _nodes(Map<String, dynamic> profile) {
    final outbounds = profile['outbounds'];
    final endpoints = profile['endpoints'];
    return [
      if (outbounds is List) ...outbounds.whereType<Map>(),
      if (endpoints is List) ...endpoints.whereType<Map>(),
    ];
  }

  static Map<String, dynamic>? _decode(String profileJson) {
    try {
      final decoded = jsonDecode(profileJson);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  /// Maps one sing-box outbound to an Xray outbound, or null when unsupported.
  static Map<String, dynamic>? _outbound(Map node) {
    final type = node['type']?.toString() ?? '';
    final server = node['server']?.toString() ?? '';
    final port = _port(node['server_port']);
    if (server.isEmpty || port == null) return null;
    final tag = node['tag']?.toString() ?? 'proxy';

    final tls = node['tls'];
    if (tls is Map && tls['enabled'] == true && tls['insecure'] == true) {
      // Xray 25.9+ has no way to skip certificate verification.
      return null;
    }

    final stream = _stream(node);
    if (stream == null) return null;

    switch (type) {
      case 'vless':
        final uuid = node['uuid']?.toString() ?? '';
        if (uuid.isEmpty) return null;
        final user = <String, dynamic>{
          'id': uuid,
          'encryption': 'none',
        };
        final flow = node['flow']?.toString();
        if (flow != null && flow.isNotEmpty) user['flow'] = flow;
        return {
          'tag': tag,
          'protocol': 'vless',
          'settings': {
            'vnext': [
              {'address': server, 'port': port, 'users': [user]},
            ],
          },
          'streamSettings': stream,
        };
      case 'vmess':
        final uuid = node['uuid']?.toString() ?? '';
        if (uuid.isEmpty) return null;
        return {
          'tag': tag,
          'protocol': 'vmess',
          'settings': {
            'vnext': [
              {
                'address': server,
                'port': port,
                'users': [
                  {
                    'id': uuid,
                    'alterId': _int(node['alter_id']) ?? 0,
                    'security': node['security']?.toString() ?? 'auto',
                  },
                ],
              },
            ],
          },
          'streamSettings': stream,
        };
      case 'trojan':
        final password = node['password']?.toString() ?? '';
        if (password.isEmpty) return null;
        return {
          'tag': tag,
          'protocol': 'trojan',
          'settings': {
            'servers': [
              {'address': server, 'port': port, 'password': password},
            ],
          },
          'streamSettings': stream,
        };
      case 'shadowsocks':
        final method = node['method']?.toString() ?? '';
        final password = node['password']?.toString() ?? '';
        if (method.isEmpty || password.isEmpty) return null;
        return {
          'tag': tag,
          'protocol': 'shadowsocks',
          'settings': {
            'servers': [
              {
                'address': server,
                'port': port,
                'method': method,
                'password': password,
              },
            ],
          },
          'streamSettings': stream,
        };
      case 'socks':
        final username = node['username']?.toString();
        final password = node['password']?.toString();
        return {
          'tag': tag,
          'protocol': 'socks',
          'settings': {
            'servers': [
              {
                'address': server,
                'port': port,
                if (username != null && username.isNotEmpty)
                  'users': [
                    {'user': username, 'pass': password ?? ''},
                  ],
              },
            ],
          },
          'streamSettings': stream,
        };
      default:
        return null;
    }
  }

  /// Transport + TLS, or null for a transport Xray cannot express.
  static Map<String, dynamic>? _stream(Map node) {
    final transport = node['transport'];
    final tls = node['tls'];
    final network = transport is Map
        ? (transport['type']?.toString() ?? 'tcp')
        : 'tcp';

    final stream = <String, dynamic>{'network': network};

    if (transport is Map) {
      switch (network) {
        case 'ws':
          stream['wsSettings'] = {
            'path': transport['path']?.toString() ?? '/',
            'headers': _headers(transport['headers']),
            if (transport['headers'] is Map && transport['headers']['Host'] is String)
              'host': transport['headers']['Host'],
          };
        case 'grpc':
          stream['grpcSettings'] = {
            'serviceName': transport['service_name']?.toString() ?? '',
            if (transport['multi_mode'] == true) 'multiMode': true,
          };
        case 'httpupgrade':
          stream['httpupgradeSettings'] = {
            'path': transport['path']?.toString() ?? '/',
            if (transport['host'] is String) 'host': transport['host'],
            'headers': _headers(transport['headers']),
          };
        case 'tcp':
          break;
        default:
          // Legacy HTTP/2 and QUIC transports were removed from this Xray.
          return null;
      }
    }

    if (tls is Map && tls['enabled'] == true) {
      final reality = tls['reality'];
      final serverName =
          tls['server_name']?.toString() ?? node['server']?.toString() ?? '';
      final utls = tls['utls'];
      final fingerprint = utls is Map
          ? utls['fingerprint']?.toString()
          : null;
      if (reality is Map && reality['enabled'] == true) {
        stream['security'] = 'reality';
        stream['realitySettings'] = {
          'serverName': serverName,
          'publicKey': reality['public_key']?.toString() ?? '',
          'shortId': reality['short_id']?.toString() ?? '',
          'fingerprint': fingerprint == null || fingerprint.isEmpty ? 'chrome' : fingerprint,
        };
      } else {
        stream['security'] = 'tls';
        stream['tlsSettings'] = {
          'serverName': serverName,
          // Xray 25.9+ removed `allowInsecure`; a node that relied on it simply
          // fails verification, which is reported as a connection error instead
          // of silently weakening TLS for every node.
          if (tls['alpn'] is List)
            'alpn': [for (final item in (tls['alpn'] as List).whereType<String>()) item],
          if (fingerprint != null && fingerprint.isNotEmpty)
            'fingerprint': fingerprint,
        };
      }
    }

    return stream;
  }

  static Map<String, String> _headers(Object? raw) {
    if (raw is! Map) return const {};
    return {
      for (final entry in raw.entries)
        if (entry.key is String) entry.key as String: entry.value?.toString() ?? '',
    };
  }

  static int? _port(Object? raw) {
    final value = raw is int ? raw : int.tryParse(raw?.toString() ?? '');
    return value != null && value > 0 && value < 65536 ? value : null;
  }

  static int? _int(Object? raw) {
    if (raw is int) return raw;
    return int.tryParse(raw?.toString() ?? '');
  }
}
