import 'dart:convert';

import '../i18n/language.dart';

/// A single proxy node, exposed to the UI only as a location and a number.
///
/// Protocol fields are deliberately not part of this model: the user picks a
/// country/server, never a config.
class ServerInfo {
  const ServerInfo({
    required this.tag,
    required this.countryCode,
    required this.number,
    required this.isEndpoint,
  });

  final String tag;
  final String countryCode;
  final int number;
  final bool isEndpoint;

  String get flag => flagEmoji(countryCode);

  String get numberLabel => number.toString().padLeft(2, '0');
}

/// Network address used only for latency probing; never shown to the user.
class ProbeTarget {
  const ProbeTarget(this.tag, this.host, this.port);

  final String tag;
  final String host;
  final int port;
}

/// All servers in the active profile, parsed locally so the list is available
/// even before a VPN connection exists.
class ServerCatalog {
  const ServerCatalog({
    required this.servers,
    required this.rootTag,
    required this.defaultGroupTag,
    this.probeTargets = const [],
    this._byTag = const {},
  });

  static const empty = ServerCatalog(
    servers: [],
    rootTag: 'arsalanConfs',
    defaultGroupTag: 'fast',
  );

  final List<ServerInfo> servers;

  /// Selector that `route.final` points at; the app switches nodes through it.
  final String rootTag;

  /// Group the selector uses by default (normally `fast`), i.e. auto mode.
  final String defaultGroupTag;

  /// TCP endpoints used for latency measurement while disconnected.
  final List<ProbeTarget> probeTargets;

  final Map<String, ServerInfo> _byTag;

  bool get isEmpty => servers.isEmpty;
  int get count => servers.length;

  ServerInfo? byTag(String tag) => _byTag[tag];

  /// TCP endpoint for a server, used by the connection health probe.
  ProbeTarget? probeTargetFor(String tag) {
    for (final target in probeTargets) {
      if (target.tag == tag) return target;
    }
    return null;
  }

  List<ServerCountry> get countries {
    final grouped = <String, List<ServerInfo>>{};
    for (final server in servers) {
      grouped.putIfAbsent(server.countryCode, () => []).add(server);
    }
    final countries = grouped.entries
        .map((entry) => ServerCountry(entry.key, entry.value))
        .toList(growable: false);
    countries.sort((a, b) => a.code.compareTo(b.code));
    return countries;
  }

  int get countryCount => countries.length;

  /// Minimum known delay for a country, or 0 when nothing is measured.
  int countryDelay(String code, Map<String, int> delays) {
    var best = 0;
    for (final server in servers) {
      if (server.countryCode != code) continue;
      final delay = delays[server.tag] ?? 0;
      if (delay <= 0) continue;
      if (best == 0 || delay < best) best = delay;
    }
    return best;
  }

