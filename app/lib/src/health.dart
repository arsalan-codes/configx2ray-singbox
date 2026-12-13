import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;

/// Rolling health for one server tag.
///
/// The controller records real probe and connection outcomes here; the UI uses
/// it for stability labels, quarantine badges and smarter recommendations.
/// Nothing is estimated when no measurement exists: latency stays null.
class ServerHealth {
  ServerHealth({required this.tag});

  final String tag;

  double? latencyMs;
  double? jitterMs;
  double? mbps;
  DateTime? mbpsAt;
  int successes = 0;
  int failures = 0;
  int consecutiveFailures = 0;
  DateTime? lastSuccessAt;
  DateTime? lastFailureAt;
  DateTime? quarantinedUntil;
  int quarantineLevel = 0;
  final List<DateTime> recentFailures = [];
  final List<int> history = [];

  static const _historyLimit = 12;
  static const _failureWindow = Duration(minutes: 10);
  static const _quarantineSteps = [
    Duration(minutes: 2),
    Duration(minutes: 10),
    Duration(minutes: 30),
    Duration(minutes: 60),
  ];

  bool isQuarantined(DateTime now) =>
      quarantinedUntil != null && quarantinedUntil!.isAfter(now);

  int failuresWithin(DateTime now) {
    var count = 0;
    for (final failure in recentFailures) {
      if (now.difference(failure) <= _failureWindow) count++;
    }
    return count;
  }

  /// Expected delivery time in milliseconds; lower is better.
  ///
  /// Latency alone cannot rank nodes: a 40 ms node that delivers 200 kbit/s is
  /// much worse than a 120 ms node that delivers 20 Mbit/s. The measured
  /// throughput therefore contributes an estimated transfer time for a
  /// representative payload.
  double score(DateTime now, {int fallbackDelay = 0}) {
    final base =
        latencyMs ?? (fallbackDelay > 0 ? fallbackDelay.toDouble() : 1200);
    final jitter = jitterMs ?? 0;
    final penalty = consecutiveFailures * 300.0 + failuresWithin(now) * 60.0;
    final attempts = successes + failures;
    final reliabilityPenalty = 600 * failures / (attempts + 4);
    final transfer = hasFreshThroughput(now) ? transferPenaltyMs() : 0.0;
    return base + jitter * 0.7 + penalty + reliabilityPenalty + transfer;
  }

  /// Time to move ~512 KiB at the measured rate, capped so one bad sample
  /// cannot dominate the ranking forever.
  double transferPenaltyMs() {
    final rate = mbps;
    if (rate == null || rate <= 0) return 0;
    final expected = (512 * 1024 * 8) / (rate * 1e6) * 1000;
    return expected.clamp(0, 20000) * 0.35;
  }

  /// True when the last throughput sample is still recent enough to trust.
  bool hasFreshThroughput(DateTime now, {Duration maxAge = const Duration(minutes: 30)}) {
    final at = mbpsAt;
    return mbps != null && at != null && now.difference(at) <= maxAge;
  }

  /// 0..1 quality estimate used for the stability label.
  double stability(DateTime now) {
    if (isQuarantined(now)) return 0;
    final attempts = successes + failures;
    // A small prior keeps a brand-new server from looking either perfect or bad.
    final successRate = (successes + 1) / (attempts + 2);
    final latency = latencyMs;
    final latencyQuality = latency == null
        ? 0.65
        : (1 - ((latency - 60) / 900)).clamp(0.0, 1.0).toDouble();
    final rate = hasFreshThroughput(now) ? mbps : null;
    final speedQuality = rate == null
        ? null
        : (rate / 8).clamp(0.0, 1.0).toDouble();
    final failurePenalty = math.min(0.5, consecutiveFailures * 0.18);
    final recentPenalty = math.min(0.25, failuresWithin(now) * 0.05);
    final value = speedQuality == null
        ? successRate * 0.55 +
              latencyQuality * 0.45 -
              failurePenalty -
              recentPenalty
        : successRate * 0.40 +
              latencyQuality * 0.25 +
              speedQuality * 0.35 -
              failurePenalty -
              recentPenalty;
    return value.clamp(0.0, 1.0).toDouble();
  }

