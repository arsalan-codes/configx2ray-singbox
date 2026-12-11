import 'dart:convert';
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

  int failuresWithin(DateTime now) => recentFailures
      .where((time) => now.difference(time) <= _failureWindow)
      .length;

  /// Expected delivery time in milliseconds; lower is better.
  ///
  /// Falls back to the last raw delay when no EWMA exists, and to a neutral
  /// value when nothing has been measured at all.
  double score(DateTime now, {int fallbackDelay = 0}) {
    final base =
        latencyMs ?? (fallbackDelay > 0 ? fallbackDelay.toDouble() : 1200);
    final jitter = jitterMs ?? 0;
    final penalty = consecutiveFailures * 300.0 + failuresWithin(now) * 60.0;
    return base + jitter * 0.5 + penalty;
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
    final failurePenalty = math.min(0.5, consecutiveFailures * 0.18);
    final recentPenalty = math.min(0.25, failuresWithin(now) * 0.05);
    final value =
        successRate * 0.55 +
        latencyQuality * 0.45 -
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

  Map<String, Object?> toJson() => {
    'tag': tag,
    'latency': latencyMs,
    'jitter': jitterMs,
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

  ServerHealth? of(String tag) => _servers[tag];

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

  /// Drops entries for servers that no longer exist in the subscription.
  void prune(Set<String> validTags) {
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
