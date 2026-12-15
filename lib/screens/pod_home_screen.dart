import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/health_calc.dart';
import '../services/home_ai_service.dart';
import '../services/pod_record_store.dart';
import '../state/auth_provider.dart';
import '../state/shoe_pod_provider.dart';
import '../theme/app_colors.dart';
import '../theme/app_palette.dart';
import '../widgets/activity_rings.dart';
import 'pod_live_screen.dart';

/// Average walking stride length, used only to turn a step count into a
/// rough distance estimate (for the calories figure, which the app's own
/// HealthCalc.calculateCalories takes as distance x weight). Not a
/// measurement -- the actual per-user stride varies; this is the same kind
/// of industry-standard default most step-counting apps use when they have
/// no direct distance sensor.
const _averageStrideMeters = 0.74;

/// The Shoe Pod's main screen -- same role as HomeScreen plays for the
/// insole: where you land right after connecting (mirrors the insole's
/// connect -> GatherScreen flow), built to show what the device actually
/// does, not raw sensor numbers. Those still exist (accelerometer/gyro/
/// freeze-index), just one tap away via "Sensor details", not the headline.
class PodHomeScreen extends StatelessWidget {
  const PodHomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final pod = context.watch<ShoePodProvider>();
    final p = context.palette;

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('NurvoSync Shoe Pod',
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
                _ConnectionChip(connected: pod.isConnected, battery: pod.batteryPercent),
              ],
            ),
            const SizedBox(height: 16),
            _PodAiCoachCard(pod: pod),
            const SizedBox(height: 16),
            _TodaysActivityCard(pod: pod),
            const SizedBox(height: 16),
            _WeeklyStepsChart(),
            const SizedBox(height: 28),
            const Text('What this pod does', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 1.15,
              children: [
                _CapabilityCard(
                  icon: Icons.directions_walk,
                  title: 'Step tracking',
                  description: 'Counts steps on its own, with no phone nearby, for weeks at a time.',
                  gradient: AppColors.gradActivity,
                ),
                _CapabilityCard(
                  icon: Icons.sync,
                  title: 'Auto sync',
                  description: 'Syncs everything the moment it\'s back in Bluetooth range.',
                  gradient: AppColors.gradMechanics,
                ),
                _CapabilityCard(
                  icon: Icons.monitor_heart_outlined,
                  title: 'Gait monitoring',
                  description: _gaitStatusText(pod),
                  gradient: AppColors.gradBody,
                ),
                _CapabilityCard(
                  icon: Icons.battery_charging_full,
                  title: 'Battery',
                  description: pod.batteryPercent != null
                      ? '${pod.batteryPercent}% -- weeks of life between charges.'
                      : 'Weeks of life between charges.',
                  gradient: AppColors.gradActivity,
                ),
                _CapabilityCard(
                  icon: Icons.sos_rounded,
                  title: 'Fall detection & SOS',
                  description: pod.fallEvents.isNotEmpty
                      ? 'Possible fall detected -- family contacts notified.'
                      : 'Watches for a fall while Live Motion is open; always-on detection is coming in firmware v1.3.',
                  gradient: AppColors.gradBody,
                ),
                _CapabilityCard(
                  icon: Icons.map_outlined,
                  title: 'Route tracking',
                  description: pod.path.length >= 2
                      ? '${pod.totalDistanceKm.toStringAsFixed(2)} km mapped this walk.'
                      : 'Maps your walk using the phone\'s GPS.',
                  gradient: AppColors.gradMechanics,
                ),
              ],
            ),
            const SizedBox(height: 28),
            const Text('Built for footwear', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: p.card(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const [
                  _BulletLine('6-axis motion sensing (accelerometer + gyroscope) in a clip small enough to not be felt while worn.'),
                  SizedBox(height: 10),
                  _BulletLine('Pairs with the NurvoSync Insole for a complete picture: pressure, balance and motion together.'),
                  SizedBox(height: 10),
                  _BulletLine('Detects irregular walking patterns in real time, not just after the fact.'),
                  SizedBox(height: 10),
                  _BulletLine('One app, every NurvoSync device -- add a pod, a new insole, or a future wearable without a new app.'),
                ],
              ),
            ),
            const SizedBox(height: 24),
            Center(
              child: OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const PodLiveScreen()),
                ),
                icon: const Icon(Icons.science_outlined, size: 18),
                label: const Text('Sensor details (accelerometer, gyroscope, freeze-index)'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _gaitStatusText(ShoePodProvider pod) {
    if (!pod.isConnected) return 'Not connected.';
    if (pod.isFreezing) return 'Irregular walking pattern detected just now.';
    return pod.liveMotionOn
        ? 'Walking pattern normal -- monitored in real time.'
        : 'Monitored while Live Motion is open.';
  }
}