  void recordSuccess(int latency, DateTime now) {
    final previous = latencyMs;
    latencyMs = previous == null
        ? latency.toDouble()
        : previous * 0.7 + latency * 0.3;
    if (previous != null) {
      final sample = (latency - previous).abs();
      jitterMs = jitterMs == null ? sample : jitterMs! * 0.7 + sample * 0.3;
    }
    successes++;
    consecutiveFailures = 0;
    quarantinedUntil = null;
    quarantineLevel = 0;
    recentFailures.clear();
    lastSuccessAt = now;
    history.add(latency);
    while (history.length > _historyLimit) {
      history.removeAt(0);
    }
  }

  void recordFailure(DateTime now) {
    failures++;
    consecutiveFailures++;
    lastFailureAt = now;
    recentFailures.add(now);
    while (recentFailures.length > 20) {
      recentFailures.removeAt(0);
    }
    if (consecutiveFailures >= 2) {
      final step = math.min(quarantineLevel, _quarantineSteps.length - 1);
      quarantinedUntil = now.add(_quarantineSteps[step]);
      quarantineLevel = math.min(
        quarantineLevel + 1,
        _quarantineSteps.length - 1,
      );
    }
  }

  /// Records a real throughput sample (Mbit/s). A slow sample also counts as a
  /// partial failure for ranking, without immediately quarantining the node.
  void recordThroughput(double value, DateTime now) {
    if (value <= 0) return;
    final previous = hasFreshThroughput(now) ? mbps : null;
    mbps = previous == null ? value : previous * 0.6 + value * 0.4;
    mbpsAt = now;
  }

  /// Clears a throughput sample that came from a different network path.
  void clearThroughput() {
    mbps = null;
    mbpsAt = null;
  }

  Map<String, Object?> toJson() => {
    'tag': tag,
    'latency': latencyMs,
    'jitter': jitterMs,
    'mbps': mbps,
    'mbpsAt': mbpsAt?.millisecondsSinceEpoch,
    'successes': successes,
    'failures': failures,
    'consecutive': consecutiveFailures,
    'lastSuccess': lastSuccessAt?.millisecondsSinceEpoch,
    'lastFailure': lastFailureAt?.millisecondsSinceEpoch,
    'quarantinedUntil': quarantinedUntil?.millisecondsSinceEpoch,
    'quarantineLevel': quarantineLevel,
    'history': history,
    'recentFailures': recentFailures
        .map((t) => t.millisecondsSinceEpoch)
        .toList(),
  };

  static ServerHealth fromJson(Map<String, dynamic> json) {
    final health = ServerHealth(tag: json['tag'] as String);
    health.latencyMs = (json['latency'] as num?)?.toDouble();
    health.jitterMs = (json['jitter'] as num?)?.toDouble();
    health.mbps = (json['mbps'] as num?)?.toDouble();
    health.successes = (json['successes'] as num?)?.toInt() ?? 0;
    health.failures = (json['failures'] as num?)?.toInt() ?? 0;
    health.consecutiveFailures = (json['consecutive'] as num?)?.toInt() ?? 0;
    health.quarantineLevel = (json['quarantineLevel'] as num?)?.toInt() ?? 0;
    DateTime? date(Object? value) => value is num
        ? DateTime.fromMillisecondsSinceEpoch(value.toInt())
        : null;
    health.lastSuccessAt = date(json['lastSuccess']);
    health.lastFailureAt = date(json['lastFailure']);
    health.quarantinedUntil = date(json['quarantinedUntil']);
    health.mbpsAt = date(json['mbpsAt']);
    final history = json['history'];
    if (history is List) {
      health.history.addAll(history.whereType<num>().map((v) => v.toInt()));
    }
    final failures = json['recentFailures'];
    if (failures is List) {
      health.recentFailures.addAll(
        failures.whereType<num>().map(
          (v) => DateTime.fromMillisecondsSinceEpoch(v.toInt()),
        ),
      );
    }
    return health;
  }
}

/// Persisted health for every known server tag.
class HealthBook {
  HealthBook([Map<String, ServerHealth>? servers]) : _servers = servers ?? {};

  final Map<String, ServerHealth> _servers;

  // Sorting calls scoreOf many times. Cache the newest timestamp instead of
  // rescanning the entire catalog for each comparison.
  DateTime? _latestSample;
  bool _indexed = false;

