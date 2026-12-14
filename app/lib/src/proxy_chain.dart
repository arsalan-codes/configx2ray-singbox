import 'dart:convert';
import 'dart:io';

import 'models/server_info.dart';
import 'proxy_core.dart';

/// Local gateways that can precede the servers.
///
/// [aetherPsiphon] runs Psiphon *inside* Aether: Psiphon reaches its brokers
/// through the WARP tunnel (its `UpstreamProxyURL`), and sing-box then hands
/// the selected servers to Psiphon's SOCKS listener. The user gets
/// Aether → Psiphon → servers in one route.
enum ChainEntry {
  servers,
  tor,
  psiphon,
  aether,
  aetherPsiphon;

  bool get usesTor => this == tor;

  bool get usesPsiphon => this == psiphon || this == aetherPsiphon;

  bool get usesAether => this == aether || this == aetherPsiphon;

  /// True when a local gateway must be started before sing-box.
  bool get needsGateway => this != servers;

  /// Gateways that appear as separate hops in front of the servers.
  int get gatewayHops => switch (this) {
    servers => 0,
    aetherPsiphon => 2,
    _ => 1,
  };

  /// Snapshot name usable in preferences and diagnostics.
  String get flow => switch (this) {
    servers => 'servers',
    tor => 'tor',
    psiphon => 'psiphon',
    aether => 'aether',
    aetherPsiphon => 'aether>psiphon',
  };
}


/// Store just the ordered identities. Country-index tags change on every
/// subscription refresh and must never silently select a different endpoint.
class ProxyChain {
  ProxyChain({this.entry = ChainEntry.servers, Iterable<String> ids = const []})
      : ids = List.unmodifiable(ids);

  final ChainEntry entry;
  final List<String> ids;
  int get minimumServers => entry == ChainEntry.servers ? 2 : 1;

  String encode() => jsonEncode({'entry': entry.name, 'ids': ids});

  static ProxyChain decode(String? text) {
    if (text == null) return ProxyChain();
    try {
      final raw = jsonDecode(text) as Map;
      final ids = (raw['ids'] as List).cast<String>().toList();
      if (ids.toSet().length != ids.length ||
          ids.any((id) => !RegExp(r'^[a-f0-9]{64}$').hasMatch(id))) {
        return ProxyChain();
      }
      return ProxyChain(entry: ChainEntry.values.byName(raw['entry'] as String), ids: ids);
    } catch (_) {
      // Invalid preferences remain unconnectable until the user edits them.
      return ProxyChain();
    }
  }
}

class ChainNode {
  const ChainNode(this.server, this._outbound);

  final ServerInfo server;
  final Map<String, dynamic> _outbound;
  String get id => server.identityHash;
  String get protocol => _outbound['type'] as String;
}

/// A snapshot of eligible TCP proxies. Only leaf outbounds from the
/// subscription are copied, never selectors, endpoints, routes or DNS rules.
class ChainCatalog {
  ChainCatalog._(this.nodes);
  static final empty = ChainCatalog._(const {});

  final Map<String, ChainNode> nodes;

  static bool _supported(Map<String, dynamic> node) {
    const types = {'vless', 'vmess', 'trojan', 'shadowsocks', 'socks', 'http'};
    final port = node['server_port'];
    final host = node['server'];
    final transport = node['transport'];
    if (!types.contains(node['type']) || host is! String || host.trim().isEmpty ||
        port is! int || port < 1 || port > 65535 ||
        node['network'] == 'udp' || node['detour'] != null ||
        node['plugin'] != null || node['domain_resolver'] != null ||
        node['bind_interface'] != null || node['routing_mark'] != null) {
      return false;
    }
    return transport == null || (transport is Map &&
        const {'ws', 'grpc', 'http', 'httpupgrade'}.contains(transport['type']));
  }

  static ChainCatalog parse(String profile, ServerCatalog catalog) {
    if (profile.isEmpty || catalog.isEmpty) return empty;
    final result = <String, ChainNode>{};
    try {
      final source = jsonDecode(profile) as Map;
      for (final node in (source['outbounds'] as List).whereType<Map<String, dynamic>>()) {
        if (!_supported(node)) continue;
        final server = catalog.byTag(node['tag'] as String);
        if (server == null || server.isEndpoint ||
            ServerCatalog.fingerprint(node) != server.identityHash) continue;
        result[server.identityHash] = ChainNode(server, node);
      }
    } on FormatException {
      return empty;
    } on TypeError {
      return empty;
    }
    return ChainCatalog._(Map.unmodifiable(result));
  }

  bool accepts(ProxyChain plan) =>
      plan.ids.length >= plan.minimumServers &&
      plan.ids.toSet().length == plan.ids.length &&
      plan.ids.every(nodes.containsKey);

  /// Client -> optional local gateway -> ordered servers -> destination.
  /// The final tag is also used for HTTPS health checks, so they exercise
  /// every hop. There is deliberately no fallback route or direct outbound.
  String build(ProxyChain plan, {LocalProxyCore? gateway}) {
    if (!accepts(plan) || plan.entry.needsGateway != (gateway != null)) {
      throw const FormatException('Incomplete chain');
    }
    if (gateway != null &&
        (InternetAddress.tryParse(gateway.host)?.isLoopback != true ||
         gateway.port < 1 || gateway.port > 65535 || gateway.port == 2080 ||
         gateway.port == 9090 || gateway.protocol != LocalProxyProtocol.socks)) {
      throw const FormatException('Invalid local gateway');
    }
    final hops = <Map<String, dynamic>>[];
    if (gateway != null) {
      hops.add({
        'tag': 'chain-entry', 'type': 'socks', 'version': '5',
        'server': gateway.host, 'server_port': gateway.port,
      });
    }
    for (var i = 0; i < plan.ids.length; i++) {
      final node = nodes[plan.ids[i]]!;
      hops.add({
        ...node._outbound,
        'tag': i == plan.ids.length - 1 ? 'external' : 'chain-$i',
        if (hops.isNotEmpty) 'detour': hops.last['tag'],
      });
    }
    return LocalProxyCore.routedProfile(
      outbounds: hops,
      chain: true,
      ipv6: false,
    );
  }
}