  static ServerCatalog parse(String json) {
    try {
      final decoded = jsonDecode(json);
      if (decoded is! Map<String, dynamic>) return empty;
      final outbounds =
          (decoded['outbounds'] as List?)?.whereType<Map>().toList(
            growable: false,
          ) ??
          const [];
      final endpoints =
          (decoded['endpoints'] as List?)?.whereType<Map>().toList(
            growable: false,
          ) ??
          const [];

      final route = decoded['route'];
      var rootTag = 'arsalanConfs';
      if (route is Map && route['final'] is String) {
        rootTag = route['final'] as String;
      }

      var rootSelector = _firstSelector(outbounds, rootTag);
      rootSelector ??= _firstSelector(outbounds, null);
      rootTag = rootSelector?['tag']?.toString() ?? rootTag;
      final defaultGroup = rootSelector?['default']?.toString() ?? 'fast';

      const hiddenTypes = {
        'selector',
        'urltest',
        'direct',
        'block',
        'dns',
        'tor',
      };
      final servers = <ServerInfo>[];
      final probeTargets = <ProbeTarget>[];
      final seen = <String>{};
      var fallbackNumber = 0;

      for (final node in [...outbounds, ...endpoints]) {
        final tag = node['tag']?.toString();
        final type = node['type']?.toString() ?? '';
        if (tag == null || tag.isEmpty || !seen.add(tag)) continue;
        if (hiddenTypes.contains(type)) continue;
        fallbackNumber++;
        final host = node['server']?.toString();
        final rawPort = node['server_port'];
        final port = rawPort is int
            ? rawPort
            : int.tryParse(rawPort?.toString() ?? '');
        if (host != null && host.isNotEmpty && port != null && port > 0) {
          probeTargets.add(ProbeTarget(tag, host, port));
        }
        final match = RegExp(r'^([A-Za-z]{2})-(\d+)$').firstMatch(tag);
        var code = '';
        var number = fallbackNumber;
        if (match != null) {
          code = match.group(1)!.toUpperCase();
          number = int.parse(match.group(2)!);
        } else {
          final trailing = RegExp(r'(\d+)$').firstMatch(tag);
          if (trailing != null) number = int.parse(trailing.group(1)!);
        }
        servers.add(
          ServerInfo(
            tag: tag,
            countryCode: code,
            number: number,
            isEndpoint: endpoints.contains(node),
          ),
        );
      }

      servers.sort((a, b) {
        final byCountry = a.countryCode.compareTo(b.countryCode);
        return byCountry != 0 ? byCountry : a.number.compareTo(b.number);
      });

      return ServerCatalog(
        servers: List.unmodifiable(servers),
        rootTag: rootTag,
        defaultGroupTag: defaultGroup,
        probeTargets: List.unmodifiable(probeTargets),
        byTag: Map.unmodifiable({for (final s in servers) s.tag: s}),
      );
    } catch (_) {
      return empty;
    }
  }

  static Map? _firstSelector(List<Map> outbounds, String? tag) {
    for (final outbound in outbounds) {
      if (outbound['type'] != 'selector') continue;
      if (tag == null || outbound['tag'] == tag) return outbound;
    }
    return null;
  }
}

/// Servers of one country, used for the location list.
class ServerCountry {
  const ServerCountry(this.code, this.servers);

  final String code;
  final List<ServerInfo> servers;

  String name(AppLanguage language) => countryName(code, language);
  String get flag => flagEmoji(code);
  int get count => servers.length;
}

class _CountryName {
  const _CountryName(this.fa, this.en);

  final String fa;
  final String en;
}