class _ConnectionChip extends StatelessWidget {
  final bool connected;
  final int? battery;
  const _ConnectionChip({required this.connected, required this.battery});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = connected ? AppColors.primary : p.textTertiary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(connected ? Icons.bluetooth_connected : Icons.bluetooth_disabled, size: 14, color: color),
          const SizedBox(width: 6),
          Text(
            connected ? (battery != null ? '$battery%' : 'Connected') : 'Disconnected',
            style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

class _CapabilityCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final Gradient gradient;

  const _CapabilityCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.gradient,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(gradient: gradient, borderRadius: BorderRadius.circular(20)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: Colors.white, size: 26),
          const SizedBox(height: 10),
          Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 4),
          Expanded(
            child: Text(
              description,
              style: TextStyle(color: Colors.white.withValues(alpha: 0.9), fontSize: 11.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _BulletLine extends StatelessWidget {
  final String text;
  const _BulletLine(this.text);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Container(width: 6, height: 6, decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle)),
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: TextStyle(color: p.text, fontSize: 13.5, height: 1.4))),
      ],
    );
  }
}

/// Impakto/Samsung-Health-style "Today's Activity" hero card: a big step
/// count against a goal, then calorie/distance/level stat rows with
/// progress bars -- plain numbers people recognize from any fitness app,
/// instead of a technical readout.
class _TodaysActivityCard extends StatelessWidget {
  final ShoePodProvider pod;
  static const _stepGoal = 6000;

  const _TodaysActivityCard({required this.pod});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final auth = context.watch<AuthProvider>();
    final steps = pod.status?.stepsSincePowerOn ?? 0;
    final percent = (steps / _stepGoal * 100).clamp(0, 100).toDouble();

    // Distance/calories are estimated from steps (see _averageStrideMeters)
    // since the pod itself doesn't measure distance -- the same honesty
    // standard as the rest of the app's "estimate" labels.
    final distanceKm = steps * _averageStrideMeters / 1000;
    final calories = HealthCalc.calculateCalories(distanceKm, auth.profile.weightKg);

    final String level;
    if (steps == 0) {
      level = 'Inactive';
    } else if (percent < 30) {
      level = 'Low';
    } else if (percent < 80) {
      level = 'Good';
    } else {
      level = 'Great';
    }

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: p.card(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('Today\'s Activity', style: TextStyle(color: p.text, fontSize: 15, fontWeight: FontWeight.w700)),
              const Spacer(),
              Text('${percent.round()}% of $_stepGoal goal',
                  style: TextStyle(color: p.textSecondary, fontSize: 12)),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              ActivityRings(
                size: 110,
                strokeWidth: 10,
                rings: [RingSpec(percent: percent, color: AppColors.primary, trackColor: p.surface2)],
                center: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('$steps', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                    Text('steps', style: TextStyle(color: p.textSecondary, fontSize: 10)),
                  ],
                ),
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  children: [
                    _StatRow(
                      icon: Icons.local_fire_department,
                      color: AppColors.warning,
                      label: 'Calories',
                      value: '$calories kcal',
                      percent: (calories / 500 * 100).clamp(0, 100).toDouble(),
                    ),
                    const SizedBox(height: 10),
                    _StatRow(
                      icon: Icons.directions_walk,
                      color: const Color(0xFF3B82F6),
                      label: 'Distance',
                      value: '${distanceKm.toStringAsFixed(2)} km',
                      percent: (distanceKm / 5 * 100).clamp(0, 100).toDouble(),
                    ),
                    const SizedBox(height: 10),
                    _StatRow(
                      icon: Icons.bolt,
                      color: AppColors.success,
                      label: 'Level',
                      value: level,
                      percent: percent,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatRow extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String value;
  final double percent;

  const _StatRow({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
    required this.percent,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 6),
        SizedBox(
          width: 56,
          child: Text(label, style: TextStyle(color: p.textSecondary, fontSize: 11)),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: (percent / 100).clamp(0, 1),
              minHeight: 6,
              backgroundColor: p.surface2,
              valueColor: AlwaysStoppedAnimation(color),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(value, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
      ],
    );
  }
}

/// 7-day steps trend from synced pod history. Shows a clear "not enough
/// synced data yet" state rather than a misleadingly empty/flat chart when
/// the pod hasn't been worn/synced across multiple real days yet.
class _WeeklyStepsChart extends StatefulWidget {
  @override
  State<_WeeklyStepsChart> createState() => _WeeklyStepsChartState();
}

class _WeeklyStepsChartState extends State<_WeeklyStepsChart> {
  final _store = PodRecordStore();
  List<MapEntry<DateTime, int>>? _totals;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final totals = await _store.dailyTotals();
    if (mounted) setState(() => _totals = totals);
  }

  @override
  Widget build(BuildContext context) {
    final pod = context.watch<ShoePodProvider>();
    final p = context.palette;
    // A sync (or a step-count change) may have landed new history -- cheap
    // enough to just reload each rebuild given this reads a handful of
    // SharedPreferences entries, not a database query.
    final lastSynced = pod.lastSyncedCount;
    if (_lastSyncedSeen != lastSynced) {
      _lastSyncedSeen = lastSynced;
      _load();
    }

    final totals = _totals;
    final hasData = totals != null && totals.any((e) => e.value > 0);

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: p.card(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('This week', style: TextStyle(color: p.text, fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 14),
          if (totals == null)
            const SizedBox(height: 80, child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
          else if (!hasData)
            SizedBox(
              height: 80,
              child: Center(
                child: Text('Not enough synced data yet -- wear the pod and sync across a few days.',
                    textAlign: TextAlign.center, style: TextStyle(color: p.textTertiary, fontSize: 12)),
              ),
            )
          else
            SizedBox(height: 120, child: _WeeklyBarChart(totals: totals)),
        ],
      ),
    );
  }

  int? _lastSyncedSeen;
}

class _WeeklyBarChart extends StatelessWidget {
  final List<MapEntry<DateTime, int>> totals;
  const _WeeklyBarChart({required this.totals});

  static const _dayLabels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final maxSteps = totals.map((e) => e.value).fold(1, (a, b) => a > b ? a : b);
    return BarChart(
      BarChartData(
        maxY: (maxSteps * 1.2).toDouble(),
        gridData: const FlGridData(show: false),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              getTitlesWidget: (value, meta) {
                final i = value.toInt();
                if (i < 0 || i >= totals.length) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(_dayLabels[totals[i].key.weekday - 1],
                      style: TextStyle(color: p.textTertiary, fontSize: 10)),
                );
              },
            ),
          ),
        ),
        barGroups: [
          for (var i = 0; i < totals.length; i++)
            BarChartGroupData(x: i, barRods: [
              BarChartRodData(
                toY: totals[i].value.toDouble(),
                color: AppColors.primary,
                width: 18,
                borderRadius: BorderRadius.circular(6),
              ),
            ]),
        ],
      ),
    );
  }
}