  bool hasThroughput(DateTime now) {
    if (!_indexed) {
      _latestSample = null;
      for (final health in _servers.values) {
        final time = health.mbpsAt;
        if (time != null && health.mbps != null &&
            (_latestSample == null || time.isAfter(_latestSample!))) {
          _latestSample = time;
        }
      }
      _indexed = true;
    }
    return _latestSample != null &&
        now.difference(_latestSample!) <= const Duration(minutes: 30);
  }

  ServerHealth? of(String tag) => _servers[tag];

  void recordLatencySeries(
    String tag,
    int median,
    DateTime at, {
    required int successes,
    required int failures,
    required double? jitter,
  }) {
    final health = _servers.putIfAbsent(tag, () => ServerHealth(tag: tag));
    final priorJitter = health.jitterMs;
    health.recordSuccess(median, at);
    health.successes += successes - 1;
    health.failures += failures;
    if (jitter != null) {
      health.jitterMs = priorJitter == null ? jitter : priorJitter * 0.7 + jitter * 0.3;
    }
  }

  bool isQuarantined(String tag, DateTime now) =>
      _servers[tag]?.isQuarantined(now) ?? false;

  double? scoreOf(String tag, DateTime now, {int fallbackDelay = 0}) {
    final health = _servers[tag];
    if (health == null) {
      return fallbackDelay > 0 ? fallbackDelay.toDouble() : null;
    }
    if (health.isQuarantined(now)) return null;
    return health.score(now, fallbackDelay: fallbackDelay);
  }

  double? stabilityOf(String tag, DateTime now) =>
      _servers[tag]?.stability(now);

  void recordSuccess(String tag, int latency, DateTime now) {
    _servers
        .putIfAbsent(tag, () => ServerHealth(tag: tag))
        .recordSuccess(latency, now);
  }

  void recordFailure(String tag, DateTime now) {
    _servers.putIfAbsent(tag, () => ServerHealth(tag: tag)).recordFailure(now);
  }

  void recordThroughput(String tag, double mbps, DateTime now) {
    _indexed = false;
    _servers
        .putIfAbsent(tag, () => ServerHealth(tag: tag))
        .recordThroughput(mbps, now);
  }

  double? throughputOf(String tag, DateTime now) {
    final health = _servers[tag];
    if (health == null || !health.hasFreshThroughput(now)) return null;
    return health.mbps;
  }

  /// Clears throughput samples, e.g. after a network change invalidated them.
  void clearThroughput() {
    _indexed = false;
    for (final health in _servers.values) {
      health.clearThroughput();
    }
  }

  /// Drops entries for servers that no longer exist in the subscription.
  void prune(Set<String> validTags) {
    _indexed = false;
    _servers.removeWhere((tag, _) => !validTags.contains(tag));
  }

  /// Clears quarantine and failure history while keeping latency samples.
  void resetFailures() {
    for (final health in _servers.values) {
      health.failures = 0;
      health.consecutiveFailures = 0;
      health.recentFailures.clear();
      health.quarantinedUntil = null;
      health.quarantineLevel = 0;
    }
  }

  String encode() =>
      jsonEncode(_servers.values.map((h) => h.toJson()).toList());

  static HealthBook decode(String? raw, {Set<String>? validTags}) {
    if (raw == null || raw.isEmpty) return HealthBook();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return HealthBook();
      final book = HealthBook();
      for (final entry in decoded) {
        if (entry is! Map) continue;
        final map = entry.map((key, value) => MapEntry(key.toString(), value));
        final tag = map['tag'];
        if (tag is! String || tag.isEmpty) continue;
        if (validTags != null && !validTags.contains(tag)) continue;
        book._servers[tag] = ServerHealth.fromJson(map);
      }
      return book;
    } catch (_) {
      return HealthBook();
    }
  }

  /// Decodes persisted health on a worker isolate; the book can hold a hundred
  /// entries and its JSON parse should not delay the first frame.
  static Future<HealthBook> decodeAsync(
    String? raw, {
    Set<String>? validTags,
  }) => Isolate.run(() => decode(raw, validTags: validTags));

  int get length => _servers.length;
}

/// UI-facing quality bucket derived from [ServerHealth.stability].
enum HealthLabel { excellent, good, fair, poor, unknown }

HealthLabel labelFor(double? stability) {
  if (stability == null) return HealthLabel.unknown;
  if (stability >= 0.8) return HealthLabel.excellent;
  if (stability >= 0.6) return HealthLabel.good;
  if (stability >= 0.4) return HealthLabel.fair;
  return HealthLabel.poor;
}
