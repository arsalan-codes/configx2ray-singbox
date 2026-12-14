import 'dart:convert';

import 'package:arsalan_confs/src/profile_tuning.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _profile() => {
  'dns': {
    'servers': [
      {'tag': 'dns-remote', 'type': 'https', 'server': '1.1.1.1'},
      {'tag': 'dns-local', 'type': 'local'},
    ],
    'final': 'dns-remote',
  },
  'inbounds': [
    {'type': 'tun', 'tag': 'tun-in', 'mtu': 9000, 'auto_route': true},
    {'type': 'mixed', 'tag': 'mixed-in', 'listen_port': 2080},
  ],
  'outbounds': [
    {'type': 'selector', 'tag': 'arsalanConfs', 'outbounds': ['fast'], 'default': 'fast'},
    {'type': 'urltest', 'tag': 'fast', 'outbounds': ['US-22'], 'tolerance': 50, 'interval': '5m'},
    {'type': 'vless', 'tag': 'US-22', 'server': '203.0.113.1', 'server_port': 443},
  ],
  'route': {'final': 'arsalanConfs'},
};

void main() {
  test('lowers an oversized TUN MTU so large packets stop stalling', () {
    final tuned = jsonDecode(ProfileTuning.apply(jsonEncode(_profile())));
    final tun = (tuned['inbounds'] as List).firstWhere(
      (inbound) => inbound['type'] == 'tun',
    );

    expect(tun['mtu'], 1400);
  });

  test('keeps a conservative MTU the profile already chose', () {
    final profile = _profile();
    ((profile['inbounds'] as List).first as Map)['mtu'] = 1280;

    final tuned = jsonDecode(ProfileTuning.apply(jsonEncode(profile)));
    final tun = (tuned['inbounds'] as List).first;

    expect(tun['mtu'], 1280);
  });

  test('enables DNS caching and a local resolver for direct domains', () {
    final tuned = jsonDecode(ProfileTuning.apply(jsonEncode(_profile())));

    expect(tuned['dns']['independent_cache'], isTrue);
    expect(tuned['dns']['cache_capacity'], ProfileTuning.dnsCacheCapacity);
    expect(tuned['route']['default_domain_resolver'], 'dns-local');
  });

  test('narrows the URL-test tolerance to stop flapping', () {
    final tuned = jsonDecode(ProfileTuning.apply(jsonEncode(_profile())));
    final urltest = (tuned['outbounds'] as List).firstWhere(
      (outbound) => outbound['type'] == 'urltest',
    );

    expect(urltest['tolerance'], ProfileTuning.urlTestTolerance);
    expect(urltest['interval'], ProfileTuning.idleUrlTestInterval);
  });

  test('the client profile keeps url-test groups instead of pinning them', () {
    final tuned = jsonDecode(ProfileTuning.clientProfile(jsonEncode(_profile())))
        as Map<String, dynamic>;
    final groups = (tuned['outbounds'] as List).whereType<Map>();
    final urltest = groups.firstWhere((group) => group['tag'] == 'fast');

    // A selector pinned to the first member is what kept 0.8.1 on a dead node.
    expect(urltest['type'], 'urltest');
    expect(urltest['outbounds'], ['US-22']);
    expect(urltest['default'], isNull);
    expect(urltest['interval'], ProfileTuning.idleUrlTestInterval);
    expect(urltest['tolerance'], ProfileTuning.urlTestTolerance);

    final root = groups.firstWhere((group) => group['tag'] == 'arsalanConfs');
    expect(root['type'], 'selector');
    expect(root['default'], 'fast');
  });

  test('an already long URL-test interval is left alone', () {
    final profile = _profile();
    final urltest = (profile['outbounds'] as List).firstWhere(
      (outbound) => outbound['type'] == 'urltest',
    );
    urltest['interval'] = '45m';

    final tuned = jsonDecode(ProfileTuning.apply(jsonEncode(profile)));
    final result = (tuned['outbounds'] as List).firstWhere(
      (outbound) => outbound['type'] == 'urltest',
    );

    expect(result['interval'], '45m');
  });

  test('an unusable profile is passed through untouched', () {
    expect(ProfileTuning.apply('not json'), 'not json');
    expect(ProfileTuning.apply(''), '');
    expect(ProfileTuning.apply('[]'), '[]');
  });

  test('a profile without a local DNS server keeps its resolver', () {
    final profile = _profile();
    profile['dns'] = {
      'servers': [
        {'tag': 'remote', 'type': 'https', 'server': '1.1.1.1'},
      ],
    };

    final tuned = jsonDecode(ProfileTuning.apply(jsonEncode(profile)));

    expect(tuned['route']['default_domain_resolver'], isNull);
  });

  test('the measurement profile drops TUN and keeps a proxy and controller', () {
    final profile = _profile();
    profile['experimental'] = {
      'cache_file': {'enabled': true},
    };

    final measured = jsonDecode(
      ProfileTuning.measurementProfile(jsonEncode(profile)),
    ) as Map<String, dynamic>;
    final inbounds = (measured['inbounds'] as List).cast<Map>();

    expect(inbounds.any((inbound) => inbound['type'] == 'tun'), isFalse);
    final mixed = inbounds.firstWhere((inbound) => inbound['type'] == 'mixed');
    expect(mixed['listen'], '127.0.0.1');
    expect(measured['experimental']['clash_api']['external_controller'], '127.0.0.1:9090');
    // Outbounds are untouched: the controller still needs every node.
    expect((measured['outbounds'] as List).length, 3);
  });
}
