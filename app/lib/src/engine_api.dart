import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:http/http.dart' as http;

import 'probe_policy.dart';

/// Result of one delayed-request measurement.
///
/// [delayMs] is null when the engine did not answer (node down, timeout, or the
/// node is not exposed by the controller). Callers must treat null as "unknown",
/// never as "fast".
class DelayResult {
  const DelayResult(this.delayMs, {this.unavailable = false});
  const DelayResult.unknown() : delayMs = null, unavailable = false;
  const DelayResult.notExposed() : delayMs = null, unavailable = true;

  final int? delayMs;
  final bool unavailable;
}

/// A short series of end-to-end HTTPS measurements on one outbound.
class LatencySeries {
  const LatencySeries(this.samples);

  final List<DelayResult> samples;

  // Never score a lone response or an unavailable controller as healthy.
  double? get confirmedScore {
    if (successes < 2 || successes * 2 <= attempts) return null;
    return medianMs!.toDouble() + (jitterMs ?? 0) * .5 + 500 * (attempts - successes);
  }

  int get attempts => samples.length;
  int get successes => samples.where((sample) => sample.delayMs != null).length;
  bool get unavailable => samples.every((sample) => sample.unavailable);

  double? get jitterMs {
    final values = samples.map((sample) => sample.delayMs).whereType<int>().toList();
    if (values.length < 2) return null;
    var change = 0;
    for (var index = 1; index < values.length; index++) {
      change += (values[index] - values[index - 1]).abs();
    }
    return change / (values.length - 1);
  }

  int? get medianMs {
    final values = [
      for (final sample in samples)
        if (sample.delayMs case final int value) value,
    ]..sort();
    if (values.isEmpty) return null;
    return (values[(values.length - 1) ~/ 2] + values[values.length ~/ 2] + 1) ~/ 2;
  }
}

/// Talks to the running engine's own HTTP controller (the Clash-compatible API
/// that every sing-box build in this app starts on loopback).
///
/// Why not the platform channel: `urlTest(groupTag)` only tests one group, and a
/// raw TCP handshake measures the CDN edge in front of a node rather than the
/// proxy path. `/proxies/<tag>/delay` sends a real request *through that node*
/// and returns its end-to-end latency, which is what a user means by "ping".
class EngineApi {
  EngineApi({http.Client? client, String? baseUrl})
    : _client = client ?? http.Client(),
      // The field is mutable so a resolved port can be cached per run.
      // ignore: prefer_initializing_formals
      _baseUrl = baseUrl;

  /// Request target used by the app's own latency probes.
  ///
  /// Cloudflare's 204 endpoint is what the published profile's own URL test
  /// uses, so it is reachable from the same exits; gstatic is the fallback for
  /// nodes that block one but not the other.
  static const probeUrl = 'https://cp.cloudflare.com/generate_204';
  static const fallbackProbeUrl = 'https://www.gstatic.com/generate_204';

  /// Ports to try when the stored one does not answer. The plugin's own client
  /// defaults to 9090, and the bundled profiles ask for 9090 as well.
  static const candidatePorts = [9090, 9091, 9099, 6170];

  static String _configuredBaseUrl() {
    var port = 9090;
    try {
      final configured = CsSettingsStorage().getClashApiPort();
      if (configured > 0 && configured < 65536) port = configured;
    } catch (_) {
      // The storage helper is Windows/Android only; the documented default is
      // what the bundled profile asks the engine to listen on.
    }
    return 'http://127.0.0.1:$port';
  }

  final http.Client _client;
  String? _baseUrl;
  String? _workingBaseUrl;

  String get baseUrl => _workingBaseUrl ?? _baseUrl ?? _configuredBaseUrl();

  /// Finds the controller that actually answers and remembers it for this run.
  ///
  /// A single guessed port was the weak point: if the engine listened elsewhere
  /// every poll failed silently and the UI showed zeros.
  Future<String?> resolveBaseUrl({bool force = false}) async {
    if (!force) {
      final known = _workingBaseUrl;
      if (known != null && await _reachable(known)) return known;
    }
    final candidates = <String>{
      baseUrl,
      _configuredBaseUrl(),
      for (final port in candidatePorts) 'http://127.0.0.1:$port',
    };
    for (final candidate in candidates) {
      if (await _reachable(candidate)) {
        _workingBaseUrl = candidate;
        _baseUrl = candidate;
        return candidate;
      }
    }
    _workingBaseUrl = null;
    return null;
  }

