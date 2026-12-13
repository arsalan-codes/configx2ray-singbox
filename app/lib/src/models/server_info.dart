import 'dart:convert';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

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
    this.aliases = const [],
    this.feedRank = 0,
    this.identityHash = '',
  });

  final int feedRank;
  final String identityHash;
  final String tag;
  final String countryCode;
  final int number;
  final bool isEndpoint;

  /// Other profile tags that describe exactly the same node.
  ///
  /// The published feed contains the same server under several tags (one
  /// cluster had 24 identical entries). They are real selectable outbounds, so
  /// they stay usable, but the user should see one row per node and automatic
  /// mode must not treat copies as independent candidates.
  final List<String> aliases;

  int get duplicateCount => aliases.length;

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
///
/// Country groups and the tag indexes are built once when the catalog is
/// created. The location screen used to rebuild them on every frame, which was
/// pure allocation churn while connected and ticking.
class ServerCatalog {
  ServerCatalog._(
    this.servers,
    this.rootTag,
    this.defaultGroupTag,
    this.probeTargets,
    this.countries,
    this._byTag,
    this._probeByTag,
    this._byCountry,
    this._canonicalByTag,
  );

  factory ServerCatalog({
    required List<ServerInfo> servers,
    required String rootTag,
    required String defaultGroupTag,
    List<ProbeTarget> probeTargets = const [],
    Map<String, ServerInfo>? byTag,
  }) {
    final frozenServers = List<ServerInfo>.unmodifiable(servers);
    final frozenTargets = List<ProbeTarget>.unmodifiable(probeTargets);
    final grouped = <String, List<ServerInfo>>{};
    for (final server in frozenServers) {
      grouped.putIfAbsent(server.countryCode, () => <ServerInfo>[]).add(server);
    }
    final countries = grouped.entries
        .map(
          (entry) => ServerCountry(
            entry.key,
            List<ServerInfo>.unmodifiable(entry.value),
          ),
        )
        .toList(growable: false)
      ..sort((a, b) => a.code.compareTo(b.code));
    final byCountry = <String, ServerCountry>{
      for (final country in countries) country.code: country,
    };
    final index = byTag ?? {for (final server in frozenServers) server.tag: server};
    final canonical = <String, String>{
      for (final server in frozenServers) server.tag: server.tag,
      for (final server in frozenServers)
        for (final alias in server.aliases) alias: server.tag,
    };
    return ServerCatalog._(
      frozenServers,
      rootTag,
      defaultGroupTag,
      frozenTargets,
      List<ServerCountry>.unmodifiable(countries),
      Map<String, ServerInfo>.unmodifiable(index),
      Map<String, ProbeTarget>.unmodifiable({
        for (final target in frozenTargets) target.tag: target,
      }),
      Map<String, ServerCountry>.unmodifiable(byCountry),
      Map<String, String>.unmodifiable(canonical),
    );
  }

