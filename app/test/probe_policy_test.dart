import 'dart:convert';
import 'dart:io';

import 'package:arsalan_confs/src/engine_api.dart';
import 'package:arsalan_confs/src/probe_policy.dart';
import 'package:arsalan_confs/src/profile_tuning.dart';
import 'package:arsalan_confs/src/proxy_core.dart';
import 'package:arsalan_confs/src/psiphon_config.dart';
import 'package:arsalan_confs/src/windows_tor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('preview requires a visible, foreground tab and an expired Wi-Fi budget', () {
    final now = DateTime.utc(2026, 12, 1);
    bool allowed(String network, {bool foreground = true, bool visible = true, int? minutes}) =>
        ProbePolicy.previewAllowed(network: network, foreground: foreground,
            visible: visible, now: now,
            last: minutes == null ? null : now.subtract(Duration(minutes: minutes)));
    expect(allowed('wifi'), isTrue);
    expect(allowed('wifi', minutes: 19), isFalse);
    expect(allowed('ethernet', minutes: 20), isTrue);
    expect(allowed('wifi', visible: false), isFalse);
    expect(allowed('wifi', foreground: false), isFalse);
    for (final network in ['mobile', 'vpn', 'none', 'unknown']) {
      expect(allowed(network), isFalse);
    }
    expect(ProbePolicy.healthInterval(2, metered: true), const Duration(minutes: 10));
  });

  test('adaptive probes stop on agreement, retry outliers and honor cancellation', () async {
    Future<LatencySeries> sample(List<int?> delays, {bool health = false, int limit = 3}) async {
      var index = 0;
      final api = EngineApi(baseUrl: 'http://127.0.0.1:9090',
          client: MockClient((req) async {
            final delay = delays[index++];
            return http.Response(jsonEncode({'delay': delay}), delay == null ? 504 : 200);
          }));
      addTearDown(api.close);
      return api.adaptiveDelay('US-01', healthOnly: health, active: () => index < limit);
    }
    expect((await sample([50, 55, 55], health: true)).attempts, 1);
    expect((await sample([50, 54, 80])).attempts, 2);
    expect((await sample([50, 999, 57])).medianMs, 57);
    expect((await sample([null, null, 104])).attempts, 2);
    expect((await sample([null, 90, 92])).successes, 2);
    expect((await sample([100, 102, 110], limit: 1)).attempts, 1);
  });

  test('client profile keeps url-test groups and stretches their timer', () {
    final input = jsonEncode({'outbounds': [
      {'type':'urltest', 'tag':'fast', 'interval':'1m', 'url':'https://example.org',
       'outbounds':['A','B'], 'tolerance':100},
      {'type':'direct', 'tag':'A'}, {'type':'direct', 'tag':'B'},
    ], 'route':{'final':'fast'}});
    final client = jsonDecode(ProfileTuning.clientProfile(input));
    final group = client['outbounds'].first as Map;
    // The group must stay a url-test: a pinned selector keeps a dead default
    // node and the tunnel never recovers by itself.
    expect(group['type'], 'urltest');
    expect(group['outbounds'], ['A', 'B']);
    expect(group['tolerance'], ProfileTuning.urlTestTolerance);
    expect(group['interval'], ProfileTuning.idleUrlTestInterval);
    expect(client['route']['final'], 'fast');
  });

  test('Windows helper exception is limited to the exact process on TUN', () {
    const path = r'C:\DOOM VPN\tor-bundle\tor\tor.exe';
    final profile = LocalProxyCore.singboxProfile(port: 9050, tcpOnly: true);
    final config = jsonDecode(LocalProxyCore.protectHelper(profile, path));
    expect(config['route']['rules'].first, {
      'process_path':path, 'inbound':'tun-in', 'outbound':'helper-uplink',
    });
    expect(config['route']['final'], 'external');
    final rules = config['route']['rules'] as List;
    final dns = rules.indexWhere((r) => r['port'] == 53 && r['action'] == 'hijack-dns');
    final reject = rules.indexWhere((r) => r['network'] == 'udp' && r['action'] == 'reject');
    expect(dns, greaterThan(0));
    expect(reject, greaterThan(dns));
    expect(WindowsTor.progress('[notice] Bootstrapped 45% (requesting_descriptors)'), 45);
    expect(WindowsTor.progress('Bootstrapped 100% (done): Done'), 100);
    expect(WindowsTor.progress('Bootstrapped 125%'), isNull);
  });

  test('bundled public Psiphon config is valid on both platforms', () {
    final input = File('assets/psiphon/defaults.json').readAsStringSync();
    for (final windows in [false, true]) {
      final config = jsonDecode(parsePsiphonConfig(input, windows: windows));
      expect(config['RemoteServerListURLs'], isNotEmpty);
      expect(base64Decode(config['RemoteServerListSignaturePublicKey']).length, greaterThan(512));
    }
  });
}