  Future<bool> _reachable(String base) async {
    try {
      final response = await _client
          .get(Uri.parse('$base/version'))
          .timeout(const Duration(milliseconds: 900));
      if (response.statusCode != 200) return false;
      final body = jsonDecode(response.body);
      return body is Map && body['version'] is String;
    } catch (_) {
      return false;
    }
  }

  /// End-to-end latency of [tag] through the tunnel.
  Future<DelayResult> proxyDelay(
    String tag, {
    String url = probeUrl,
    Duration timeout = const Duration(milliseconds: 4000),
  }) async {
    final uri = Uri.parse(
      '$baseUrl/proxies/${Uri.encodeComponent(tag)}/delay'
      '?url=${Uri.encodeQueryComponent(url)}&timeout=${timeout.inMilliseconds}',
    );
    final http.Response response;
    try {
      response = await _client
          .get(uri)
          .timeout(timeout + const Duration(seconds: 2));
    } catch (_) {
      return const DelayResult.unknown();
    }
    if (response.statusCode == 404) return const DelayResult.notExposed();
    if (response.statusCode != 200) return const DelayResult.unknown();
    try {
      final body = jsonDecode(response.body);
      if (body is! Map) return const DelayResult.unknown();
      final delay = body['delay'];
      if (delay is num && delay > 0) {
        return DelayResult(delay.round());
      }
    } catch (_) {
      // Malformed body: unknown, not fast.
    }
    return const DelayResult.unknown();
  }

  /// Use an independent endpoint to confirm a miss. A tie-breaker is
  /// warranted only for a split result or widely divergent timings.
  Future<LatencySeries> adaptiveDelay(String tag, {
    required bool Function() active, bool healthOnly = false,
  }) async {
    final results = <DelayResult>[];
    for (var i = 0; i < 3 && active(); i++) {
      final result = await proxyDelay(tag,
          url: i == 1 ? fallbackProbeUrl : probeUrl,
          timeout: const Duration(seconds: 5));
      if (result.unavailable) {
        if (results.isEmpty) results.add(result);
        break;
      }
      results.add(result);
      if (i == 0 && healthOnly && result.delayMs != null) break;
      if (i == 1 && (ProbePolicy.consistent(results.first.delayMs, result.delayMs) ||
          results.every((sample) => sample.delayMs == null))) break;
    }
    return LatencySeries(List.unmodifiable(results));
  }

  /// Rotates targets so an endpoint-specific failure cannot look like a fast
  /// connection or conceal repeated request failures.
  Future<LatencySeries> sampleLatency(String tag, {int count = 3}) async {
    final samples = <DelayResult>[];
    for (var index = 0; index < count; index++) {
      final result = await proxyDelay(
        tag,
        url: index.isOdd ? fallbackProbeUrl : probeUrl,
        timeout: const Duration(seconds: 4),
      );
      samples.add(result);
      if (result.unavailable) {
        if (samples.length == 1) break;
        samples.removeLast();
        break;
      }
    }
    return LatencySeries(List.unmodifiable(samples));
  }

  /// Latency of every member of [groupTag] in a single engine call.
  Future<Map<String, int>> groupDelays(
    String groupTag, {
    String url = probeUrl,
    Duration timeout = const Duration(milliseconds: 5000),
  }) async {
    final uri = Uri.parse(
      '$baseUrl/group/${Uri.encodeComponent(groupTag)}/delay'
      '?url=${Uri.encodeQueryComponent(url)}&timeout=${timeout.inMilliseconds}',
    );
    try {
      final response = await _client
          .get(uri)
          .timeout(timeout + const Duration(seconds: 2));
      if (response.statusCode != 200) return const {};
      final body = jsonDecode(response.body);
      if (body is! Map) return const {};
      return {
        for (final entry in body.entries)
          if (entry.value is num && (entry.value as num) > 0)
            entry.key.toString(): (entry.value as num).round(),
      };
    } catch (_) {
      return const {};
    }
  }

