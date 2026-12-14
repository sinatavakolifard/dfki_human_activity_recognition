import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:har_app/services/sensor_service.dart';

void main() {
  test('34 Hz gives exactly 34 ticks per second over a long run', () {
    fakeAsync((async) {
      var ticks = 0;
      final ticker = FixedRateTicker(
        hz: 34,
        onTick: () => ticks++,
        elapsed: () => async.elapsed,
      )..start();

      async.elapse(const Duration(minutes: 10));
      ticker.stop();

      // Timer.periodic(29411 µs) runs every 29 ms on the VM: 20 689 ticks.
      expect(ticks, 34 * 600);
    });
  });

  test('every tick lands within 1 ms after its grid point', () {
    fakeAsync((async) {
      final lateUs = <int>[];
      var n = 0;
      late FixedRateTicker ticker;
      ticker = FixedRateTicker(
        hz: 34,
        onTick: () {
          n++;
          final dueUs = (n * 1e6 / 34).round();
          lateUs.add(async.elapsed.inMicroseconds - dueUs);
        },
        elapsed: () => async.elapsed,
      )..start();

      async.elapse(const Duration(seconds: 30));
      ticker.stop();

      expect(lateUs, everyElement(inInclusiveRange(0, 1000)));
    });
  });

  test('a stall skips the missed ticks instead of bursting', () {
    fakeAsync((async) {
      final firedAtMs = <int>[];
      var lag = Duration.zero;
      final ticker = FixedRateTicker(
        hz: 34,
        onTick: () {
          firedAtMs.add((async.elapsed + lag).inMilliseconds);
          // Simulate the isolate being blocked for 200 ms on tick 10.
          if (firedAtMs.length == 10) lag += const Duration(milliseconds: 200);
        },
        elapsed: () => async.elapsed + lag,
      )..start();

      async.elapse(const Duration(seconds: 2));
      ticker.stop();

      final gaps = [
        for (var i = 1; i < firedAtMs.length; i++)
          firedAtMs[i] - firedAtMs[i - 1],
      ];
      // One long gap for the stall, no near-zero gaps from catching up.
      expect(gaps.where((g) => g > 200), hasLength(1));
      expect(gaps.where((g) => g < 20), isEmpty);
      // Back on the grid afterwards: 2.2 s of clock time minus ~7 skipped.
      expect(firedAtMs.length, inInclusiveRange(34 * 2.2 - 8, 34 * 2.2 - 5));
    });
  });

  test('stop() cancels pending ticks, also from inside onTick', () {
    fakeAsync((async) {
      var ticks = 0;
      late FixedRateTicker ticker;
      ticker = FixedRateTicker(
        hz: 34,
        onTick: () {
          if (++ticks == 3) ticker.stop();
        },
        elapsed: () => async.elapsed,
      )..start();

      async.elapse(const Duration(seconds: 1));
      expect(ticks, 3);
      expect(ticker.isRunning, isFalse);
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('real timers: rate stays at 34 Hz, not 34.5', () async {
    var ticks = 0;
    final ticker = FixedRateTicker(hz: 34, onTick: () => ticks++)..start();
    await Future<void>.delayed(const Duration(seconds: 3));
    ticker.stop();
    // Old behaviour gave 103 here; allow one tick of timing slack below.
    expect(ticks, inInclusiveRange(101, 102));
  });
}
