import 'dart:convert';

import 'package:arsalan_confs/src/models/server_info.dart';
import 'package:arsalan_confs/src/profile_tuning.dart';
import 'package:arsalan_confs/src/proxy_chain.dart';
import 'package:arsalan_confs/src/proxy_core.dart';
import 'package:flutter_test/flutter_test.dart';

const first = {
  'tag': 'US-01', 'type': 'socks', 'version': '5',
  'server': '127.0.0.1', 'server_port': 10001,
};
const last = {
  'tag': 'DE-01', 'type': 'vless', 'server': 'example.org',
  'server_port': 443, 'uuid': '00000000-0000-4000-8000-000000000001',
  'transport': {'type': 'ws', 'path': '/test'},
  'tls': {'enabled': true, 'server_name': 'example.org'},
};

ChainCatalog catalog(List<Map> nodes) {
  final profile = jsonEncode({'outbounds': nodes});
  return ChainCatalog.parse(profile, ServerCatalog.parse(profile));
}

void main() {
  final feed = catalog([first, last]);
  final ids = feed.nodes.keys.toList();

  test('ordered servers use the last exit for traffic and DNS', () {
    final plan = ProxyChain(ids: ids);
    final config = jsonDecode(ProfileTuning.apply(feed.build(plan)));
    expect(config['outbounds'], [
      {...first, 'tag': 'chain-0'},
      {...last, 'tag': 'external', 'detour': 'chain-0'},
    ]);
    expect(config['route']['final'], 'external');
    expect(config['route']['rules'], [
      {'port': 53, 'action': 'hijack-dns'},
      {'inbound':'mixed-in','domain':['cp.cloudflare.com','www.gstatic.com','connectivitycheck.gstatic.com'],
        'action':'resolve','server':'dns-remote','strategy':'ipv4_only'},
      // Chains are IPv4-only and TCP-only: a v4-only upstream must reject v6
      // immediately instead of letting apps hang on an unusable address.
      {'ip_cidr': ['::/0'], 'action': 'reject'},
      {'network': 'udp', 'action': 'reject'},
    ]);
    expect(config['dns']['servers'].last['detour'], 'external');
    expect(jsonEncode(config), isNot(contains('"direct"')));
    final reversed = jsonDecode(feed.build(ProxyChain(ids: ids.reversed)));
    expect(reversed['outbounds'].first['server'], last['server']);
    expect(reversed['outbounds'].last['server'], first['server']);
  });

  for (final entry in ChainEntry.values.where((value) => value.needsGateway)) {
    test('${entry.name} precedes every selected server', () {

      const gateway = LocalProxyCore(host: '127.0.0.1', port: 23456);
      final plan = ProxyChain(entry: entry, ids: ids);
      final saved = ProxyChain.decode(plan.encode());
      expect(saved.entry, entry);
      expect(saved.ids, ids);
      expect(plan.encode(), isNot(contains('example.org')));
      final hops = jsonDecode(feed.build(saved, gateway: gateway))['outbounds'];
      expect(hops.first['server_port'], gateway.port);
      expect(hops.first['version'], '5');
      expect(hops[1]['detour'], hops.first['tag']);
      expect(hops.last['detour'], hops[1]['tag']);
      expect(hops.last['tag'], 'external');
      expect(feed.accepts(ProxyChain(entry: entry, ids: ids.take(1))), isTrue);
      expect(() => feed.build(plan), throwsFormatException);
      for (final invalid in const [
        LocalProxyCore(host: '192.0.2.1', port: 9050),
        LocalProxyCore(host: '127.0.0.1', port: 2080),
        LocalProxyCore.psiphon,
      ]) {
        expect(() => feed.build(plan, gateway: invalid), throwsFormatException);
      }
    });
  }

  test('gateway entries describe the flow they build', () {
    expect(ChainEntry.servers.needsGateway, isFalse);
    expect(ChainEntry.servers.gatewayHops, 0);

    expect(ChainEntry.aether.usesAether, isTrue);
    expect(ChainEntry.aether.usesPsiphon, isFalse);
    expect(ChainEntry.aether.gatewayHops, 1);

    // Aether then Psiphon is two hops, and both cores take part.
    expect(ChainEntry.aetherPsiphon.usesAether, isTrue);
    expect(ChainEntry.aetherPsiphon.usesPsiphon, isTrue);
    expect(ChainEntry.aetherPsiphon.usesTor, isFalse);
    expect(ChainEntry.aetherPsiphon.gatewayHops, 2);
    expect(ChainEntry.aetherPsiphon.flow, 'aether>psiphon');

    expect(ChainEntry.psiphon.usesPsiphon, isTrue);
    expect(ChainEntry.psiphon.usesAether, isFalse);
    expect(ChainEntry.tor.usesTor, isTrue);
    expect(ChainEntry.tor.usesAether, isFalse);

    final plan = ProxyChain(entry: ChainEntry.aetherPsiphon, ids: ids);
    final saved = ProxyChain.decode(plan.encode());
    expect(saved.entry, ChainEntry.aetherPsiphon);
    expect(saved.ids, ids);
    expect(plan.minimumServers, 1);
  });

  test('tag changes survive refresh but credential changes invalidate the route', () {
    final plan = ProxyChain(ids: ids);
    final renamed = catalog([{...first, 'tag': 'US-99'}, last]);
    expect(renamed.accepts(plan), isTrue);
    final replaced = catalog([first, {...last, 'uuid': 'changed'}]);
    expect(() => replaced.build(plan), throwsFormatException);
    expect(() => catalog([first]).build(plan), throwsFormatException);
  });

  test('invalid and duplicate plans cannot degrade into a single server', () {
    final duplicate = ProxyChain(ids: [ids.first, ids.first]);
    for (final plan in [
      ProxyChain(ids: ids.take(1)), duplicate, ProxyChain(entry: ChainEntry.tor),
      ProxyChain.decode(duplicate.encode()), ProxyChain.decode('broken'),
      ProxyChain.decode('{"entry":"tor","ids":[false]}'),
    ]) {
      expect(feed.accepts(plan), isFalse);
      expect(() => feed.build(plan), throwsFormatException);
    }
    expect(() => feed.build(ProxyChain(ids: ids), gateway: LocalProxyCore.tor),
        throwsFormatException);
  });

  test('only compatible leaf proxies are offered, aliases appear once', () {
    final mixed = catalog([
      first, {...first, 'tag': 'US-02'},
      {...first, 'tag': 'A', 'detour': 'direct'},
      {...first, 'tag': 'B', 'network': 'udp'},
      {...first, 'tag': 'C', 'type': 'wireguard'},
      {...first, 'tag': 'D', 'type': 'selector'},
      {...first, 'tag': 'E', 'server_port': 0},
      {...last, 'tag': 'F', 'transport': {'type': 'quic'}},
    ]);
    expect(mixed.nodes.keys, [ids.first]);
  });
}
