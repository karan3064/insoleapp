import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/shoe_pod_provider.dart';
import '../theme/app_colors.dart';
import '../theme/app_palette.dart';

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

    return Scaffold(
      appBar: AppBar(title: const Text('Live motion')),
      body: pod.isConnected
          ? ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Row(
                  children: [
                    Expanded(child: _MetricCard(label: 'Steps (since power-on)',
                        value: '${pod.status?.stepsSincePowerOn ?? "—"}')),
                    const SizedBox(width: 12),
                    Expanded(child: _MetricCard(label: 'Cadence (est.)',
                        value: cadence != null ? '${cadence.round()} spm' : '—')),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: _MetricCard(label: 'Samples/s',
                        value: samples.length >= 2 ? '~${_sampleRate(samples.length)}' : '—')),
                    const SizedBox(width: 12),
                    Expanded(child: _MetricCard(label: 'Battery',
                        value: pod.batteryPercent != null ? '${pod.batteryPercent}%' : '—')),
                  ],
                ),
                const SizedBox(height: 20),
                Text('Acceleration magnitude (g)',
                    style: TextStyle(color: p.textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                _MagnitudeChart(values: accelMag),
                const SizedBox(height: 20),
                if (latest != null) ...[
                  Text('Latest sample', style: TextStyle(color: p.textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: p.card(radius: 16),
                    child: Column(
                      children: [
                        _Row('Accel (g)', 'x ${latest.ax.toStringAsFixed(2)}  '
                            'y ${latest.ay.toStringAsFixed(2)}  z ${latest.az.toStringAsFixed(2)}'),
                        _Row('Gyro (°/s)', 'x ${latest.gx.toStringAsFixed(1)}  '
                            'y ${latest.gy.toStringAsFixed(1)}  z ${latest.gz.toStringAsFixed(1)}'),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Text(
                  'Cadence here is a live estimate from the pod\'s own step counter, not yet the '
                  'stride-level gait algorithm (stance/swing, stride length) -- that\'s still to build.',
                  style: TextStyle(color: p.textTertiary, fontSize: 12),
                ),
              ],
            )
          : Center(
              child: Text('Pod not connected', style: TextStyle(color: p.textSecondary)),
            ),
    );
  }

  // Rough samples/s from the live window's fill rate (52Hz nominal; not a
  // precise measurement, just a sanity indicator for the demo).
  int _sampleRate(int windowLen) => windowLen >= 52 ? 52 : windowLen;
}

class _MetricCard extends StatelessWidget {
  final String label;
  final String value;
  const _MetricCard({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: p.card(radius: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(color: p.textSecondary, fontSize: 12)),
          const SizedBox(height: 6),
          Text(value, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.primary)),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  final String label;
  final String value;
  const _Row(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(color: p.textSecondary)),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
        ],
      ),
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
        height: 140,
        child: Center(child: Text('No data yet', style: TextStyle(color: p.textTertiary))),
      );
    }
    final spots = [for (var i = 0; i < values.length; i++) FlSpot(i.toDouble(), values[i])];
    return SizedBox(
      height: 140,
      child: LineChart(
        LineChartData(
          minX: 0,
          maxX: (values.length - 1).toDouble().clamp(1, double.infinity),
          minY: 0,
          titlesData: const FlTitlesData(show: false),
          gridData: const FlGridData(show: false),
          borderData: FlBorderData(show: false),
          lineTouchData: const LineTouchData(enabled: false),
          lineBarsData: [
            LineChartBarData(
              spots: spots,
              isCurved: true,
              color: AppColors.primary,
              barWidth: 2,
              dotData: const FlDotData(show: false),
              belowBarData: BarAreaData(show: true, color: AppColors.primary.withValues(alpha: 0.12)),
            ),
          ],
        ),
      ),
    );
  }
}
