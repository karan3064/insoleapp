import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/shoe_pod_provider.dart';
import '../theme/app_colors.dart';
import '../theme/app_palette.dart';
import '../widgets/activity_rings.dart';
import '../widgets/freeze_monitor_card.dart';
import '../widgets/gps_path_map.dart';
import '../widgets/metric_card.dart';

/// Live motion view for the Shoe Pod (spec: "Live motion (developer)" --
/// acceleration/rotation, samples per second), parallel to the insole's
/// live pressure heatmap in GatherScreen. Subscribes to IMU notifications
/// only while this screen is open, per ShoePodDriver.startLive/stopLive --
/// the pod's gyro switches off again the moment you leave.
class PodLiveScreen extends StatefulWidget {
  const PodLiveScreen({super.key});

  @override
  State<PodLiveScreen> createState() => _PodLiveScreenState();
}

class _PodLiveScreenState extends State<PodLiveScreen> {
  // steps-over-time samples, to derive a live cadence estimate from the
  // Status characteristic's "steps since power-on" (section 11: cadence
  // during a live session; the daily-total number is a separate concern).
  final List<(DateTime, int)> _stepSamples = [];
  int? _lastStepsSeen;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<ShoePodProvider>().startLive();
    });
  }

  @override
  void dispose() {
    context.read<ShoePodProvider>().stopLive();
    super.dispose();
  }

  void _trackSteps(int? steps) {
    if (steps == null || steps == _lastStepsSeen) return;
    _lastStepsSeen = steps;
    _stepSamples.add((DateTime.now(), steps));
    final cutoff = DateTime.now().subtract(const Duration(seconds: 30));
    _stepSamples.removeWhere((s) => s.$1.isBefore(cutoff));
  }

  /// Steps/min over the last up-to-30s window of live samples. Null until
  /// there are at least two samples spanning a real interval.
  double? _cadenceSpm() {
    if (_stepSamples.length < 2) return null;
    final first = _stepSamples.first;
    final last = _stepSamples.last;
    final seconds = last.$1.difference(first.$1).inMilliseconds / 1000.0;
    if (seconds < 2) return null;
    final steps = last.$2 - first.$2;
    return steps / seconds * 60;
  }

  @override
  Widget build(BuildContext context) {
    final pod = context.watch<ShoePodProvider>();
    final p = context.palette;
    _trackSteps(pod.status?.stepsSincePowerOn);
    final cadence = _cadenceSpm();

    final samples = pod.liveMotion;
    final accelMag = [
      for (final s in samples) math.sqrt(s.ax * s.ax + s.ay * s.ay + s.az * s.az),
    ];
    final latest = samples.isNotEmpty ? samples.last : null;
    final isLive = samples.isNotEmpty;

    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(
        title: const Text('Live motion'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(child: _LiveBadge(isLive: isLive)),
          ),
        ],
      ),
      body: !pod.isConnected
          ? Center(child: Text('Pod not connected', style: TextStyle(color: p.textSecondary)))
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                Center(
                  child: ActivityRings(
                    size: 220,
                    rings: [
                      RingSpec(
                        percent: cadence != null ? (cadence / 140 * 100).clamp(0, 100) : 0,
                        color: AppColors.primary,
                        trackColor: p.surface2,
                      ),
                      RingSpec(
                        percent: (pod.batteryPercent ?? 0).toDouble(),
                        color: const Color(0xFF3B82F6),
                        trackColor: p.surface2,
                      ),
                    ],
                    center: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('${pod.status?.stepsSincePowerOn ?? 0}',
                            style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w800)),
                        Text('steps since power-on',
                            style: TextStyle(color: p.textSecondary, fontSize: 12)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                if (pod.fallEvents.isNotEmpty) ...[
                  _FallAlertBanner(peakG: pod.fallEvents.last.impactPeakG),
                  const SizedBox(height: 16),
                ],
                FreezeMonitorCard(
                  isFreezing: pod.isFreezing,
                  freezeHistory: pod.freezeIndexHistory,
                  activeMessage: 'Possible freezing-of-gait signal detected (accelerometer)',
                  monitoringMessage: 'AI monitoring active -- analyzing the pod\'s motion signal for freezing-of-gait',
                ),
                if (pod.path.length >= 2) ...[
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Icon(Icons.map_outlined, size: 18, color: p.textSecondary),
                      const SizedBox(width: 6),
                      Text('Walk route (phone GPS)',
                          style: TextStyle(color: p.textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
                      const Spacer(),
                      Text('${pod.totalDistanceKm.toStringAsFixed(2)} km',
                          style: TextStyle(color: p.textTertiary, fontSize: 12)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  GpsPathMap(path: pod.path),
                ],
                const SizedBox(height: 20),
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 1.7,
                  children: [
                    MetricCard(
                      title: 'Cadence',
                      value: cadence != null ? cadence.round().toString() : '—',
                      subtitle: 'steps / min',
                      gradient: AppColors.gradActivity,
                    ),
                    MetricCard(
                      title: 'Battery',
                      value: pod.batteryPercent != null ? '${pod.batteryPercent}%' : '—',
                      subtitle: pod.status?.charging == true ? 'Charging' : 'On battery',
                      gradient: AppColors.gradBody,
                    ),
                    MetricCard(
                      title: 'Sample rate',
                      value: samples.length >= 2 ? '~52' : '—',
                      subtitle: 'Hz',
                      gradient: AppColors.gradMechanics,
                    ),
                    MetricCard(
                      title: 'Saved on pod',
                      value: '${pod.status?.savedRecords ?? 0}',
                      subtitle: 'step records',
                      gradient: AppColors.gradMechanics,
                    ),
                  ],
                ),
                const SizedBox(height: 28),
                Row(
                  children: [
                    Icon(Icons.show_chart, size: 18, color: p.textSecondary),
                    const SizedBox(width: 6),
                    Text('Acceleration magnitude',
                        style: TextStyle(color: p.textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    Text('g', style: TextStyle(color: p.textTertiary, fontSize: 12)),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.fromLTRB(4, 16, 16, 4),
                  decoration: p.card(radius: 20),
                  child: _MagnitudeChart(values: accelMag),
                ),
                if (latest != null) ...[
                  const SizedBox(height: 24),
                  Text('Live axes', style: TextStyle(color: p.textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: p.card(radius: 20),
                    child: Column(
                      children: [
                        _AxisBar(label: 'Accel X', value: latest.ax, max: 2, color: const Color(0xFFF87171), unit: 'g'),
                        const SizedBox(height: 14),
                        _AxisBar(label: 'Accel Y', value: latest.ay, max: 2, color: const Color(0xFF34D399), unit: 'g'),
                        const SizedBox(height: 14),
                        _AxisBar(label: 'Accel Z', value: latest.az, max: 2, color: const Color(0xFF60A5FA), unit: 'g'),
                        const Divider(height: 32),
                        _AxisBar(label: 'Gyro X', value: latest.gx, max: 250, color: const Color(0xFFF87171), unit: '°/s'),
                        const SizedBox(height: 14),
                        _AxisBar(label: 'Gyro Y', value: latest.gy, max: 250, color: const Color(0xFF34D399), unit: '°/s'),
                        const SizedBox(height: 14),
                        _AxisBar(label: 'Gyro Z', value: latest.gz, max: 250, color: const Color(0xFF60A5FA), unit: '°/s'),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                Text(
                  'Cadence here is a live estimate from the pod\'s own step counter, not yet the '
                  'stride-level gait algorithm (stance/swing, stride length) -- that\'s still to build. '
                  'Freezing-of-gait detection runs on the pod\'s accelerometer signal using the same method '
                  'as the insole\'s, but its thresholds are uncalibrated for this hardware -- treat any flag '
                  'as an estimate, not a diagnosis.',
                  style: TextStyle(color: p.textTertiary, fontSize: 12),
                ),
              ],
            ),
    );
  }
}

/// Shown for the most recent possible fall this session (see
/// `FallDetector`) -- family contacts are already notified separately via
/// `GeofenceService.recordFallEvent`; this is just the on-screen
/// acknowledgement, worded the same "estimate, not a diagnosis" way as
/// every other detector in this app.
class _FallAlertBanner extends StatelessWidget {
  final double peakG;
  const _FallAlertBanner({required this.peakG});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.error.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.error),
      ),
      child: Row(
        children: [
          const Icon(Icons.warning_amber_rounded, color: AppColors.error, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Possible fall detected (impact ${peakG.toStringAsFixed(1)}g) -- family contacts notified. '
              'This is an estimate, not a diagnosis.',
              style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.error),
            ),
          ),
        ],
      ),
    );
  }
}

class _LiveBadge extends StatelessWidget {
  final bool isLive;
  const _LiveBadge({required this.isLive});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isLive ? AppColors.primary.withValues(alpha: 0.15) : p.surface2,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8, height: 8,
            decoration: BoxDecoration(
              color: isLive ? AppColors.primary : p.textTertiary,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            isLive ? 'LIVE' : 'IDLE',
            style: TextStyle(
              color: isLive ? AppColors.primary : p.textTertiary,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _AxisBar extends StatelessWidget {
  final String label;
  final double value;
  final double max;
  final Color color;
  final String unit;

  const _AxisBar({
    required this.label,
    required this.value,
    required this.max,
    required this.color,
    required this.unit,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fraction = ((value.abs() / max).clamp(0.0, 1.0));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                const SizedBox(width: 8),
                Text(label, style: TextStyle(color: p.textSecondary, fontSize: 13)),
              ],
            ),
            Text('${value.toStringAsFixed(2)} $unit',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: fraction),
            duration: const Duration(milliseconds: 200),
            builder: (context, t, _) => LinearProgressIndicator(
              value: t,
              minHeight: 6,
              backgroundColor: p.surface2,
              valueColor: AlwaysStoppedAnimation(color),
            ),
          ),
        ),
      ],
    );
  }
}

