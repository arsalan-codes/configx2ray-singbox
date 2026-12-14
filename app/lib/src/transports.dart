import 'dart:io';

// Mirrors psiphon-tunnel-core v2.0.44, psiphon/common/protocol/protocol.go.
// TAPDANCE is disabled upstream. Conjure has no WebRTC variant.
const _base = [
  'SSH',
  'OSSH',
  'TLS-OSSH',
  'SHADOWSOCKS-OSSH',
  'UNFRONTED-MEEK-OSSH',
  'UNFRONTED-MEEK-HTTPS-OSSH',
  'UNFRONTED-MEEK-SESSION-TICKET-OSSH',
  'FRONTED-MEEK-OSSH',
  'FRONTED-MEEK-HTTP-OSSH',
  'QUIC-OSSH',
  'FRONTED-MEEK-QUIC-OSSH',
  'CONJURE-OSSH',
];
final psiphonProtocols = List<String>.unmodifiable([
  ..._base,
  for (final p in _base)
    if (p != 'CONJURE-OSSH') 'INPROXY-WEBRTC-$p',
]);

class TorBridges {
  static const modes = [
    'direct',
    'mixed',
    'vanilla',
    'obfs4',
    'snowflake',
    'meek_lite',
    'webtunnel',
    'obfs3',
    'obfs2',
    'scramblesuit',
  ];
  final String mode;
  final List<String> lines;
  const TorBridges.direct() : mode = 'direct', lines = const [];
  const TorBridges._(this.mode, this.lines);
  Set<String> get transports => {
    for (final line in lines)
      if (modes.skip(3).contains(line.split(' ').first)) line.split(' ').first,
  };
  bool get needsHelper => transports.isNotEmpty;

  factory TorBridges.parse(String mode, String input) {
    if (mode == 'direct') return const TorBridges.direct();
    if (!modes.contains(mode) || input.length > 65536) {
      throw const FormatException('Unsupported transport');
    }
    final lines = <String>{};
    var number = 0;
    for (final raw in input.split('\n')) {
      number++;
      var line = raw.trim().replaceFirst(
        RegExp(r'^Bridge\s+', caseSensitive: false),
        '',
      );
      if (line.isEmpty || line.startsWith('#')) continue;
      line = line.replaceFirst(RegExp(r'^(?:meek|meek-azure) +'), 'meek_lite ');
      Never invalid() => throw FormatException('Invalid bridge', null, number);
      if (line.length > 4096 || RegExp(r'''[^ -~]|[#"'\\]''').hasMatch(line))
        invalid();
      final fields = line.split(RegExp(' +'));
      final kind = modes.skip(3).contains(fields.first)
          ? fields.first
          : 'vanilla';
      if (mode != 'mixed' && mode != kind) invalid();
      if (kind != 'vanilla') fields.removeAt(0);
      if (fields.isEmpty) invalid();
      final addr = RegExp(
        r'^(\[[0-9a-fA-F:]+\]|[0-9.]+):(\d{1,5})$',
      ).firstMatch(fields.removeAt(0));
      if (addr == null ||
          InternetAddress.tryParse(
                addr[1]!.replaceAll(RegExp(r'[\[\]]'), ''),
              ) ==
              null ||
          !int.parse(addr[2]!).betweenPorts)
        invalid();
      if (fields.isNotEmpty &&
          RegExp(r'^[A-Fa-f0-9]{40}$').hasMatch(fields.first)) {
        fields.removeAt(0);
      }
      final args = <String, String>{};
      for (final field in fields) {
        final m = RegExp(r'^([\w-]+)=(.+)$').firstMatch(field);
        if (m == null || args.containsKey(m[1])) invalid();
        args[m[1]!] = m[2]!;
      }
      if (kind == 'vanilla' && args.isNotEmpty) invalid();
      if (kind == 'obfs4' &&
          (!RegExp(r'^[A-Za-z0-9+/]{70}={0,2}$').hasMatch(args['cert'] ?? '') ||
              !['0', '1', '2'].contains(args['iat-mode'])))
        invalid();
      if (kind == 'scramblesuit' && !args.containsKey('password')) invalid();
      if (kind == 'meek_lite' || kind == 'webtunnel') {
        final url = Uri.tryParse(args['url'] ?? '');
        if (url == null || !url.isScheme('https') || url.host.isEmpty)
          invalid();
      }
      lines.add(line);
      if (lines.length > 32) invalid();
    }
    if (lines.isEmpty) throw const FormatException('No bridges');
    return TorBridges._(mode, List.unmodifiable(lines));
  }

  String torrc(String executable) => [
    if (lines.isNotEmpty) 'UseBridges 1\n',
    if (needsHelper)
      "ClientTransportPlugin ${transports.join(',')} exec $executable\n",
    for (final line in lines) 'Bridge $line\n',
  ].join();
}

extension on int {
  bool get betweenPorts => this > 0 && this <= 65535;
}
