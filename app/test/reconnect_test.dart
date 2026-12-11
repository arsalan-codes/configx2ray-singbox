import 'package:arsalan_confs/src/reconnect.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('backoff grows and then gives up', () {
    const policy = ReconnectPolicy();
    expect(policy.delayFor(0), const Duration(seconds: 2));
    expect(policy.delayFor(1), const Duration(seconds: 4));
    expect(policy.delayFor(2), const Duration(seconds: 8));
    expect(policy.delayFor(3), const Duration(seconds: 16));
    expect(policy.delayFor(4), const Duration(seconds: 30));
    expect(policy.delayFor(5), isNull);
    expect(policy.maxAttempts, 5);
  });

  test('negative attempts are rejected instead of wrapping', () {
    const policy = ReconnectPolicy();
    expect(policy.delayFor(-1), isNull);
  });

  test('a custom policy is respected', () {
    const policy = ReconnectPolicy(
      delays: [Duration(seconds: 1), Duration(seconds: 3)],
    );
    expect(policy.delayFor(0), const Duration(seconds: 1));
    expect(policy.delayFor(1), const Duration(seconds: 3));
    expect(policy.delayFor(2), isNull);
  });
}
