import 'dart:math' as math;

/// Turns the engine's cumulative byte counters into session totals and live
/// rates that survive counter resets.
///
/// The previous code kept `max(previous, current)` for the totals and sampled
/// the rate whenever the engine happened to push an update. That broke in two
/// visible ways: a service reload reset the engine counters and the home screen
/// froze, and the chart scrolled at the stream's event rate instead of one
/// sample per second.
class TrafficMeter {
  TrafficMeter({this.rateSmoothing = 0.4});

  /// Weight of the newest rate sample; 1.0 means no smoothing.
  final double rateSmoothing;

  int? _lastDown;
  int? _lastUp;
  DateTime? _lastAt;
  int _completedDown = 0;
  int _completedUp = 0;
  int _down = 0;
  int _up = 0;
  double _downRate = 0;
  double _upRate = 0;

  /// Total bytes received in this session, including before a counter reset.
  int get sessionDown => _completedDown + _down;
  int get sessionUp => _completedUp + _up;
  int get sessionBytes => sessionDown + sessionUp;

  /// Smoothed bytes per second.
  int get downlinkRate => _downRate.round();
  int get uplinkRate => _upRate.round();

  void reset() {
    _lastDown = null;
    _lastUp = null;
    _lastAt = null;
    _completedDown = 0;
    _completedUp = 0;
    _down = 0;
    _up = 0;
    _downRate = 0;
    _upRate = 0;
  }

  /// Feeds one engine status. Returns false when the reading cannot be used
  /// (missing totals), so the caller keeps the previous state.
  bool update({
    required int downTotal,
    required int upTotal,
    required DateTime at,
    bool available = true,
  }) {
    if (!available || downTotal < 0 || upTotal < 0) return false;

    final lastDown = _lastDown;
    final lastUp = _lastUp;
    final lastAt = _lastAt;

    // A lower cumulative total means the engine restarted its counter (service
    // reload, profile switch, tunnel restart), or that this platform reports
    // per-interval totals rather than a cumulative counter. Bank the previous
    // bytes and still produce a rate sample from the new value, otherwise a
    // build that resets on every event would show 0 B/s forever.
    if (lastDown != null &&
        lastUp != null &&
        (downTotal < lastDown || upTotal < lastUp)) {
      _completedDown += lastDown;
      _completedUp += lastUp;
      final seconds = lastAt == null
          ? 1.0
          : math.max(0.1, at.difference(lastAt).inMilliseconds / 1000);
      _downRate = _smooth(_downRate, downTotal / seconds);
      _upRate = _smooth(_upRate, upTotal / seconds);
      _down = downTotal;
      _up = upTotal;
      _lastDown = downTotal;
      _lastUp = upTotal;
      _lastAt = at;
      return true;
    }

    _down = downTotal;
    _up = upTotal;
    _lastDown = downTotal;
    _lastUp = upTotal;

    if (lastDown == null || lastUp == null || lastAt == null) {
      _lastAt = at;
      return true;
    }

    final elapsedMs = at.difference(lastAt).inMilliseconds;
    if (elapsedMs < 100) return true;
    final seconds = elapsedMs / 1000;
    final downDelta = (downTotal - lastDown).clamp(0, 1 << 62);
    final upDelta = (upTotal - lastUp).clamp(0, 1 << 62);
    _downRate = _smooth(_downRate, downDelta / seconds);
    _upRate = _smooth(_upRate, upDelta / seconds);
    _lastAt = at;
    return true;
  }

  double _smooth(double previous, double sample) {
    if (previous == 0) return sample;
    return previous * (1 - rateSmoothing) + sample * rateSmoothing;
  }
}
