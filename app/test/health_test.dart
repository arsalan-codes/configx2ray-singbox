import 'package:arsalan_confs/src/health.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t0 = DateTime(2026, 12, 11, 12);

  test('latency is smoothed and jitter tracks change', () {
    final health = ServerHealth(tag: 'DE-01');
    health.recordSuccess(100, t0);
    expect(health.latencyMs, 100);
    health.recordSuccess(200, t0);
    expect(health.latencyMs, closeTo(130, 0.001));
    expect(health.jitterMs, closeTo(100, 0.001));
    expect(health.successes, 2);
    expect(health.history, [100, 200]);
  });

  test('two consecutive failures quarantine and block selection', () {
    final book = HealthBook();
    book.recordFailure('US-01', t0);
    expect(book.isQuarantined('US-01', t0), isFalse);
    book.recordFailure('US-01', t0);
    final health = book.of('US-01')!;
    expect(health.isQuarantined(t0), isTrue);
    expect(health.quarantinedUntil, t0.add(const Duration(minutes: 2)));
    expect(book.scoreOf('US-01', t0, fallbackDelay: 50), isNull);
    expect(book.stabilityOf('US-01', t0), 0);

    // Expiry restores eligibility without erasing history.
    final later = t0.add(const Duration(minutes: 3));
    expect(health.isQuarantined(later), isFalse);
    final score = book.scoreOf('US-01', later, fallbackDelay: 50);
    expect(score, isNotNull);
    expect(score! > 50, isTrue);
  });

  test('quarantine escalates and a success clears it', () {
    final health = ServerHealth(tag: 'JP-01');
    health.recordFailure(t0);
    health.recordFailure(t0);
    final firstUntil = health.quarantinedUntil!;
    health.recordFailure(t0);
    expect(health.quarantinedUntil!.isAfter(firstUntil), isTrue);
    expect(health.quarantineLevel, greaterThan(0));

    health.recordSuccess(90, t0);
    expect(health.quarantinedUntil, isNull);
    expect(health.quarantineLevel, 0);
    expect(health.consecutiveFailures, 0);
    expect(health.isQuarantined(t0), isFalse);
  });

  test('scores order healthy fast paths before slow or jittery ones', () {
    final book = HealthBook();
    book.recordSuccess('FAST', 40, t0);
    book.recordSuccess('SLOW', 180, t0);
    book.recordSuccess('JITTERY', 40, t0);
    book.of('JITTERY')!.jitterMs = 120;

    final fast = book.scoreOf('FAST', t0)!;
    final slow = book.scoreOf('SLOW', t0)!;
    final jittery = book.scoreOf('JITTERY', t0)!;
    expect(fast < slow, isTrue);
    expect(fast < jittery, isTrue);
  });

  test('unknown servers use the raw delay fallback', () {
    final book = HealthBook();
    expect(book.scoreOf('NEW', t0), isNull);
    expect(book.scoreOf('NEW', t0, fallbackDelay: 85), 85);
  });

  test('health round-trips through JSON and prunes removed tags', () {
    final book = HealthBook();
    book.recordSuccess('DE-01', 70, t0);
    book.recordFailure('US-01', t0);
    book.recordFailure('US-01', t0);

    final restored = HealthBook.decode(book.encode());
    expect(restored.length, 2);
    expect(restored.of('DE-01')!.latencyMs, 70);
    expect(restored.isQuarantined('US-01', t0), isTrue);

    final pruned = HealthBook.decode(book.encode(), validTags: {'DE-01'});
    expect(pruned.of('US-01'), isNull);
    expect(pruned.of('DE-01'), isNotNull);
  });

  test('resetFailures keeps latency but clears quarantine', () {
    final book = HealthBook();
    book.recordSuccess('NL-01', 55, t0);
    book.recordFailure('NL-01', t0);
    book.recordFailure('NL-01', t0);
    expect(book.isQuarantined('NL-01', t0), isTrue);

    book.resetFailures();
    expect(book.isQuarantined('NL-01', t0), isFalse);
    expect(book.of('NL-01')!.latencyMs, 55);
    expect(book.of('NL-01')!.failures, 0);
  });

  test('throughput reorders nodes that share a latency', () {
    final book = HealthBook();
    book.recordSuccess('slow-but-close', 40, t0);
    book.recordSuccess('fast-but-far', 120, t0);
    book.recordThroughput('slow-but-close', 0.4, t0);
    book.recordThroughput('fast-but-far', 25, t0);

    final slow = book.scoreOf('slow-but-close', t0)!;
    final fast = book.scoreOf('fast-but-far', t0)!;

    expect(fast, lessThan(slow), reason: 'a crawling node must lose the ranking');
    expect(
      book.stabilityOf('fast-but-far', t0),
      greaterThan(book.stabilityOf('slow-but-close', t0)!),
    );
  });

  test('throughput survives a persist round-trip and expires', () {
    final book = HealthBook();
    book.recordThroughput('DE-01', 12.5, t0);

    final restored = HealthBook.decode(book.encode());
    expect(restored.throughputOf('DE-01', t0), closeTo(12.5, 0.01));
    // Older than the trust window: the ranking must not use it.
    expect(
      restored.throughputOf('DE-01', t0.add(const Duration(hours: 1))),
      isNull,
    );

    restored.clearThroughput();
    expect(restored.throughputOf('DE-01', t0), isNull);
  });

  test('expired throughput is ignored by both the score and catalog index', () {
    final book = HealthBook();
    book.recordSuccess('US-01', 80, t0);
    expect(book.hasThroughput(t0), isFalse);
    book.recordThroughput('US-01', 0.1, t0);
    expect(book.hasThroughput(t0), isTrue);
    final later = t0.add(const Duration(hours: 1));
    expect(book.hasThroughput(later), isFalse);
    expect(book.scoreOf('US-01', later), 80);
    book.recordThroughput('US-01', 10, later);
    expect(book.throughputOf('US-01', later), 10);
    book.prune({});
    expect(book.hasThroughput(later), isFalse);
  });

  test('stability labels bucket the 0..1 score', () {
    expect(labelFor(null), HealthLabel.unknown);
    expect(labelFor(0.95), HealthLabel.excellent);
    expect(labelFor(0.7), HealthLabel.good);
    expect(labelFor(0.5), HealthLabel.fair);
    expect(labelFor(0.2), HealthLabel.poor);
  });
}