/// AI Health Coach for the pod, reusing the exact same Cloud Function
/// (`generateHomeInsight`) the insole's home screen greeting uses -- same
/// backend, just fed pod-shaped context instead of insole session data.
class _PodAiCoachCard extends StatefulWidget {
  final ShoePodProvider pod;
  const _PodAiCoachCard({required this.pod});

  @override
  State<_PodAiCoachCard> createState() => _PodAiCoachCardState();
}

class _PodAiCoachCardState extends State<_PodAiCoachCard> {
  String? _insight;
  bool _loading = true;
  int? _lastSteps;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_PodAiCoachCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final steps = widget.pod.status?.stepsSincePowerOn;
    // Re-ask only when the step count has moved meaningfully, not on every
    // BLE notification -- this calls a Cloud Function, not a local value.
    if (steps != null && (_lastSteps == null || (steps - _lastSteps!).abs() >= 200)) {
      _load();
    }
  }

  Future<void> _load() async {
    final s = widget.pod.status;
    _lastSteps = s?.stepsSincePowerOn;
    final aiContext = {
      'device': 'shoe_pod',
      'connected': widget.pod.isConnected,
      if (s != null) 'stepsSincePowerOn': s.stepsSincePowerOn,
      if (widget.pod.batteryPercent != null) 'batteryPercent': widget.pod.batteryPercent,
      'isFreezing': widget.pod.isFreezing,
    };
    final insight = await HomeAiService.generateHomeInsight(aiContext);
    if (!mounted) return;
    setState(() {
      _insight = insight;
      _loading = false;
    });
  }

  String _fallback() {
    final s = widget.pod.status;
    if (!widget.pod.isConnected) return 'Connect your Shoe Pod to get a live read on your activity.';
    if (s == null) return 'Reading your pod\'s activity...';
    return 'You\'ve taken ${s.stepsSincePowerOn} steps since it powered on -- keep it up!';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(gradient: AppColors.gradBody, borderRadius: BorderRadius.circular(20)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.auto_awesome, color: Colors.white, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('AI Health Coach', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
                const SizedBox(height: 6),
                _loading
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : Text(_insight ?? _fallback(), style: const TextStyle(color: Colors.white, fontSize: 14)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
