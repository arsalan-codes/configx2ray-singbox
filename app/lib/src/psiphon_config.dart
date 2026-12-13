import 'dart:convert';

/// Import only distribution settings. The app owns paths, ports, logging and
/// routing, including when a pasted operator file contains other options.
String parsePsiphonConfig(String input, {bool windows = false}) {
  if (input.length > 512 * 1024) throw const FormatException();
  final source = jsonDecode(input);
  if (source is! Map<String, dynamic>) throw const FormatException();
  String field(String key) {
    final value = source[key];
    if (value is! String || value.trim().isEmpty || value.contains('\x00')) {
      throw const FormatException();
    }
    return value.trim();
  }

  final urls = source['RemoteServerListURLs'];
  if (urls is! List || urls.isEmpty) throw const FormatException();
  final servers = <Map<String, dynamic>>[];
  for (final item in urls) {
    if (item is! Map || item['URL'] is! String) throw const FormatException();
    final encoded = item['URL'] as String;
    final address = Uri.tryParse(utf8.decode(base64Decode(encoded)));
    final attempt = item['OnlyAfterAttempts'] ?? 0;
    if (address == null || address.scheme != 'https' || address.host.isEmpty ||
        address.userInfo.isNotEmpty || attempt is! int || attempt < 0) {
      throw const FormatException();
    }
    servers.add({'URL': encoded, 'OnlyAfterAttempts': attempt});
  }
  if (!servers.any((item) => item['OnlyAfterAttempts'] == 0)) {
    throw const FormatException();
  }
  final publicKey = field('RemoteServerListSignaturePublicKey');
  if (base64Decode(publicKey).isEmpty) throw const FormatException();
  final version = source['ClientVersion'];
  if (version != null || windows) {
    if (version is! String || (int.tryParse(version) ?? -1) < (windows ? 45 : 0)) {
      throw const FormatException();
    }
  }
  return jsonEncode({
    if (version != null) 'ClientVersion': version,
    'PropagationChannelId': field('PropagationChannelId'),
    'SponsorId': field('SponsorId'),
    'RemoteServerListURLs': servers,
    'RemoteServerListSignaturePublicKey': publicKey,
  });
}
