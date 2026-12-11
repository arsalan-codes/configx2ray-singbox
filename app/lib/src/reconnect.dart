/// Exponential reconnect backoff with a hard attempt limit.
///
/// Kept free of Flutter and network dependencies so the policy can be tested
/// deterministically. A successful connection creates a fresh policy instance.
class ReconnectPolicy {
  const ReconnectPolicy({
    this.delays = const [
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
      Duration(seconds: 16),
      Duration(seconds: 30),
    ],
  });

  final List<Duration> delays;

  int get maxAttempts => delays.length;

  /// Delay before the next attempt, or null when attempts are exhausted.
  Duration? delayFor(int attempt) {
    if (attempt < 0 || attempt >= delays.length) return null;
    return delays[attempt];
  }
}
