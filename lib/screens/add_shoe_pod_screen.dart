import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../devices/shoe_pod/pod_protocol.dart';
import '../devices/shoe_pod/shoe_pod_driver.dart';
import '../services/dev_mode_service.dart';
import '../services/pod_record_store.dart';
import '../theme/app_colors.dart';
import '../theme/app_palette.dart';

/// First real pairing screen for the Shoe Pod (spec sections 5-7), standing
/// in for the full "Add a device" flow (step 2 of the integration order)
/// until the device registry exists. Scans for "NurvoPod*", connects via
/// ShoePodDriver, and shows live status so a real pod can be paired and
/// verified end-to-end today.
///
/// No QR/keyLookup flow yet: `keyLookup` always returns null, which is fine
/// because ShoePodDriver never calls it for a development pod -- only a
/// provisioned one, which isn't part of this screen yet. Developer mode
/// must be on (see Profile > Developer) to pair an unprovisioned pod.
class AddShoePodScreen extends StatefulWidget {
  const AddShoePodScreen({super.key});

  @override
  State<AddShoePodScreen> createState() => _AddShoePodScreenState();
}

class _AddShoePodScreenState extends State<AddShoePodScreen> {
  final _devMode = DevModeService();
  StreamSubscription<List<ScanResult>>? _scanSub;
  List<ScanResult> _results = [];
  bool _scanning = false;
  bool _allowDevelopmentPods = false;
  String? _error;

  ShoePodDriver? _driver;
  BluetoothDevice? _connectingDevice;
  PodStatus? _status;
  int? _batteryPercent;
  int? _lastSynced;

  @override
  void initState() {
    super.initState();
    _devMode.getAllowDevelopmentPods().then((v) {
      if (mounted) setState(() => _allowDevelopmentPods = v);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _scan());
  }

  @override
  void dispose() {
    _scanSub?.cancel();
    FlutterBluePlus.stopScan();
    _driver?.dispose();
    super.dispose();
  }

  void _scan() {
    setState(() {
      _scanning = true;
      _results = [];
      _error = null;
    });
    _scanSub?.cancel();
    _scanSub = ShoePodDriver.scan().listen(
      (results) {
        if (!mounted) return;
        setState(() => _results = results);
      },
      onDone: () {
        if (mounted) setState(() => _scanning = false);
      },
      onError: (Object e) {
        if (mounted) {
          setState(() {
            _error = 'Scan error: $e';
            _scanning = false;
          });
        }
      },
    );
  }

  Future<void> _connect(BluetoothDevice device) async {
    setState(() {
      _connectingDevice = device;
      _error = null;
    });
    final driver = ShoePodDriver(
      device,
      keyLookup: (_) async => null, // not reached for a development pod
      saveRecords: PodRecordStore().save,
      allowDevelopmentPods: _allowDevelopmentPods,
    );

    try {
      final saved = await driver.connect();
      if (!mounted) return;
      setState(() {
        _driver = driver;
        _connectingDevice = null;
        _lastSynced = saved;
      });
      driver.status.listen((s) {
        if (mounted) setState(() => _status = s);
      });
      driver.batteryPercent.listen((b) {
        if (mounted) setState(() => _batteryPercent = b);
      });
    } on PodException catch (e) {
      if (!mounted) return;
      setState(() {
        _connectingDevice = null;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _connectingDevice = null;
        _error = 'Could not connect: $e';
      });
    }
  }

  Future<void> _disconnect() async {
    await _driver?.disconnect();
    await _driver?.dispose();
    if (!mounted) return;
    setState(() {
      _driver = null;
      _status = null;
      _batteryPercent = null;
      _lastSynced = null;
    });
    _scan();
  }

  Future<void> _toggleDevMode(bool value) async {
    await _devMode.setAllowDevelopmentPods(value);
    if (mounted) setState(() => _allowDevelopmentPods = value);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final driver = _driver;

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
              value: _allowDevelopmentPods,
              onChanged: _toggleDevMode,
            ),
            const SizedBox(height: 8),
            if (_error != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.error.withValues(alpha: 0.12),
                  border: Border.all(color: AppColors.error),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(_error!, style: const TextStyle(color: AppColors.error)),
              ),
              const SizedBox(height: 16),
            ],
            if (driver != null)
              Expanded(child: _ConnectedView(driver: driver, status: _status,
                  batteryPercent: _batteryPercent, lastSynced: _lastSynced,
                  onDisconnect: _disconnect))
            else ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Nearby pods', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  if (_scanning)
                    const SizedBox(
                      width: 18, height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary),
                    )
                  else
                    TextButton(onPressed: _scan, child: const Text('Rescan')),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(
                child: _results.isEmpty
                    ? Center(
                        child: Text(
                          _scanning ? 'Scanning for NurvoPod...' : 'No pods found',
                          style: TextStyle(color: p.textSecondary),
                        ),
                      )
                    : ListView.separated(
                        itemCount: _results.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 12),
                        itemBuilder: (context, i) {
                          final r = _results[i];
                          final name = r.device.platformName.isNotEmpty
                              ? r.device.platformName
                              : r.advertisementData.advName;
                          final connecting = _connectingDevice?.remoteId == r.device.remoteId;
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
                                if (connecting)
                                  const SizedBox(
                                    width: 18, height: 18,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                else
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
  final ShoePodDriver driver;
  final PodStatus? status;
  final int? batteryPercent;
  final int? lastSynced;
  final VoidCallback onDisconnect;

  const _ConnectedView({
    required this.driver,
    required this.status,
    required this.batteryPercent,
    required this.lastSynced,
    required this.onDisconnect,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final s = status;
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
                  Text('NSP-${driver.serialHex ?? "?"} connected',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                ],
              ),
              const SizedBox(height: 16),
              _Row('Battery', batteryPercent != null ? '$batteryPercent%' : '—'),
              _Row('Clock set', s == null ? '—' : (s.clockSet ? 'Yes' : 'No')),
              _Row('Charging', s == null ? '—' : (s.charging ? 'Yes' : 'No')),
              _Row('Steps since power-on', s == null ? '—' : '${s.stepsSincePowerOn}'),
              _Row('Saved records on pod', s == null ? '—' : '${s.savedRecords}'),
              if (lastSynced != null) _Row('Last sync saved', '$lastSynced step record(s)'),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => driver.syncHistory(),
                child: const Text('Sync now'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton(
                onPressed: onDisconnect,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.error,
                  side: const BorderSide(color: AppColors.error),
                ),
                child: const Text('Disconnect'),
              ),
            ),
          ],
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