const _countryNames = <String, _CountryName>{
  'AE': _CountryName('امارات', 'United Arab Emirates'),
  'AM': _CountryName('ارمنستان', 'Armenia'),
  'AR': _CountryName('آرژانتین', 'Argentina'),
  'AT': _CountryName('اتریش', 'Austria'),
  'AU': _CountryName('استرالیا', 'Australia'),
  'AZ': _CountryName('آذربایجان', 'Azerbaijan'),
  'BD': _CountryName('بنگلادش', 'Bangladesh'),
  'BE': _CountryName('بلژیک', 'Belgium'),
  'BG': _CountryName('بلغارستان', 'Bulgaria'),
  'BR': _CountryName('برزیل', 'Brazil'),
  'BY': _CountryName('بلاروس', 'Belarus'),
  'CA': _CountryName('کانادا', 'Canada'),
  'CH': _CountryName('سوئیس', 'Switzerland'),
  'CL': _CountryName('شیلی', 'Chile'),
  'CN': _CountryName('چین', 'China'),
  'CY': _CountryName('قبرس', 'Cyprus'),
  'CZ': _CountryName('چک', 'Czechia'),
  'DE': _CountryName('آلمان', 'Germany'),
  'DK': _CountryName('دانمارک', 'Denmark'),
  'EE': _CountryName('استونی', 'Estonia'),
  'EG': _CountryName('مصر', 'Egypt'),
  'ES': _CountryName('اسپانیا', 'Spain'),
  'FI': _CountryName('فنلاند', 'Finland'),
  'FR': _CountryName('فرانسه', 'France'),
  'GB': _CountryName('بریتانیا', 'United Kingdom'),
  'GE': _CountryName('گرجستان', 'Georgia'),
  'GR': _CountryName('یونان', 'Greece'),
  'HK': _CountryName('هنگ‌کنگ', 'Hong Kong'),
  'HR': _CountryName('کرواسی', 'Croatia'),
  'HU': _CountryName('مجارستان', 'Hungary'),
  'ID': _CountryName('اندونزی', 'Indonesia'),
  'IE': _CountryName('ایرلند', 'Ireland'),
  'IL': _CountryName('اسرائیل', 'Israel'),
  'IN': _CountryName('هند', 'India'),
  'IS': _CountryName('ایسلند', 'Iceland'),
  'IT': _CountryName('ایتالیا', 'Italy'),
  'JP': _CountryName('ژاپن', 'Japan'),
  'KR': _CountryName('کره جنوبی', 'South Korea'),
  'KZ': _CountryName('قزاقستان', 'Kazakhstan'),
  'LK': _CountryName('سریلانکا', 'Sri Lanka'),
  'LT': _CountryName('لیتوانی', 'Lithuania'),
  'LV': _CountryName('لتونی', 'Latvia'),
  'MD': _CountryName('مولداوی', 'Moldova'),
  'MT': _CountryName('مالت', 'Malta'),
  'MX': _CountryName('مکزیک', 'Mexico'),
  'MY': _CountryName('مالزی', 'Malaysia'),
  'NL': _CountryName('هلند', 'Netherlands'),
  'NO': _CountryName('نروژ', 'Norway'),
  'NP': _CountryName('نپال', 'Nepal'),
  'NZ': _CountryName('نیوزیلند', 'New Zealand'),
  'PH': _CountryName('فیلیپین', 'Philippines'),
  'PK': _CountryName('پاکستان', 'Pakistan'),
  'PL': _CountryName('لهستان', 'Poland'),
  'PT': _CountryName('پرتغال', 'Portugal'),
  'QA': _CountryName('قطر', 'Qatar'),
  'RO': _CountryName('رومانی', 'Romania'),
  'RS': _CountryName('صربستان', 'Serbia'),
  'RU': _CountryName('روسیه', 'Russia'),
  'SA': _CountryName('عربستان', 'Saudi Arabia'),
  'SC': _CountryName('سیشل', 'Seychelles'),
  'SE': _CountryName('سوئد', 'Sweden'),
  'SG': _CountryName('سنگاپور', 'Singapore'),
  'SI': _CountryName('اسلوونی', 'Slovenia'),
  'SK': _CountryName('اسلواکی', 'Slovakia'),
  'TH': _CountryName('تایلند', 'Thailand'),
  'TR': _CountryName('ترکیه', 'Türkiye'),
  'TW': _CountryName('تایوان', 'Taiwan'),
  'UA': _CountryName('اوکراین', 'Ukraine'),
  'US': _CountryName('آمریکا', 'United States'),
  'VN': _CountryName('ویتنام', 'Vietnam'),
  'ZA': _CountryName('آفریقای جنوبی', 'South Africa'),
};

String countryName(String code, AppLanguage language) {
  final entry = _countryNames[code.toUpperCase()];
  if (entry != null) return language.isPersian ? entry.fa : entry.en;
  if (code.isEmpty) {
    return language.isPersian ? 'سایر کشورها' : 'Other locations';
  }
  return code.toUpperCase();
}

String flagEmoji(String code) {
  final upper = code.toUpperCase();
  if (upper.length != 2 ||
      upper.codeUnitAt(0) < 0x41 ||
      upper.codeUnitAt(1) < 0x41) {
    return '🌐';
  }
  return String.fromCharCodes(
    upper.codeUnits.map((unit) => 0x1F1E6 + (unit - 0x41)),
  );
}
