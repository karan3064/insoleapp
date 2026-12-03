import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../models/insole_device.dart';
import '../../services/insole_frame_parser.dart';

/// Same service/characteristic UUIDs used by the Vue app's
/// `pages/bluetooth/bluetooth.vue`.
final insolePairServiceUuid = Guid('0000ee00-0000-1000-8000-00805f9b34fb');
final insolePairCharacteristicUuid = Guid('0000ee02-0000-1000-8000-00805f9b34fb');

/// Owns the Bluetooth connection(s) to the insole peripherals and the
/// insole wire protocol (scan, connect/disconnect, notify subscription,
/// byte decoding). Nothing outside this class touches the insole's UUIDs
/// or byte format -- callers only see [discovered]/[connectedDevices] and
/// decoded [ParsedFrame]s via [onFrame].
///
/// Lifted out of `BleProvider` with no behaviour change (spec section 14,
/// "move the insole code behind InsolePairDriver with no behaviour
/// change"): every method here is the same code that used to live
/// directly in `BleProvider`, including the one `InsoleFrameParser`
/// instance shared across both peripherals' notifications (left and
/// right insole bytes are fed into the same parser, exactly as before --
/// this looks surprising but is the existing, unchanged behaviour).
class InsolePairDriver {
  InsolePairDriver({this.onFrame, this.onChange});

  /// Called synchronously with every accepted decoded frame (same timing
  /// as the old `_onData`'s call into `_parser.feed`).
  void Function(ParsedFrame frame)? onFrame;

  /// Called after any state change the UI needs to know about (scan
  /// results, connect/disconnect, errors) -- mirrors every
  /// `notifyListeners()` call site in the original `BleProvider` code.
  void Function()? onChange;

  final List<InsoleDevice> discovered = [];
  final List<InsoleDevice> connectedDevices = [];
  bool isScanning = false;
  String? lastError;

  final _parser = InsoleFrameParser();
  StreamSubscription<List<ScanResult>>? _scanSub;
  final Map<String, StreamSubscription<List<int>>> _valueSubs = {};

  void _notify() => onChange?.call();

  Future<bool> ensurePermissions() async {
    final statuses = await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.locationWhenInUse,
    ].request();

    final denied = statuses.entries.where((e) => !(e.value.isGranted || e.value.isLimited));
    if (denied.isNotEmpty) {
      lastError = 'Permission denied: ${denied.map((e) => e.key.toString()).join(', ')}. '
          'Enable these for the app in your phone\'s Settings.';
      return false;
    }
    return true;
  }

  Future<void> startScan() async {
    if (isScanning) return;
    lastError = null;

    try {
      if (!await FlutterBluePlus.isSupported) {
        lastError = 'This device does not support Bluetooth Low Energy.';
        _notify();
        return;
      }

      final adapterState = await FlutterBluePlus.adapterState.first;
      if (adapterState != BluetoothAdapterState.on) {
        lastError = 'Bluetooth is off. Turn it on and try again.';
        _notify();
        return;
      }

      final granted = await ensurePermissions();
      if (!granted) {
        _notify();
        return;
      }

      discovered.clear();
      isScanning = true;
      _notify();

      await FlutterBluePlus.startScan(timeout: const Duration(seconds: 15));

      _scanSub?.cancel();
      _scanSub = FlutterBluePlus.scanResults.listen((results) {
        for (final r in results) {
          final name = r.device.platformName.isNotEmpty
              ? r.device.platformName
              : r.advertisementData.advName;

          if (name.isEmpty || !name.startsWith('B2U')) continue;
          if (discovered.any((d) => d.name == name)) continue;

          discovered.add(InsoleDevice(device: r.device, name: name));
        }
        _notify();
      }, onError: (Object e) {
        lastError = 'Scan error: $e';
        isScanning = false;
        _notify();
      });

      FlutterBluePlus.isScanning.where((s) => s == false).first.then((_) {
        isScanning = false;
        _notify();
      });
    } catch (e) {
      lastError = 'Failed to start scan: $e';
      isScanning = false;
      _notify();
    }
  }

  Future<void> stopScan() async {
    await FlutterBluePlus.stopScan();
    isScanning = false;
    _notify();
  }

  Future<bool> connect(InsoleDevice insole) async {
    insole.connecting = true;
    _notify();

    try {
      await insole.device.connect(timeout: const Duration(seconds: 12));

      final services = await insole.device.discoverServices();
      final service = services.firstWhere(
        (s) => s.uuid == insolePairServiceUuid,
        orElse: () => services.first,
      );
      final characteristic = service.characteristics.firstWhere(
        (c) => c.uuid == insolePairCharacteristicUuid,
        orElse: () => service.characteristics.first,
      );

      await characteristic.setNotifyValue(true);

      _valueSubs[insole.id]?.cancel();
      _valueSubs[insole.id] = characteristic.onValueReceived.listen(_feedBytes);

      insole.connected = true;
      insole.connecting = false;
      if (!connectedDevices.any((d) => d.id == insole.id)) {
        connectedDevices.add(insole);
      }

      _notify();
      return true;
    } catch (e) {
      lastError = 'Failed to connect to ${insole.name}: $e';
      insole.connecting = false;
      insole.connected = false;
      _notify();
      return false;
    }
  }

  Future<void> disconnect(InsoleDevice insole) async {
    await _valueSubs.remove(insole.id)?.cancel();
    try {
      await insole.device.disconnect();
    } catch (_) {
      // already disconnected
    }
    insole.connected = false;
    connectedDevices.removeWhere((d) => d.id == insole.id);
    _notify();
  }

  Future<void> disconnectAll() async {
    for (final d in [...connectedDevices]) {
      await disconnect(d);
    }
  }

  void resetParser() => _parser.reset();

  void _feedBytes(List<int> bytes) {
    final frame = _parser.feed(bytes);
    if (frame != null) onFrame?.call(frame);
  }

  /// Exercises the exact same decode path a live characteristic
  /// notification would (see [connect]), without needing a real BLE
  /// peripheral -- used by the Step 1 replay regression test to prove
  /// this driver decodes identically to the inline code it replaced.
  @visibleForTesting
  void debugFeedBytes(List<int> bytes) => _feedBytes(bytes);

  void dispose() {
    _scanSub?.cancel();
    for (final s in _valueSubs.values) {
      s.cancel();
    }
  }
}
