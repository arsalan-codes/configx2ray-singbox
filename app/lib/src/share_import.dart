import 'dart:convert';
import 'dart:io';
import 'package:flutter_sing_box/flutter_sing_box.dart';

/// Parse untrusted subscriptions as data only. Never copy a foreign profile's
/// listeners, routing, file paths or system interface into the client.
class ShareImport {
  static String decode(String body) {
    final text = body.trim();
    if (text.isEmpty ||
        text.contains('://') ||
        text.startsWith('{') ||
        text.startsWith('[') ||
        text.contains(':'))
      return text;
    try {
      return utf8
          .decode(
            base64.decode(
              base64.normalize(text.replaceAll(RegExp(r'\s+'), '')),
            ),
          )
          .trim();
    } catch (_) {
      return text;
    }
  }

  static Map<String, dynamic> links(String body) {
    final nodes = <Map<String, dynamic>>[];
    for (final line in const LineSplitter().convert(body)) {
      final raw = line.trim();
      if (raw.isEmpty || raw.startsWith('#') || !raw.contains('://')) continue;
      try {
        final protocol = raw.split('://').first.toLowerCase();
        if (protocol == 'wireguard' || protocol == 'wg') {
          nodes.add(_wireLink(raw));
        } else if (['vless', 'vmess', 'trojan'].contains(protocol)) {
          nodes.add(_proxy(raw, protocol));
        } else {
          // Parse each extra protocol independently. One broken line must not
          // invalidate the working nodes that follow it.
          for (final node in Base64Provider.provide(
            base64Encode(utf8.encode(raw)),
          )) {
            nodes.add(node.toJson());
          }
        }
      } catch (_) {
        continue;
      }
    }
    return {'outbounds': nodes};
  }

  static Map<String, dynamic> _proxy(String raw, String type) {
    final vmess = type == 'vmess' && !raw.contains('@');
    final m = vmess
        ? jsonDecode(
                utf8.decode(
                  base64.decode(
                    base64.normalize(raw.substring(8).split('#').first),
                  ),
                ),
              )
              as Map
        : const {};
    final uri = vmess ? null : Uri.parse(raw);
    final q = uri?.queryParameters ?? const <String, String>{};
    final host = uri?.host ?? m['add']?.toString() ?? '';
    final port = uri?.port ?? int.tryParse('${m['port']}');
    final name = vmess
        ? m['ps']?.toString()
        : Uri.decodeComponent(uri!.fragment);
    final user = vmess
        ? m['id']?.toString() ?? ''
        : Uri.decodeComponent(uri!.userInfo);
    if (host.isEmpty ||
        port == null ||
        port <= 0 ||
        port > 65535 ||
        user.isEmpty)
      throw const FormatException();
    if (type != 'trojan' &&
        !RegExp(
          r'^[a-fA-F0-9]{8}(-?[a-fA-F0-9]{4}){3}-?[a-fA-F0-9]{12}$',
        ).hasMatch(user))
      throw const FormatException();
    final net = q['type'] ?? m['net']?.toString() ?? 'tcp';
    final security =
        q['security'] ??
        m['tls']?.toString() ??
        (type == 'trojan' ? 'tls' : 'none');
    if (!['none', '', 'tls', 'reality'].contains(security))
      throw const FormatException();
    final path = q['path'] ?? m['path']?.toString() ?? '/';
    final authority = q['host'] ?? m['host']?.toString() ?? '';
    final sni = q['sni'] ?? q['serverName'] ?? m['sni']?.toString() ?? '';
    final alpn = q['alpn'] ?? m['alpn']?.toString() ?? '';
    final fp = q['fp'] ?? m['fp']?.toString() ?? '';
    final pbk = q['pbk'] ?? q['publicKey'] ?? '';
    final sid = q['sid'] ?? q['shortId'] ?? '';
    if (security == 'reality' &&
        (base64.decode(base64.normalize(pbk)).length != 32 ||
            !RegExp(r'^(?:[0-9a-fA-F]{2}){0,8}$').hasMatch(sid)))
      throw const FormatException();
    final transport = switch (net) {
      'tcp' || 'raw' || '' => null,
      'ws' => {
        'type': 'ws',
        'path': path.isEmpty ? '/' : path,
        if (authority.isNotEmpty) 'headers': {'Host': authority},
      },
      'grpc' => {
        'type': 'grpc',
        'service_name':
            q['serviceName'] ?? q['service_name'] ?? (vmess ? path : ''),
      },
      'http' || 'h2' => {
        'type': 'http',
        'path': path,
        if (authority.isNotEmpty) 'host': authority.split(','),
      },
      'httpupgrade' => {
        'type': 'httpupgrade',
        'path': path,
        if (authority.isNotEmpty) 'host': authority,
      },
      'quic' => {'type': 'quic'},
      _ => throw const FormatException(),
    };
    return <String, dynamic>{
      'type': type,
      'server': host,
      'server_port': port,
      'tag': name ?? '',
      if (type == 'trojan') 'password': user else 'uuid': user,
      if (type == 'vmess') ...{
        'security': m['scy'] ?? 'auto',
        'alter_id': int.tryParse('${m['aid']}') ?? 0,
      },
      if (type == 'vless' && q['flow'] == 'xtls-rprx-vision')
        'flow': 'xtls-rprx-vision',
      if (transport != null) 'transport': transport,
      if (security == 'tls' || security == 'reality')
        'tls': {
          'enabled': true,
          'server_name': sni.isNotEmpty
              ? sni
              : authority.isNotEmpty
              ? authority
              : host,
          if (alpn.isNotEmpty) 'alpn': alpn.split(','),
          if (fp.isNotEmpty || security == 'reality')
            'utls': {
              'enabled': true,
              'fingerprint': fp.isEmpty ? 'chrome' : fp,
            },
          if (security == 'reality')
            'reality': {'enabled': true, 'public_key': pbk, 'short_id': sid},
        },
    };
  }

