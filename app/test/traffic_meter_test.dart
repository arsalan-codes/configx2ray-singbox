import 'package:arsalan_confs/src/traffic_meter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t0 = DateTime(2026, 12, 11, 12);

  test('cumulative counters become session totals and a rate', () {
    final meter = TrafficMeter();
    meter.update(downTotal: 1000, upTotal: 100, at: t0);
    expect(meter.sessionBytes, 1100);
    expect(meter.downlinkRate, 0, reason: 'no elapsed time yet');

    meter.update(
      downTotal: 3000,
      upTotal: 300,
      at: t0.add(const Duration(seconds: 1)),
    );

    expect(meter.sessionDown, 3000);
    expect(meter.sessionUp, 300);
    expect(meter.downlinkRate, closeTo(2000, 1));
    expect(meter.uplinkRate, closeTo(200, 1));
  });

  test('an engine counter reset never freezes or rewinds the session', () {
    final meter = TrafficMeter();
    meter.update(downTotal: 5000, upTotal: 500, at: t0);
    meter.update(
      downTotal: 9000,
      upTotal: 900,
      at: t0.add(const Duration(seconds: 1)),
    );
    expect(meter.sessionBytes, 9900);

    // Service reload: counters restart at zero.
    meter.update(
      downTotal: 1000,
      upTotal: 100,
      at: t0.add(const Duration(seconds: 2)),
    );

    expect(meter.sessionBytes, 9900 + 1100);
    expect(meter.sessionBytes, greaterThan(9900));
  });

  test('a rate spike is smoothed instead of jumping', () {
    final meter = TrafficMeter(rateSmoothing: 0.5);
    meter.update(downTotal: 0, upTotal: 0, at: t0);
    meter.update(
      downTotal: 100000,
      upTotal: 0,
      at: t0.add(const Duration(seconds: 1)),
    );
    final first = meter.downlinkRate;
    meter.update(
      downTotal: 100000,
      upTotal: 0,
      at: t0.add(const Duration(seconds: 2)),
    );

    expect(first, greaterThan(0));
    expect(meter.downlinkRate, lessThan(first));
    expect(meter.uplinkRate, 0);
  });

  test('unavailable traffic leaves the previous reading intact', () {
    final meter = TrafficMeter();
    meter.update(downTotal: 2000, upTotal: 200, at: t0);
    meter.update(
      downTotal: 4000,
      upTotal: 400,
      at: t0.add(const Duration(seconds: 1)),
    );
    final rate = meter.downlinkRate;

    expect(
      meter.update(
        downTotal: 0,
        upTotal: 0,
        at: t0.add(const Duration(seconds: 2)),
        available: false,
      ),
      isFalse,
    );
    expect(meter.sessionBytes, 4400);
    expect(meter.downlinkRate, rate);
  });

  test('a counter that resets on every event still yields a live rate', () {
    // Some engine builds report the bytes moved in the last interval instead
    // of a cumulative counter. Showing 0 B/s forever was the visible bug.
    final meter = TrafficMeter(rateSmoothing: 1);
    meter.update(downTotal: 8000, upTotal: 800, at: t0);
    meter.update(
      downTotal: 4000,
      upTotal: 400,
      at: t0.add(const Duration(seconds: 1)),
    );

    expect(meter.downlinkRate, 4000);
    expect(meter.uplinkRate, 400);
    expect(meter.sessionBytes, greaterThanOrEqualTo(8800));
  });

  test('reset clears the session', () {
    final meter = TrafficMeter();
    meter.update(downTotal: 800, upTotal: 80, at: t0);
    meter.reset();

    expect(meter.sessionBytes, 0);
    expect(meter.downlinkRate, 0);
    expect(meter.uplinkRate, 0);
  });
}
