import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:http/http.dart' as http;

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
      _baseUrl = baseUrl ?? _discoverBaseUrl();

  /// Request target used by the app's own latency probes.
  static const probeUrl = 'https://www.gstatic.com/generate_204';

  static String _discoverBaseUrl() {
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
  final String _baseUrl;

  String get baseUrl => _baseUrl;

  /// End-to-end latency of [tag] through the tunnel.
  Future<DelayResult> proxyDelay(
    String tag, {
    String url = probeUrl,
    Duration timeout = const Duration(milliseconds: 4000),
  }) async {
    final uri = Uri.parse(
      '$_baseUrl/proxies/${Uri.encodeComponent(tag)}/delay'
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

  /// Latency of every member of [groupTag] in a single engine call.
  Future<Map<String, int>> groupDelays(
    String groupTag, {
    String url = probeUrl,
    Duration timeout = const Duration(milliseconds: 5000),
  }) async {
    final uri = Uri.parse(
      '$_baseUrl/group/${Uri.encodeComponent(groupTag)}/delay'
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
            Uri.parse('$_baseUrl/proxies/${Uri.encodeComponent(groupTag)}'),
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
          .get(Uri.parse('$_baseUrl/proxies/${Uri.encodeComponent(groupTag)}'))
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
          .get(Uri.parse('$_baseUrl/version'))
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
          .get(Uri.parse('$_baseUrl/connections'))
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