  static String _key(Object? raw) {
    final bytes = base64.decode(
      base64.normalize(raw.toString().trim().replaceAll(' ', '+')),
    );
    if (bytes.length != 32) throw const FormatException();
    return base64Encode(bytes);
  }

  static List<String> _cidrs(Object? value) {
    final list = value is List ? value : '${value ?? ''}'.split(',');
    if (list.isEmpty) throw const FormatException();
    return list.map<String>((item) {
      final parts = item.toString().trim().split('/');
      final ip = InternetAddress.tryParse(parts.first);
      if (ip == null || parts.length > 2) throw const FormatException();
      final max = ip.type == InternetAddressType.IPv4 ? 32 : 128;
      final bits = parts.length == 1 ? max : int.parse(parts.last);
      if (bits < 0 || bits > max) throw const FormatException();
      return '${ip.address}/$bits';
    }).toList();
  }

  static Map<String, dynamic> wireguard(Map n) {
    final source =
        n['peers'] ??
        [
          {
            'address': n['server'],
            'port': n['server_port'],
            'public_key': n['peer_public_key'],
            'reserved': n['reserved'],
            'pre_shared_key': n['pre_shared_key'],
          },
        ];
    if (source is! List || source.isEmpty) throw const FormatException();
    final peers = <Map<String, dynamic>>[];
    for (final peer in source) {
      final port = int.parse('${peer['port']}');
      if (peer['address'] is! String ||
          (peer['address'] as String).trim().isEmpty ||
          port <= 0 ||
          port > 65535)
        throw const FormatException();
      final reserved = peer['reserved'];
      final values = reserved == null || reserved == ''
          ? null
          : reserved is List
          ? reserved.cast<int>()
          : reserved.toString().contains(',')
          ? reserved.toString().split(',').map(int.parse).toList()
          : base64Decode(reserved);
      if (values != null &&
          (values.length != 3 || values.any((v) => v < 0 || v > 255)))
        throw const FormatException();
      final psk = peer['pre_shared_key'];
      peers.add({
        'address': peer['address'],
        'port': port,
        'public_key': _key(peer['public_key']),
        'allowed_ips': _cidrs(peer['allowed_ips'] ?? '0.0.0.0/0,::/0'),
        if (psk != null && psk != '') 'pre_shared_key': _key(psk),
        if (values != null) 'reserved': values,
        if (peer['persistent_keepalive_interval'] != null)
          'persistent_keepalive_interval': int.parse(
            '${peer['persistent_keepalive_interval']}',
          ).clamp(0, 65535),
      });
    }
    return {
      'tag': n['tag'] ?? 'WireGuard',
      'type': 'wireguard',
      'system': false,
      'private_key': _key(n['private_key']),
      'address': _cidrs(n['address'] ?? n['local_address']),
      'mtu': (int.tryParse('${n['mtu']}') ?? 1280).clamp(1280, 1500),
      'peers': peers,
    };
  }

  static Map<String, dynamic> _wireLink(String raw) {
    final split = raw.lastIndexOf('@');
    if (split < 0) throw const FormatException();
    final uri = Uri.parse('wg://${raw.substring(split + 1)}');
    final q = uri.queryParameters;
    return wireguard({
      'private_key': Uri.decodeComponent(
        raw.substring(raw.indexOf('://') + 3, split),
      ),
      'tag': uri.fragment.isEmpty
          ? 'WireGuard'
          : Uri.decodeComponent(uri.fragment),
      'address': q['address'] ?? q['ip'],
      'mtu': q['mtu'],
      'peers': [
        {
          'address': uri.host,
          'port': uri.port,
          'public_key': q['publickey'] ?? q['public_key'] ?? q['publicKey'],
          'pre_shared_key':
              q['presharedkey'] ?? q['pre_shared_key'] ?? q['psk'],
          'reserved': q['reserved'],
          'allowed_ips': q['allowedips'],
          'persistent_keepalive_interval': q['keepalive'],
        },
      ],
    });
  }

  static Map<String, dynamic> wgQuick(String text) {
    final iface = <String, String>{};
    final peers = <Map<String, String>>[];
    var section = iface;
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.split('#').first.trim();
      if (line == '[Interface]') {
        section = iface;
        continue;
      }
      if (line == '[Peer]') {
        section = <String, String>{};
        peers.add(section);
        continue;
      }
      final split = line.indexOf('=');
      if (split < 1) continue;
      final key = line.substring(0, split).trim().toLowerCase();
      final value = line.substring(split + 1).trim();
      section[key] =
          section.containsKey(key) && ['address', 'allowedips'].contains(key)
          ? '${section[key]},$value'
          : value;
    }
    return wireguard({
      'address': iface['address'],
      'private_key': iface['privatekey'],
      'mtu': iface['mtu'],
      'peers': peers.map((peer) {
        final endpoint = Uri.parse('wg://${peer['endpoint']}');
        return {
          'address': endpoint.host,
          'port': endpoint.port,
          'public_key': peer['publickey'],
          'allowed_ips': peer['allowedips'],
          'persistent_keepalive_interval': peer['persistentkeepalive'],
          'pre_shared_key': peer['presharedkey'],
          'reserved': peer['reserved'],
        };
      }).toList(),
    });
  }
}
