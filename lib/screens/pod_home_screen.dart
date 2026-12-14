import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/home_ai_service.dart';
import '../state/shoe_pod_provider.dart';
import '../theme/app_colors.dart';
import '../theme/app_palette.dart';
import '../widgets/activity_rings.dart';
import 'pod_live_screen.dart';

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
    final s = pod.status;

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
            Center(
              child: ActivityRings(
                size: 220,
                rings: [
                  RingSpec(
                    percent: ((s?.stepsSincePowerOn ?? 0) / 6000 * 100).clamp(0, 100).toDouble(),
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
                    Text('${s?.stepsSincePowerOn ?? 0}',
                        style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800)),
                    Text('steps', style: TextStyle(color: p.textSecondary, fontSize: 12)),
                  ],
                ),
              ),
            ),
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
    return pod.isFreezing
        ? 'Irregular walking pattern detected just now.'
        : 'Walking pattern normal -- monitored in real time.';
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
