import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:provider/provider.dart';

import '../state/shoe_pod_provider.dart';
import '../theme/app_colors.dart';
import '../theme/app_palette.dart';
import 'pod_live_screen.dart';

/// First real pairing screen for the Shoe Pod (spec sections 5-7), standing
/// in for the full "Add a device" flow (step 2 of the integration order)
/// until the device registry exists. Scans for "NurvoPod*", connects via
/// ShoePodProvider (which owns the driver at the app level so the
/// connection survives navigating away from this screen), and shows live
/// status.
///
/// No QR/keyLookup flow yet: `keyLookup` always returns null, which is fine
/// because ShoePodDriver never calls it for a development pod -- only a
/// provisioned one, which isn't part of this screen yet. Developer mode
/// must be on (see the switch below) to pair an unprovisioned pod.
class AddShoePodScreen extends StatefulWidget {
  const AddShoePodScreen({super.key});

  @override
  State<AddShoePodScreen> createState() => _AddShoePodScreenState();
}

class _AddShoePodScreenState extends State<AddShoePodScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final pod = context.read<ShoePodProvider>();
      if (!pod.isConnected) pod.scan();
    });
  }

  @override
  void dispose() {
    // Stop scanning when leaving, but do NOT touch the pod connection here:
    // it's owned by ShoePodProvider at the app level and must survive
    // navigating away from this screen.
    context.read<ShoePodProvider>().stopScan();
    super.dispose();
  }

  Future<void> _connect(BluetoothDevice device) async {
    final pod = context.read<ShoePodProvider>();
    final ok = await pod.connect(device);
    if (!mounted || ok) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(pod.lastError ?? 'Failed to connect')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pod = context.watch<ShoePodProvider>();
    final p = context.palette;

    return Scaffold(
      appBar: AppBar(title: const Text('Add Shoe Pod')),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Developer mode: allow unprovisioned pods'),
              subtitle: const Text('Needed for a pod with no QR-coded claim secret yet'),
              value: pod.allowDevelopmentPods,
              onChanged: pod.setAllowDevelopmentPods,
            ),
            const SizedBox(height: 8),
            if (pod.lastError != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.error.withValues(alpha: 0.12),
                  border: Border.all(color: AppColors.error),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(pod.lastError!, style: const TextStyle(color: AppColors.error)),
              ),
              const SizedBox(height: 16),
            ],
            if (pod.isConnected)
              Expanded(child: _ConnectedView(pod: pod))
            else ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Nearby pods', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  if (pod.isScanning)
                    const SizedBox(
                      width: 18, height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary),
                    )
                  else
                    TextButton(onPressed: pod.scan, child: const Text('Rescan')),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(
                child: pod.discovered.isEmpty
                    ? Center(
                        child: Text(
                          pod.isScanning ? 'Scanning for NurvoPod...' : 'No pods found',
                          style: TextStyle(color: p.textSecondary),
                        ),
                      )
                    : ListView.separated(
                        itemCount: pod.discovered.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 12),
                        itemBuilder: (context, i) {
                          final r = pod.discovered[i];
                          final name = r.device.platformName.isNotEmpty
                              ? r.device.platformName
                              : r.advertisementData.advName;
                          return Container(
                            padding: const EdgeInsets.all(16),
                            decoration: p.card(radius: 16),
                            child: Row(
                              children: [
                                Container(
                                  width: 48, height: 48,
                                  decoration: BoxDecoration(color: p.btnColor, shape: BoxShape.circle),
                                  child: const Icon(Icons.directions_walk, color: AppColors.primary),
                                ),
                                const SizedBox(width: 16),
                                Expanded(child: Text(name, style: const TextStyle(fontWeight: FontWeight.w700))),
                                OutlinedButton(
                                  onPressed: () => _connect(r.device),
                                  child: const Text('Connect'),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ConnectedView extends StatelessWidget {
  final ShoePodProvider pod;
  const _ConnectedView({required this.pod});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final s = pod.status;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: p.card(radius: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.check_circle, color: AppColors.primary),
                  const SizedBox(width: 8),
                  Text('NSP-${pod.driver?.serialHex ?? "?"} connected',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                ],
              ),
              const SizedBox(height: 16),
              _Row('Battery', pod.batteryPercent != null ? '${pod.batteryPercent}%' : '—'),
              _Row('Clock set', s == null ? '—' : (s.clockSet ? 'Yes' : 'No')),
              _Row('Charging', s == null ? '—' : (s.charging ? 'Yes' : 'No')),
              _Row('Steps since power-on', s == null ? '—' : '${s.stepsSincePowerOn}'),
              _Row('Saved records on pod', s == null ? '—' : '${s.savedRecords}'),
              if (pod.lastSyncedCount != null) _Row('Last sync saved', '${pod.lastSyncedCount} step record(s)'),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: pod.syncNow,
                child: const Text('Sync now'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const PodLiveScreen()),
                ),
                child: const Text('Live motion'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: pod.disconnect,
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.error,
            side: const BorderSide(color: AppColors.error),
          ),
          child: const Text('Disconnect'),
        ),
        const SizedBox(height: 8),
        Text(
          'This is a temporary pairing screen, not the final Devices page.',
          style: TextStyle(color: p.textSecondary, fontSize: 12),
        ),
      ],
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
