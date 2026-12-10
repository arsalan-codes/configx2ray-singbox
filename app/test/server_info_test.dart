import 'dart:convert';

import 'package:arsalan_confs/src/i18n/app_strings.dart';
import 'package:arsalan_confs/src/i18n/language.dart';
import 'package:arsalan_confs/src/models/server_info.dart';
import 'package:flutter_test/flutter_test.dart';

const _profile = {
  'inbounds': [
    {'type': 'tun', 'tag': 'tun-in'},
  ],
  'outbounds': [
    {
      'type': 'selector',
      'tag': 'arsalanConfs',
      'outbounds': ['fast', 'JP-03', 'US-07'],
      'default': 'fast',
    },
    {
      'type': 'urltest',
      'tag': 'fast',
      'outbounds': ['JP-03', 'US-07'],
    },
    {'type': 'vless', 'tag': 'US-07'},
    {'type': 'hysteria2', 'tag': 'JP-03'},
    {'type': 'direct', 'tag': 'direct'},
  ],
  'endpoints': [
    {'type': 'wireguard', 'tag': 'CA-01'},
  ],
  'route': {'final': 'arsalanConfs'},
};

void main() {
  test('catalog exposes only location servers, never config groups', () {
    final catalog = ServerCatalog.parse(jsonEncode(_profile));

    expect(catalog.count, 3);
    expect(catalog.rootTag, 'arsalanConfs');
    expect(catalog.defaultGroupTag, 'fast');
    expect(
      catalog.servers.map((server) => server.tag),
      containsAll(['US-07', 'JP-03', 'CA-01']),
    );
    expect(catalog.servers.any((server) => server.tag == 'fast'), isFalse);

    final us = catalog.byTag('US-07')!;
    expect(us.countryCode, 'US');
    expect(us.number, 7);
    expect(us.numberLabel, '07');
    expect(us.flag, '🇺🇸');
    expect(us.isEndpoint, isFalse);

    final ca = catalog.byTag('CA-01')!;
    expect(ca.isEndpoint, isTrue);
    expect(ca.countryCode, 'CA');
  });

  test('countries are grouped, localized and sorted by minimum delay', () {
    final catalog = ServerCatalog.parse(jsonEncode(_profile));

    expect(catalog.countryCount, 3);
    expect(countryName('US', AppLanguage.fa), 'آمریکا');
    expect(countryName('US', AppLanguage.en), 'United States');
    expect(countryName('CA', AppLanguage.en), 'Canada');
    expect(countryName('ZZ', AppLanguage.en), 'ZZ');
    expect(flagEmoji(''), '🌐');

    final delays = {'US-07': 180, 'JP-03': 90, 'CA-01': 0};
    expect(catalog.countryDelay('US', delays), 180);
    expect(catalog.countryDelay('JP', delays), 90);
    expect(catalog.countryDelay('CA', delays), 0);
  });

  test('malformed profiles fall back to an empty catalog', () {
    expect(ServerCatalog.parse('not json').isEmpty, isTrue);
    expect(ServerCatalog.parse('[]').isEmpty, isTrue);
  });

  test('counts are localized with correct English plurality', () {
    const fa = AppStrings(AppLanguage.fa);
    const en = AppStrings(AppLanguage.en);

    expect(fa.serversCount(1), '۱ سرور');
    expect(fa.serversCount(12), '۱۲ سرور');
    expect(en.serversCount(1), '1 server');
    expect(en.serversCount(12), '12 servers');
    expect(en.countriesCount(1), '1 country');
    expect(en.countriesCount(18), '18 countries');

    expect(fa.bytes(0), '۰ B');
    expect(en.bytes(0), '0 B');
    expect(fa.digits(123), '۱۲۳');
    expect(en.digits(123), '123');
  });
}
