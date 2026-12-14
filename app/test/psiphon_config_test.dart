import 'dart:convert';
import 'package:arsalan_confs/src/psiphon_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final config = {
    'PropagationChannelId': 'example',
    'SponsorId': 'example',
    'RemoteServerListURLs': [{'URL': base64Encode(utf8.encode('https://example.org/list'))}],
    'RemoteServerListSignaturePublicKey': base64Encode([1, 2, 3]),
    'ListenInterface': 'any',
    'DataRootDirectory': '/tmp',
  };
  test('Windows requires an operator-provided compatible client version', () {
    expect(() => parsePsiphonConfig(jsonEncode(config), windows: true), throwsFormatException);
    final source = jsonEncode({...config, 'ClientVersion': '45'});
    expect(jsonDecode(parsePsiphonConfig(source, windows: true))['ClientVersion'], '45');
  });
  test('import strips local paths and network overrides', () {
    final parsed = jsonDecode(parsePsiphonConfig(jsonEncode(config))) as Map;
    expect(parsed.containsKey('ListenInterface'), isFalse);
    expect(parsed.containsKey('DataRootDirectory'), isFalse);
    expect(parsed['SponsorId'], 'example');
  });
  test('import rejects missing distribution and invalid lists', () {
    for (final value in ['{}', 'null', 'broken', jsonEncode({...config,
      'RemoteServerListURLs': [{'URL': base64Encode(utf8.encode('http://example.org/list'))}],
    })]) {
      expect(() => parsePsiphonConfig(value), throwsFormatException);
    }
  });

  test('an app-injected upstream proxy rides on the parsed distribution', () {
    final parsed = parsePsiphonConfig(jsonEncode(config));
    final withAether = jsonDecode(
      withUpstreamProxy(parsed, 'socks5://127.0.0.1:41819'),
    ) as Map;
    expect(withAether['UpstreamProxyURL'], 'socks5://127.0.0.1:41819');
    // The distribution settings survive untouched.
    expect(withAether['SponsorId'], 'example');
    expect(withAether['PropagationChannelId'], 'example');
    expect(withAether['RemoteServerListURLs'], isA<List>());
  });

  test('only a loopback SOCKS5 upstream is accepted', () {
    final parsed = parsePsiphonConfig(jsonEncode(config));
    for (final invalid in [
      'http://127.0.0.1:8080',
      'socks5://192.0.2.5:1080',
      'socks5://user:pass@127.0.0.1:1080',
      'socks5://127.0.0.1',
      'broken',
    ]) {
      expect(
        () => withUpstreamProxy(parsed, invalid),
        throwsFormatException,
        reason: invalid,
      );
    }
  });
}
