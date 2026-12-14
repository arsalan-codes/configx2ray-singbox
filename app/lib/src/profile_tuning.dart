import 'dart:convert';

/// Applies the app's stability overrides to a published profile before the
/// engine reads it.
///
/// The feed is generated for generic clients. Three defaults there break the
/// "connected but nothing loads" case on mobile networks:
///
/// * a 9000-byte TUN MTU, which black-holes large packets behind paths that do
///   not carry 9 KB frames (small requests work, images and video stall);
/// * no DNS cache, so every new connection re-resolves through the tunnel;
/// * URL-test groups with a wide tolerance and connection-breaking switches.
///
/// The user's visible profile is still stored verbatim; only the copy handed to
/// the engine is tuned, and every override is skipped when the profile already
/// sets a safer value.
class ProfileTuning {
  const ProfileTuning._();

  /// Conservative MTU for TUN on mobile and unknown ISP paths.
  static const mtu = 1400;

  /// Wide enough for sing-box's default allocation, small enough to stay cheap.
  static const dnsCacheCapacity = 4096;

  /// A selector that only re-ranks inside 25 ms stops flapping.
  static const urlTestTolerance = 25;

  /// The engine's background URL test while the app does its own measuring.
  static const idleUrlTestInterval = '30m';

  /// Intervals at or below this are the ones that keep waking the radio.
  static const _shortInterval = Duration(minutes: 10);

  /// Parses a sing-box duration such as `5m`, `300s` or a bare millisecond
  /// number, so only genuinely short intervals are stretched.
  static bool _isShortInterval(String raw) {
    final match = RegExp(
      r'^(\d+)\s*(ms|s|m|h)?$',
    ).firstMatch(raw.trim().toLowerCase());
    if (match == null) return false;
    final value = int.tryParse(match.group(1)!);
    if (value == null) return false;
    final unit = match.group(2) ?? 'ms';
    final duration = switch (unit) {
      'ms' => Duration(milliseconds: value),
      's' => Duration(seconds: value),
      'm' => Duration(minutes: value),
      _ => Duration(hours: value),
    };
    return duration <= _shortInterval;
  }

  /// Builds the profile used for measurement only.
  ///
  /// The TUN inbound is removed so starting the engine does not touch the
  /// system's routing: the app can then ask the controller to make a real
  /// request through any node without stealing the user's traffic. A mixed
  /// inbound and the controller are added when the profile lacks them.
  static String measurementProfile(String json) {
    if (json.trim().isEmpty) return json;
    try {
      final decoded = jsonDecode(json);
      if (decoded is! Map<String, dynamic>) return json;

      final inboundList = decoded['inbounds'];
      final kept = <Map>[];
      var hasMixed = false;
      if (inboundList is List) {
        for (final inbound in inboundList.whereType<Map>()) {
          final type = inbound['type']?.toString();
          if (type == 'tun') continue;
          if (type == 'mixed' || type == 'http' || type == 'socks') {
            hasMixed = true;
            // Never expose a proxy outside this machine during measurement.
            inbound['listen'] = '127.0.0.1';
          }
          kept.add(inbound);
        }
      }
      if (!hasMixed) {
        kept.add({
          'type': 'mixed',
          'tag': 'mixed-in',
          'listen': '127.0.0.1',
          'listen_port': 2080,
        });
      }
      decoded['inbounds'] = kept;

      final experimental = decoded['experimental'];
      final map = experimental is Map
          ? Map<String, dynamic>.from(experimental)
          : <String, dynamic>{};
      final clash = map['clash_api'];
      final clashMap = clash is Map
          ? Map<String, dynamic>.from(clash)
          : <String, dynamic>{};
      clashMap['external_controller'] ??= '127.0.0.1:9090';
      map['clash_api'] = clashMap;
      decoded['experimental'] = map;

      return jsonEncode(decoded);
    } catch (_) {
      return json;
    }
  }

  /// In the app, the controller owns the probe schedule. Retain every group and
  /// its feed order.
  ///
  /// url-test groups are kept: sing-box tests their members at start and moves
  /// off a dead one by itself. Converting them into selectors pinned to the
  /// first member turned a dead default node (0.8.1 shipped a dead wireguard
  /// endpoint as CA-01 in `fast`) into a tunnel that could never carry a packet.
  /// The interval stays generous so the engine does not wake the radio often.
  static String clientProfile(String json) {
    final profile = jsonDecode(apply(json)) as Map<String, dynamic>;
    for (final group in _outboundsOf(profile)) {
      if (group['type'] != 'urltest') continue;
      if (group['outbounds'] is! List || (group['outbounds'] as List).isEmpty) {
        continue;
      }
      group['interval'] = idleUrlTestInterval;
      group['tolerance'] = urlTestTolerance;
    }
    return jsonEncode(profile);
  }

  static String apply(String json) {
    if (json.trim().isEmpty) return json;
    try {
      final decoded = jsonDecode(json);
      if (decoded is! Map<String, dynamic>) return json;
      var changed = false;

      final inbounds = decoded['inbounds'];
      if (inbounds is List) {
        for (final inbound in inbounds.whereType<Map>()) {
          if (inbound['type'] != 'tun') continue;
          final current = inbound['mtu'];
          final value = current is num ? current.toInt() : 0;
          if (value > mtu) {
            inbound['mtu'] = mtu;
            changed = true;
          }
        }
      }

      final dns = decoded['dns'];
      if (dns is Map) {
        if (dns['independent_cache'] == null) {
          dns['independent_cache'] = true;
          changed = true;
        }
        final capacity = dns['cache_capacity'];
        if (capacity is! num || capacity <= 0) {
          dns['cache_capacity'] = dnsCacheCapacity;
          changed = true;
        }
      }

      for (final outbound in _outboundsOf(decoded)) {
        if (outbound['type'] != 'urltest') continue;
        final tolerance = outbound['tolerance'];
        if (tolerance is num && tolerance > urlTestTolerance) {
          outbound['tolerance'] = urlTestTolerance;
          changed = true;
        }
        // The app measures every node itself, so the engine's own 5-minute
        // sweep only wakes the radio for nothing. Stretch it; the value stays a
        // plain duration that every sing-box version accepts.
        final interval = outbound['interval']?.toString();
        if (interval != null && _isShortInterval(interval)) {
          outbound['interval'] = idleUrlTestInterval;
          changed = true;
        }
      }

      final route = decoded['route'];
      if (route is Map && route['default_domain_resolver'] == null) {
        final local = _localDnsTag(decoded['dns']);
        if (local != null) {
          route['default_domain_resolver'] = local;
          changed = true;
        }
      }

      return changed ? jsonEncode(decoded) : json;
    } catch (_) {
      // A profile we cannot parse is passed through untouched; the engine and
      // the catalog parser both reject it with their own error.
      return json;
    }
  }

  static Iterable<Map> _outboundsOf(Map<String, dynamic> decoded) {
    final outbounds = decoded['outbounds'];
    if (outbounds is! List) return const <Map>[];
    return outbounds.whereType<Map>();
  }

  /// Tag of the local DNS server, when the profile declares one.
  static String? _localDnsTag(Object? dns) {
    if (dns is! Map) return null;
    final servers = dns['servers'];
    if (servers is! List) return null;
    for (final server in servers.whereType<Map>()) {
      if (server['type'] != 'local') continue;
      final tag = server['tag']?.toString();
      if (tag != null && tag.isNotEmpty) return tag;
    }
    return null;
  }
}