  /// Selects [tag] inside [groupTag]. Returns false when the engine refused.
  Future<bool> select(String groupTag, String tag) async {
    try {
      final response = await _client
          .put(
            Uri.parse('$baseUrl/proxies/${Uri.encodeComponent(groupTag)}'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({'name': tag}),
          )
          .timeout(const Duration(seconds: 4));
      return response.statusCode == 200 || response.statusCode == 204;
    } catch (_) {
      return false;
    }
  }

  /// Node the engine currently uses for [groupTag], or null when unknown.
  Future<String?> currentSelection(String groupTag) async {
    try {
      final response = await _client
          .get(Uri.parse('$baseUrl/proxies/${Uri.encodeComponent(groupTag)}'))
          .timeout(const Duration(seconds: 3));
      if (response.statusCode != 200) return null;
      final body = jsonDecode(response.body);
      if (body is Map && body['now'] is String) {
        final now = body['now'] as String;
        return now.isEmpty ? null : now;
      }
    } catch (_) {
      // Unknown selection is recoverable; the caller falls back to its own tag.
    }
    return null;
  }

  /// True when the controller answers at all.
  Future<bool> isReachable() async {
    try {
      final response = await _client
          .get(Uri.parse('$baseUrl/version'))
          .timeout(const Duration(seconds: 2));
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Cumulative upload/download byte counters the engine reports.
  ///
  /// The Flutter plugin only exposes a status stream on Android; on Windows
  /// `connectedStatusStream` is unimplemented, which is why the home screen
  /// showed 0 B/s forever. `/connections` answers on both platforms and carries
  /// the core's own totals.
  Future<TrafficTotals?> trafficTotals() async {
    try {
      final response = await _client
          .get(Uri.parse('$baseUrl/connections'))
          .timeout(const Duration(seconds: 2));
      if (response.statusCode != 200) return null;
      final body = jsonDecode(response.body);
      if (body is! Map) return null;
      final down = body['downloadTotal'];
      final up = body['uploadTotal'];
      if (down is! num || up is! num) return null;
      return TrafficTotals(download: down.toInt(), upload: up.toInt());
    } catch (_) {
      // A missing controller is not an error: the caller keeps its last values.
      return null;
    }
  }

  void close() => _client.close();
}

/// Engine-reported cumulative counters.
class TrafficTotals {
  const TrafficTotals({required this.download, required this.upload});

  final int download;
  final int upload;
}

/// Reads the profile's local proxy listener and controller so probes use the
/// same addresses the engine was actually started with.
class ProfileEndpoints {
  const ProfileEndpoints({required this.proxyHost, required this.proxyPort});

  final String proxyHost;
  final int proxyPort;

  static const fallback = ProfileEndpoints(
    proxyHost: '127.0.0.1',
    proxyPort: 2080,
  );

  /// Extracts the first loopback `mixed`/`http`/`socks` inbound.
  static ProfileEndpoints fromProfile(String json) {
    try {
      final decoded = jsonDecode(json);
      if (decoded is! Map) return fallback;
      final inbounds = decoded['inbounds'];
      if (inbounds is! List) return fallback;
      for (final inbound in inbounds.whereType<Map>()) {
        final type = inbound['type']?.toString();
        if (type != 'mixed' && type != 'http' && type != 'socks') continue;
        final port = inbound['listen_port'];
        final portValue = port is int ? port : int.tryParse('$port');
        if (portValue == null || portValue <= 0 || portValue > 65535) continue;
        final host = inbound['listen']?.toString();
        final loopback = host == null || host.isEmpty || host == '127.0.0.1';
        return ProfileEndpoints(
          proxyHost: loopback ? '127.0.0.1' : host,
          proxyPort: portValue,
        );
      }
    } catch (_) {
      // Fall through to the documented defaults.
    }
    return fallback;
  }

  String get authority => '$proxyHost:$proxyPort';

  String get findProxy => 'PROXY $authority';
}

/// Shared HTTP client settings for local loopback calls.
void configureLocalClient(HttpClient client, {String? findProxy}) {
  client
    ..connectionTimeout = const Duration(seconds: 3)
    ..idleTimeout = const Duration(seconds: 5)
    ..autoUncompress = false;
  if (findProxy != null) client.findProxy = (_) => findProxy;
}