  static final empty = ServerCatalog(
    servers: const [],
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

  /// Country groups, built once and shared by every list rebuild.
  final List<ServerCountry> countries;

  final Map<String, ServerInfo> _byTag;
  final Map<String, ProbeTarget> _probeByTag;
  final Map<String, ServerCountry> _byCountry;
  final Map<String, String> _canonicalByTag;

  bool get isEmpty => servers.isEmpty;
  int get count => servers.length;

  ServerInfo? byTag(String tag) => _byTag[tag];

  /// Maps any profile tag, including a duplicate alias, to the node that
  /// represents it. Engine results arrive under whichever tag it tested, so
  /// every lookup of a measurement must go through this.
  ServerInfo? resolve(String tag) {
    final canonical = _canonicalByTag[tag];
    return canonical == null ? null : _byTag[canonical];
  }

  String canonicalTag(String tag) => _canonicalByTag[tag] ?? tag;

  /// Total profile entries, including duplicates of the same node.
  int get entryCount {
    var total = servers.length;
    for (final server in servers) {
      total += server.aliases.length;
    }
    return total;
  }

  /// Servers of one country, used by per-country health checks.
  List<ServerInfo> serversInCountry(String code) =>
      _byCountry[code]?.servers ?? const [];

  /// TCP endpoint for a server, used by the connection health probe.
  ProbeTarget? probeTargetFor(String tag) => _probeByTag[tag];

  int get countryCount => countries.length;

  /// Minimum known delay for a country, or 0 when nothing is measured.
  int countryDelay(String code, Map<String, int> delays) {
    var best = 0;
    for (final server in serversInCountry(code)) {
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
      final probeTargets = <ProbeTarget>[];
      final seen = <String>{};
      final endpointNodes = Set<Map>.identity()..addAll(endpoints);
      final byIdentity = <String, _NodeGroup>{};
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
        final location = _locationFromTag(tag, fallbackNumber);
        final identity = _identityOf(node);
        final group = byIdentity.putIfAbsent(
          identity,
          () => _NodeGroup(
            identity: identity,
            tags: <_TagInfo>[],
            isEndpoint: endpointNodes.contains(node),
          ),
        );
        group.tags.add(
          _TagInfo(tag: tag, code: location.code, number: location.number),
        );
        if (group.isEndpoint != endpointNodes.contains(node)) {
          group.isEndpoint = endpointNodes.contains(node);
        }
      }

      final servers = <ServerInfo>[];
      final canonicalProbes = <ProbeTarget>[];
      for (final group in byIdentity.values) {
        final ordered = [...group.tags]
          ..sort((a, b) => a.tag.compareTo(b.tag));
        final canonical = ordered.first;
        // Country comes from the tag that actually carries a country prefix; a
        // renamed/unnamed duplicate must not hide the real location.
        final located = ordered.firstWhere(
          (tag) => tag.code.isNotEmpty,
          orElse: () => canonical,
        );
        final aliases = [
          for (final tag in ordered.skip(1)) tag.tag,
        ];
        servers.add(
          ServerInfo(
            tag: canonical.tag,
            feedRank: servers.length,
            identityHash: sha256.convert(utf8.encode(group.identity)).toString(),
            countryCode: located.code,
            number: located.number,
            isEndpoint: group.isEndpoint,
            aliases: List<String>.unmodifiable(aliases),
          ),
        );
        final probe = probeTargets.firstWhere(
          (target) => target.tag == canonical.tag,
          orElse: () => probeTargets.firstWhere(
            (target) => aliases.contains(target.tag),
            orElse: () => const ProbeTarget('', '', 0),
          ),
        );
        if (probe.tag.isNotEmpty) canonicalProbes.add(probe);
      }

      servers.sort((a, b) {
        final byCountry = a.countryCode.compareTo(b.countryCode);
        return byCountry != 0 ? byCountry : a.number.compareTo(b.number);
      });

      return ServerCatalog(
        servers: servers,
        rootTag: rootTag,
        defaultGroupTag: defaultGroup,
        probeTargets: canonicalProbes,
      );
    } catch (_) {
      return empty;
    }
  }

  /// Stable identity of a node: the full connection definition, with the tag
  /// removed. Two entries that differ only in their label are the same server;
  /// a different transport path or credential stays a separate node.
  static String fingerprint(Map node) =>
      sha256.convert(utf8.encode(_identityOf(node))).toString();

  static String _identityOf(Map node) {
    final copy = <String, Object?>{};
    for (final entry in node.entries) {
      final key = entry.key.toString();
      if (key == 'tag') continue;
      copy[key] = entry.value;
    }
    return jsonEncode(_canonical(copy));
  }

  static Object? _canonical(Object? value) {
    if (value is Map) {
      final keys = value.keys.map((key) => key.toString()).toList()..sort();
      return {for (final key in keys) key: _canonical(value[key])};
    }
    if (value is List) return [for (final item in value) _canonical(item)];
    return value;
  }

  /// Reads a country and a stable number from a generated tag.
  ///
  /// The published feed uses `US-22`; older/personal feeds use `US_22`,
  /// `[US] 22` or `US 8.211.53.194`. Anything else keeps an empty code and is
  /// grouped as "other" instead of silently landing in a wrong country.
  static _TagInfo _locationFromTag(String tag, int fallbackNumber) {
    final match = RegExp(
      r'^[\[\(]?([A-Za-z]{2})[\]\)]?[\-_\s]+(\d{1,4})$',
    ).firstMatch(tag.trim());
    if (match != null) {
      return _TagInfo(
        tag: tag,
        code: match.group(1)!.toUpperCase(),
        number: int.parse(match.group(2)!),
      );
    }
    final trailing = RegExp(r'(\d+)\s*$').firstMatch(tag);
    return _TagInfo(
      tag: tag,
      code: '',
      number: trailing == null ? fallbackNumber : int.parse(trailing.group(1)!),
    );
  }

  /// Parses the profile on a worker isolate so a 116-outbound subscription
  /// cannot stall the first frame or a live traffic animation.
  static Future<ServerCatalog> parseAsync(String json) =>
      Isolate.run(() => parse(json));

  static Map? _firstSelector(List<Map> outbounds, String? tag) {
    for (final outbound in outbounds) {
      if (outbound['type'] != 'selector') continue;
      if (tag == null || outbound['tag'] == tag) return outbound;
    }
    return null;
  }
}

/// A parsed tag: profile tag, country code (empty when unknown) and number.
class _TagInfo {
  const _TagInfo({
    required this.tag,
    required this.code,
    required this.number,
  });

  final String tag;
  final String code;
  final int number;
}

/// Every tag that resolves to the same node.
class _NodeGroup {
  _NodeGroup({
    required this.identity,
    required this.tags,
    required this.isEndpoint,
  });

  final String identity;
  final List<_TagInfo> tags;
  bool isEndpoint;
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
