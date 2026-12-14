import 'dart:convert';
import 'transports.dart';

enum PsiMode { auto, normal, conduit, cdn_fronting, custom }

/// Protocol names and flags in psiphon-tunnel-core v2.0.44.
class PsiphonOptions {
  const PsiphonOptions({
    this.mode = PsiMode.auto,
    this.country = '',
    this.aggressive = false,
    this.socks = 20808,
    this.http = 20809,
    this.lan = false,
    this.builtIn = true,
    this.cdn = const {'TLS', 'HTTP', 'QUIC'},
    this.custom = const [],
  });
  final PsiMode mode;
  final String country;
  final int socks, http;
  final bool aggressive, lan, builtIn;
  final Set<String> cdn;
  final List<String> custom;

  static const fronting = {
    'TLS': 'FRONTED-MEEK-OSSH',
    'HTTP': 'FRONTED-MEEK-HTTP-OSSH',
    'QUIC': 'FRONTED-MEEK-QUIC-OSSH',
  };

  List<String> get protocols => switch (mode) {
    PsiMode.auto => const [],
    PsiMode.normal =>
      psiphonProtocols
          .where((p) => !p.startsWith('INPROXY-') && !p.startsWith('FRONTED-'))
          .toList(),
    PsiMode.conduit =>
      psiphonProtocols.where((p) => p.startsWith('INPROXY-')).toList(),
    PsiMode.cdn_fronting => [
      for (final k in fronting.keys)
        if (cdn.contains(k)) fronting[k]!,
    ],
    PsiMode.custom => custom,
  };

  void validate() {
    if (country.isNotEmpty && !RegExp(r'^[A-Z]{2}$').hasMatch(country))
      throw const FormatException('country');
    if (socks == http ||
        [socks, http].any(
          (port) => port < 1024 || port > 65535 || port == 2080 || port == 9090,
        ))
      throw const FormatException('ports');
    if ((mode != PsiMode.auto && protocols.isEmpty) ||
        !protocols.every(psiphonProtocols.contains))
      throw const FormatException('protocol');
  }

  Map<String, dynamic> apply(Map<String, dynamic> distribution) {
    validate();
    final config = Map<String, dynamic>.of(distribution);
    for (final key in [
      'ListenInterface',
      'LimitTunnelProtocols',
      'EgressRegion',
      'ConnectionWorkerPoolSize',
      'StaggerConnectionWorkersMilliseconds',
      'InproxyAllowClient',
      'InproxyTunnelProtocolSelectionProbability',
    ]) {
      config.remove(key);
    }
    final onlyInproxy =
        protocols.isNotEmpty &&
        protocols.every((p) => p.startsWith('INPROXY-'));
    return {
      ...config,
      'DisableLocalHTTPProxy': false,
      'DisableLocalSocksProxy': false,
      'LocalSocksProxyPort': socks,
      'LocalHttpProxyPort': http,
      'UseUnixDomainSockets': false,
      if (lan) 'ListenInterface': 'any',
      if (country.isNotEmpty) 'EgressRegion': country,
      if (protocols.isNotEmpty) 'LimitTunnelProtocols': protocols,
      if (onlyInproxy) ...{
        'InproxyAllowClient': true,
        'InproxyTunnelProtocolSelectionProbability': 1.0,
      },
      if (aggressive) ...{
        'ConnectionWorkerPoolSize': 12,
        'StaggerConnectionWorkersMilliseconds': 50,
      },
    };
  }

  String encode() => jsonEncode({
    'mode': mode.name,
    'country': country,
    'aggressive': aggressive,
    'socks': socks,
    'http': http,
    'lan': lan,
    'builtIn': builtIn,
    'cdn': cdn.toList(),
    'custom': custom,
  });
  static PsiphonOptions decode(
    String? value, {
    List<String> legacy = const [],
  }) {
    try {
      if (value == null)
        return legacy.isEmpty
            ? const PsiphonOptions()
            : PsiphonOptions(mode: PsiMode.custom, custom: legacy);
      final j = jsonDecode(value);
      final options = PsiphonOptions(
        mode: PsiMode.values.byName(j['mode']),
        country: j['country'],
        aggressive: j['aggressive'],
        socks: j['socks'],
        http: j['http'],
        lan: j['lan'],
        builtIn: j['builtIn'],
        cdn: Set<String>.from(j['cdn']),
        custom: List<String>.from(j['custom']),
      );
      options.validate();
      return options;
    } catch (_) {
      return const PsiphonOptions();
    }
  }
}
