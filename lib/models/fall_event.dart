/// One detected possible fall, from [FallDetector].
class FallEvent {
  /// Elapsed session time (ms, pod uptime) when the free-fall phase began.
  final int startMs;

  /// Peak acceleration magnitude (g) seen during the impact phase.
  final double impactPeakG;

  const FallEvent({required this.startMs, required this.impactPeakG});

  Map<String, dynamic> toJson() => {
        'startMs': startMs,
        'impactPeakG': impactPeakG,
      };
}