class _MagnitudeChart extends StatelessWidget {
  final List<double> values;
  const _MagnitudeChart({required this.values});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (values.isEmpty) {
      return SizedBox(
        height: 160,
        child: Center(child: Text('No data yet', style: TextStyle(color: p.textTertiary))),
      );
    }
    final spots = [for (var i = 0; i < values.length; i++) FlSpot(i.toDouble(), values[i])];
    final maxY = (values.reduce(math.max) * 1.2).clamp(1.0, double.infinity);
    return SizedBox(
      height: 160,
      child: LineChart(
        LineChartData(
          minX: 0,
          maxX: (values.length - 1).toDouble().clamp(1, double.infinity),
          minY: 0,
          maxY: maxY,
          titlesData: const FlTitlesData(show: false),
          gridData: const FlGridData(show: false),
          borderData: FlBorderData(show: false),
          lineTouchData: const LineTouchData(enabled: false),
          lineBarsData: [
            LineChartBarData(
              spots: spots,
              isCurved: true,
              curveSmoothness: 0.25,
              gradient: const LinearGradient(colors: [Color(0xFF14B8A6), Color(0xFF2DD4BF)]),
              barWidth: 3,
              dotData: const FlDotData(show: false),
              belowBarData: BarAreaData(
                show: true,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [AppColors.primary.withValues(alpha: 0.28), AppColors.primary.withValues(alpha: 0.0)],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
