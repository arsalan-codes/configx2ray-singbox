import 'dart:io';

import 'package:arsalan_confs/src/aether_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('defaults survive a JSON round trip', () {
    final decoded = AetherOptions.fromJson(
      const AetherOptions().toJson(),
    );

    expect(decoded.protocol, AetherProtocol.masque);
    expect(decoded.scan, AetherScan.balanced);
    expect(decoded.http2, isFalse);
    expect(decoded.strict, isFalse);
  });

  test('unknown JSON values fall back to the documented defaults', () {
    final decoded = AetherOptions.fromJson({
      'protocol': 'obsolete',
      'scan': 'fastest',
      'http2': 'yes',
      'strict': 1,
    });

    expect(decoded.protocol, AetherProtocol.masque);
    expect(decoded.scan, AetherScan.balanced);
    expect(decoded.http2, isFalse);
    expect(decoded.strict, isFalse);
  });

  test('every scan mode survives a JSON round trip', () {
    for (final scan in AetherScan.values) {
      final decoded = AetherOptions.fromJson({'scan': scan.name});
      expect(decoded.scan, scan);
    }
  });

  test('arguments carry the protocol, listener, config and scan', () {
    final args = const AetherOptions().arguments(
      port: 12345,
      config: r'C:\state\aether.toml',
    );

    expect(
      args,
      containsAllInOrder([
        '--masque',
        '--bind',
        '127.0.0.1:12345',
        '--config',
        r'C:\state\aether.toml',
        '-4',
        '--scan',
        'balanced',
      ]),
    );
    expect(args, containsAll(['--startup-secs', '120', '--quick-reconnect']));
    expect(args, isNot(contains('--h2')));
    expect(args, isNot(contains('--noize')));
    expect(args, isNot(contains('--fragment')));
  });

  test('strict mode adds GFW obfuscation and ClientHello fragmentation', () {
    final args = const AetherOptions(strict: true).arguments(
      port: 1234,
      config: 'aether.toml',
    );

    expect(
      args,
      containsAllInOrder(['--noize', 'gfw', '--fragment']),
    );
  });

  test('HTTP/2 is offered to MASQUE but not to WireGuard', () {
    final masque = const AetherOptions(http2: true).arguments(
      port: 1,
      config: 'aether.toml',
    );
    final wireguard = const AetherOptions(
      protocol: AetherProtocol.wireguard,
      http2: true,
    ).arguments(port: 1, config: 'aether.toml');

    expect(masque, contains('--h2'));
    expect(wireguard, contains('--wg'));
    expect(wireguard, isNot(contains('--h2')));
  });

  test(
    'findBinary honours DOOM_AETHER_BIN and the release layout',
    () async {
      final directory = await Directory.systemTemp.createTemp('aether-test-');
      addTearDown(() => directory.delete(recursive: true));
      final override = File(p.join(directory.path, 'custom-aether.exe'));
      await override.writeAsBytes(const [0]);
      final release = File(p.join(directory.path, 'aether', 'aether.exe'));
      await release.parent.create(recursive: true);
      await release.writeAsBytes(const [0]);

      expect(
        await AetherCore.findBinary(
          appDir: directory.path,
          environment: {'DOOM_AETHER_BIN': override.path},
        ),
        override.path,
      );
      expect(
        await AetherCore.findBinary(
          appDir: directory.path,
          environment: const {},
        ),
        release.path,
      );
      expect(
        await AetherCore.findBinary(
          appDir: p.join(directory.path, 'missing'),
          environment: const {},
        ),
        isNull,
      );
    },
    skip: AetherCore.isSupported ? false : 'Windows and Android only',
  );
}
