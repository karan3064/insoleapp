import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:provider/provider.dart';

import '../models/insole_device.dart';
import '../state/ble_provider.dart';
import '../state/shoe_pod_provider.dart';
import '../theme/app_colors.dart';
import '../theme/app_palette.dart';
import 'gather_screen.dart';
import 'pod_home_screen.dart';

/// One "Add a device" flow for every NurvoSync device, like Galaxy
/// Wearable's single scan for a watch, ring or band (spec section 2/9):
/// one scan shows both B2U* insoles and NurvoPod* pods together, each
/// connects through its own driver, and you land on one app, not a
/// separate screen per device type.
class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key});

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  bool _navigatedToInsoleSession = false;
  bool _navigatedToPodHome = false;
  String? _connectingPodId;
  late final BleProvider _ble;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ble = context.read<BleProvider>();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<BleProvider>().startScan();
      final pod = context.read<ShoePodProvider>();
      if (!pod.isConnected) pod.scan();
    });
  }

  @override
  void dispose() {
    // Captured in didChangeDependencies -- looking up an inherited widget
    // via context.read() here is unsafe once the element is deactivating.
    _ble.stopScan();
    context.read<ShoePodProvider>().stopScan();
    super.dispose();
  }

  Future<void> _connectInsole(InsoleDevice device) async {
    final ble = context.read<BleProvider>();
    final ok = await ble.connect(device);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ble.lastError ?? 'Failed to connect')),
      );
      return;
    }
    if (ble.connectedDevices.length >= 2 && !_navigatedToInsoleSession) {
      _navigatedToInsoleSession = true;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const GatherScreen()),
      );
    }
  }

  Future<void> _connectPod(BluetoothDevice device) async {
    setState(() => _connectingPodId = device.remoteId.str);
    final pod = context.read<ShoePodProvider>();
    final ok = await pod.connect(device);
    if (!mounted) return;
    setState(() => _connectingPodId = null);

    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(pod.lastError ?? 'Failed to connect')),
      );
      return;
    }
    if (!_navigatedToPodHome) {
      _navigatedToPodHome = true;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const PodHomeScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ble = context.watch<BleProvider>();
    final pod = context.watch<ShoePodProvider>();
    final p = context.palette;
    final scanning = ble.isScanning || pod.isScanning;

    return Scaffold(
      appBar: AppBar(title: const Text('Devices')),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Developer mode: allow unprovisioned pods'),
              subtitle: const Text('Needed for a pod with no QR-coded claim secret yet'),
              value: pod.allowDevelopmentPods,
              onChanged: pod.setAllowDevelopmentPods,
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Nearby devices', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                if (scanning)
                  const SizedBox(
                    width: 18, height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary),
                  )
                else
                  TextButton(
                    onPressed: () {
                      ble.startScan();
                      pod.scan();
                    },
                    child: const Text('Rescan'),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Connect both the left and right insole (${ble.connectedDevices.length}/2 connected)'
              '${pod.isConnected ? "  ·  Pod connected" : ""}',
              style: TextStyle(color: p.textSecondary, fontSize: 13),
            ),
            if (ble.lastError != null || pod.lastError != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.error.withValues(alpha: 0.12),
                  border: Border.all(color: AppColors.error),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(ble.lastError ?? pod.lastError ?? '', style: const TextStyle(color: AppColors.error)),
              ),
            ],
            const SizedBox(height: 16),
            Expanded(
              child: _buildList(ble, pod, p, scanning),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList(BleProvider ble, ShoePodProvider pod, AppPalette p, bool scanning) {
    final items = <Widget>[];

    for (final d in ble.discovered) {
      items.add(_DeviceRow(
        icon: Icons.airline_seat_legroom_normal,
        name: d.name,
        statusLabel: d.connected ? 'Connected' : 'Insole',
        connecting: d.connecting,
        connected: d.connected,
        onConnect: () => _connectInsole(d),
        onDisconnect: () => context.read<BleProvider>().disconnect(d),
      ));
    }

    if (!pod.isConnected) {
      for (final r in pod.discovered) {
        final name = r.device.platformName.isNotEmpty ? r.device.platformName : r.advertisementData.advName;
        items.add(_DeviceRow(
          icon: Icons.directions_walk,
          name: name,
          statusLabel: 'Shoe Pod',
          connecting: _connectingPodId == r.device.remoteId.str,
          connected: false,
          onConnect: () => _connectPod(r.device),
          onDisconnect: null,
        ));
      }
    } else {
      items.add(_PodConnectedRow(pod: pod));
    }

    if (items.isEmpty) {
      return Center(
        child: Text(
          scanning ? 'Scanning for insoles and pods...' : 'No devices found',
          style: TextStyle(color: p.textSecondary),
        ),
      );
    }

    return ListView.separated(
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (context, i) => items[i],
    );
  }
}

class _DeviceRow extends StatelessWidget {
  final IconData icon;
  final String name;
  final String statusLabel;
  final bool connecting;
  final bool connected;
  final VoidCallback onConnect;
  final VoidCallback? onDisconnect;

  const _DeviceRow({
    required this.icon,
    required this.name,
    required this.statusLabel,
    required this.connecting,
    required this.connected,
    required this.onConnect,
    required this.onDisconnect,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: p.card(radius: 16),
      child: Row(
        children: [
          Container(
            width: 48, height: 48,
            decoration: BoxDecoration(color: p.btnColor, shape: BoxShape.circle),
            child: Icon(icon, color: AppColors.primary),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(statusLabel, style: TextStyle(color: p.textSecondary, fontSize: 12)),
              ],
            ),
          ),
          if (connecting)
            const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
          else
            OutlinedButton(
              onPressed: connected ? onDisconnect : onConnect,
              style: OutlinedButton.styleFrom(
                foregroundColor: connected ? AppColors.error : AppColors.primary,
                side: BorderSide(color: connected ? AppColors.error : AppColors.primary),
              ),
              child: Text(connected ? 'Disconnect' : 'Connect'),
            ),
        ],
      ),
    );
  }
}

class _PodConnectedRow extends StatelessWidget {
  final ShoePodProvider pod;
  const _PodConnectedRow({required this.pod});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final s = pod.status;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: p.card(radius: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 48, height: 48,
                decoration: BoxDecoration(color: p.btnColor, shape: BoxShape.circle),
                child: const Icon(Icons.directions_walk, color: AppColors.primary),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('NSP-${pod.driver?.serialHex ?? "?"}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(
                      pod.batteryPercent != null ? 'Connected · ${pod.batteryPercent}%' : 'Connected',
                      style: TextStyle(color: p.textSecondary, fontSize: 12),
                    ),
                  ],
                ),
              ),
              OutlinedButton(
                onPressed: pod.disconnect,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.error,
                  side: const BorderSide(color: AppColors.error),
                ),
                child: const Text('Disconnect'),
              ),
            ],
          ),
          if (s != null) ...[
            const Divider(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Saved records waiting', style: TextStyle(color: p.textSecondary, fontSize: 12)),
                Text('${s.savedRecords}', style: const TextStyle(fontWeight: FontWeight.w600)),
              ],
            ),
            const SizedBox(height: 8),
            OutlinedButton(onPressed: pod.syncNow, child: const Text('Sync now')),
          ],
        ],
      ),
    );
  }
}
