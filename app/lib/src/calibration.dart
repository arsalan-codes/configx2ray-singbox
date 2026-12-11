import 'models/server_info.dart';

/// Decides which nodes to try, in order, when automatic mode has to find a node
/// that actually carries traffic.
///
/// Measured on this machine: only 3–6 of 110 published nodes answered a real
/// delay test, while several of those answered with 5–13 Mbit/s and delays of
/// 0.4–3.4 s. A node that looks "slow" can be the only usable one, and a node
/// that looks "fast" or silent can move nothing. So the order is:
///
/// 1. nodes with a known delay, fastest first (cheap and usually good),
/// 2. nodes never measured, in catalog order (the delay test may have failed
///    for a reason unrelated to throughput),
/// 3. nothing that is quarantined or already selected.
List<String> calibrationOrder({
  required List<ServerInfo> servers,
  required Map<String, int> delays,
  Set<String> quarantined = const {},
  String? activeTag,
  int limit = 4,
}) {
  if (limit <= 0) return const [];
  final known = <ServerInfo>[];
  final unknown = <ServerInfo>[];
  for (final server in servers) {
    if (server.tag == activeTag) continue;
    if (quarantined.contains(server.tag)) continue;
    final delay = delays[server.tag] ?? 0;
    if (delay > 0) {
      known.add(server);
    } else {
      unknown.add(server);
    }
  }
  known.sort((a, b) {
    final byDelay = (delays[a.tag] ?? 0).compareTo(delays[b.tag] ?? 0);
    return byDelay != 0 ? byDelay : a.number.compareTo(b.number);
  });
  unknown.sort((a, b) {
    final byCountry = a.countryCode.compareTo(b.countryCode);
    return byCountry != 0 ? byCountry : a.number.compareTo(b.number);
  });

  final result = <String>[];
  for (final server in [...known, ...unknown]) {
    if (result.length >= limit) break;
    result.add(server.tag);
  }
  return result;
}
