import '../models/fall_event.dart';

/// Real-time fall detector running on the pod's accelerometer magnitude.
///
/// This is the classic two-phase threshold method used across the fall-
/// detection wearable literature (free-fall, then impact): a real fall
/// involves the body briefly in free-fall (near weightlessness, magnitude
/// drops close to 0 g) followed shortly by an impact spike well above 1 g
/// when it hits the ground. Ordinary walking/running never produces a
/// sustained near-0g phase, which is what separates a fall from normal
/// activity here.
///
/// This is a heuristic, not a diagnosis, and not Apple-Watch-grade (no
/// gyroscope orientation change check, no post-impact stillness check, no
/// ML model) -- [freeFallThresholdG]/[impactThresholdG]/timing windows are
/// starting points from the literature and need tuning against real
/// recorded falls (and real recorded false-positive activities: jumping,
/// dropping the pod, a hard footstep) on this hardware before being relied
/// on for anything safety-critical. False negatives (a real fall missed)
/// and false positives (an alert with no fall) are both possible.
class FallDetector {
  /// Below this magnitude (g), the pod is treated as being in free-fall.
  static const freeFallThresholdG = 0.4;

  /// Minimum time the signal must stay below [freeFallThresholdG] to count
  /// as a real free-fall phase, not just a brief dip from a quick motion.
  static const minFreeFallMs = 100;

  /// Above this magnitude (g), shortly after a free-fall phase, counts as
  /// the impact of landing.
  static const impactThresholdG = 2.5;

  /// How long after a free-fall phase ends to still watch for the impact
  /// spike before giving up on that candidate.
  static const impactWindowMs = 2000;

  /// Minimum time between two fired events, so one fall doesn't produce a
  /// burst of alerts from the settling/bounce after impact.
  static const _cooldownMs = 5000;

  int? _freeFallStartMs;
  int? _freeFallEndMs;
  int _lastEventMs = -1 << 30;

  final List<FallEvent> events = [];

  /// Called once per detected fall.
  void Function(FallEvent event)? onFallDetected;

  /// Feed one new accelerometer magnitude sample (g), with [timeMs] the
  /// pod's own elapsed/uptime clock (matches [PodImuSample.podMs]).
  void push(int timeMs, double magnitudeG) {
    if (timeMs - _lastEventMs < _cooldownMs) return;

    if (_freeFallStartMs == null) {
      if (magnitudeG < freeFallThresholdG) {
        _freeFallStartMs = timeMs;
      }
      return;
    }

    if (_freeFallEndMs == null) {
      // Still in (or just exited) the free-fall dip.
      if (magnitudeG < freeFallThresholdG) return;
      final duration = timeMs - _freeFallStartMs!;
      if (duration < minFreeFallMs) {
        _reset();
        return;
      }
      _freeFallEndMs = timeMs;
      return;
    }

    // Watching for the impact spike within the window after free-fall ended.
    if (timeMs - _freeFallEndMs! > impactWindowMs) {
      _reset();
      return;
    }
    if (magnitudeG >= impactThresholdG) {
      final event = FallEvent(startMs: _freeFallStartMs!, impactPeakG: magnitudeG);
      events.add(event);
      _lastEventMs = timeMs;
      onFallDetected?.call(event);
      _reset();
    }
  }

  void _reset() {
    _freeFallStartMs = null;
    _freeFallEndMs = null;
  }

  void reset() {
    _reset();
    _lastEventMs = -1 << 30;
    events.clear();
  }
}
