import 'package:flutter_test/flutter_test.dart';
import 'package:solesync/models/fall_event.dart';
import 'package:solesync/services/fall_detector.dart';

void main() {
  group('FallDetector', () {
    test('a free-fall dip followed by an impact spike fires once', () {
      final d = FallDetector();
      FallEvent? fired;
      d.onFallDetected = (e) => fired = e;

      d.push(0, 1.0); // standing still
      d.push(100, 0.1); // free-fall begins
      d.push(150, 0.1);
      d.push(220, 0.1); // >= minFreeFallMs below threshold
      d.push(260, 1.0); // free-fall ends, now watching for impact
      d.push(320, 3.2); // impact

      expect(fired, isNotNull);
      expect(d.events.length, 1);
      expect(fired!.startMs, 100);
      expect(fired!.impactPeakG, 3.2);
    });

    test('normal walking (oscillating around 1g, never near 0) never fires', () {
      final d = FallDetector();
      var firedCount = 0;
      d.onFallDetected = (_) => firedCount++;

      for (var t = 0; t < 5000; t += 20) {
        final g = 1.0 + 0.3 * (t % 500 < 250 ? 1 : -1);
        d.push(t, g);
      }

      expect(firedCount, 0);
    });

    test('a brief dip shorter than minFreeFallMs is not treated as free-fall', () {
      final d = FallDetector();
      var firedCount = 0;
      d.onFallDetected = (_) => firedCount++;

      d.push(0, 1.0);
      d.push(50, 0.1); // dip starts
      d.push(100, 1.0); // back to normal after only 50ms, below minFreeFallMs
      d.push(150, 3.2); // even if a spike follows, no free-fall was confirmed

      expect(firedCount, 0);
    });

    test('impact arriving after the impact window is missed, no event fires', () {
      final d = FallDetector();
      var firedCount = 0;
      d.onFallDetected = (_) => firedCount++;

      d.push(0, 1.0);
      d.push(100, 0.1);
      d.push(250, 0.1); // free-fall confirmed (>= minFreeFallMs)
      d.push(300, 1.0); // free-fall ends at t=300
      d.push(300 + FallDetector.impactWindowMs + 100, 3.2); // too late

      expect(firedCount, 0);
    });

    test('cooldown prevents a second event firing right after the first', () {
      final d = FallDetector();
      var firedCount = 0;
      d.onFallDetected = (_) => firedCount++;

      d.push(0, 1.0);
      d.push(100, 0.1);
      d.push(250, 0.1);
      d.push(300, 1.0);
      d.push(350, 3.2); // first fall
      expect(firedCount, 1);

      // A second fall-shaped sequence well within the cooldown window.
      d.push(400, 0.1);
      d.push(550, 0.1);
      d.push(600, 1.0);
      d.push(650, 3.2);
      expect(firedCount, 1);
    });

    test('reset clears pending free-fall state and event history', () {
      final d = FallDetector();
      var firedCount = 0;
      d.onFallDetected = (_) => firedCount++;

      d.push(0, 1.0);
      d.push(100, 0.1);
      d.push(250, 0.1);
      d.reset();
      d.push(300, 1.0);
      d.push(350, 3.2); // no free-fall was confirmed before this, since reset cleared it

      expect(firedCount, 0);
      expect(d.events, isEmpty);
    });
  });
}
