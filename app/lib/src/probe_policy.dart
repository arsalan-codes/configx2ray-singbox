/// A single, foreground-only budget shared by the Locations tab and retries.
class ProbePolicy {
  static const freshness = Duration(minutes: 20);
  static const manualLimit = 12;
  static const previewLimit = 4;
  static const recoveryLimit = 3;

  static bool previewAllowed({
    required String network,
    required bool foreground,
    required bool visible,
    required DateTime now,
    required DateTime? last,
  }) => foreground && visible &&
      (network == 'wifi' || network == 'ethernet') &&
      (last == null || now.difference(last) >= freshness);

  static Duration healthInterval(int successes, {required bool metered}) {
    if (successes == 0) return const Duration(seconds: 15);
    if (successes == 1) return const Duration(minutes: 1);
    return Duration(minutes: metered ? 10 : 5);
  }

  static bool consistent(int? first, int? second) {
    if (first == null || second == null) return false;
    final delta = (first - second).abs();
    return delta <= 35 || delta * 8 <= first + second;
  }
}
