import 'dart:convert';
import 'dart:io';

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
  test('live rate labels format real byte counts in both languages', () {
    expect(const AppStrings(AppLanguage.en).rate(1024), '1.0 KB/s');
    expect(const AppStrings(AppLanguage.fa).rate(1536), '۱٫۵ KB/ث');
  });

  test('feed rank survives country grouping and identity survives renaming', () {
    final catalog = ServerCatalog.parse(jsonEncode(_profile));
    expect(catalog.byTag('US-07')!.feedRank, lessThan(catalog.byTag('JP-03')!.feedRank));
    final changed = ServerCatalog.parse(jsonEncode(_profile).replaceAll('US-07', 'US-09'));
    expect(changed.byTag('US-09')!.identityHash, catalog.byTag('US-07')!.identityHash);
  });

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

  test('identical nodes are collapsed and keep every alias', () {
    final node = {
      'type': 'vmess',
      'server': '203.0.113.9',
      'server_port': 18000,
      'uuid': 'f8c8dc3d-0d37-46b0-8b34-a7232882fcfe',
    };
    final profile = {
      'inbounds': [
        {'type': 'tun', 'tag': 'tun-in'},
      ],
      'outbounds': [
        {'type': 'selector', 'tag': 'arsalanConfs', 'outbounds': ['fast'], 'default': 'fast'},
        {'type': 'urltest', 'tag': 'fast', 'outbounds': ['US-01', 'US-02', 'US-03']},
        {...node, 'tag': 'US-01'},
        {...node, 'tag': 'US-02'},
        {...node, 'tag': 'US-03'},
        {
          'type': 'vmess',
          'server': '203.0.113.9',
          'server_port': 18000,
          'uuid': 'f8c8dc3d-0d37-46b0-8b34-a7232882fcfe',
          'transport': {'type': 'ws', 'path': '/ws'},
          'tag': 'US-04',
        },
      ],
      'route': {'final': 'arsalanConfs'},
    };

    final catalog = ServerCatalog.parse(jsonEncode(profile));

    expect(catalog.entryCount, 4);
    expect(catalog.count, 2, reason: 'a different transport is a different node');
    final collapsed = catalog.byTag('US-01')!;
    expect(collapsed.aliases, ['US-02', 'US-03']);
    expect(collapsed.duplicateCount, 2);
    // Every alias resolves to the same canonical node.
    expect(catalog.resolve('US-03')!.tag, 'US-01');
    expect(catalog.canonicalTag('US-02'), 'US-01');
    expect(catalog.resolve('US-04')!.tag, 'US-04');
    // One probe per unique node, not per published tag.
    expect(catalog.probeTargets.length, 2);
  });

  test('the published feed parses and collapses any duplicates', () {
    final candidates = [
      File('../dist/arsalanConfs.json'),
      File('dist/arsalanConfs.json'),
    ];
    final file = candidates.where((file) => file.existsSync()).firstOrNull;
    if (file == null) {
      markTestSkipped('published feed is not present in this checkout');
      return;
    }
    final catalog = ServerCatalog.parse(file.readAsStringSync());

    expect(catalog.count, greaterThan(0));
    expect(catalog.countryCount, greaterThan(5));
    // The generator now deduplicates before publishing, so equality is the
    // expected state; if a feed still repeats a node, it must collapse.
    expect(catalog.count, lessThanOrEqualTo(catalog.entryCount));

    final us = catalog.countries.where((country) => country.code == 'US');
    expect(us, isNotEmpty);
    final usCountry = us.first;
    final usEntries = usCountry.servers.fold<int>(
      0,
      (sum, server) => sum + 1 + server.aliases.length,
    );
    expect(usEntries, greaterThanOrEqualTo(usCountry.count));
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
