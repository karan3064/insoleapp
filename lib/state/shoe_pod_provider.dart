import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../devices/shoe_pod/pod_protocol.dart';
import '../devices/shoe_pod/shoe_pod_driver.dart';
import '../models/fog_event.dart';
import '../services/dev_mode_service.dart';
import '../services/freeze_index_detector.dart';
import '../services/pod_record_store.dart';

/// Freeze-index noise floor for the pod's accelerometer-magnitude signal
/// (spec: fog_detection capability, marked "acceleration" for the pod vs.
/// "pressure" for the insole -- same FreezeIndexDetector algorithm, a
/// different raw signal). Units are g^2 (squared acceleration amplitude,
/// via the same Parseval conversion FreezeIndexDetector uses for the
/// insole's pressure units). This is an uncalibrated starting point, not a
/// measured threshold -- like the insole's own noiseFloor/thresholds, it
/// needs tuning against real recorded walking/freezing data from this
/// hardware before being relied on for anything clinical.
const _podFogNoiseFloor = 0.01;

/// Owns the Shoe Pod connection at the app level (mirrors BleProvider for
/// the insole), so it survives navigating between screens instead of living
/// inside one screen's State -- that was the bug behind "it disconnected
/// when I went back and came back": the driver instance was being thrown
/// away with the screen.
class ShoePodProvider extends ChangeNotifier {
  final _devMode = DevModeService();
  final _recordStore = PodRecordStore();

  bool allowDevelopmentPods = false;

  StreamSubscription<List<ScanResult>>? _scanSub;
  List<ScanResult> discovered = [];
  bool isScanning = false;
  String? lastError;

  ShoePodDriver? _driver;
  ShoePodDriver? get driver => _driver;
  bool isConnected = false;
  BluetoothDevice? _lastDevice;

  PodStatus? status;
  int? batteryPercent;
  int? lastSyncedCount;

  static const _liveMotionWindow = 200; // ~4s at 52Hz, enough for a live trace
  final List<PodImuSample> liveMotion = [];
  bool liveMotionOn = false;

  /// Accelerometer-based Freezing-of-Gait detector (see [_podFogNoiseFloor]
  /// above), fed from the live IMU stream while connected -- same algorithm
  /// as the insole's, different raw signal.
  final fogDetector = FreezeIndexDetector(noiseFloor: _podFogNoiseFloor);
  final List<FogEvent> fogEvents = [];
  final List<double> freezeIndexHistory = [];
  static const _freezeHistorySize = 40;
  bool get isFreezing => fogDetector.isFreezing;

  StreamSubscription<PodStatus>? _statusSub;
  StreamSubscription<int>? _batterySub;
  StreamSubscription<PodImuSample>? _imuSub;
  StreamSubscription<BluetoothConnectionState>? _connSub;

  ShoePodProvider() {
    _devMode.getAllowDevelopmentPods().then((v) {
      allowDevelopmentPods = v;
      notifyListeners();
    });
    fogDetector.onEvent = (e) {
      fogEvents.add(e);
      notifyListeners();
    };
    fogDetector.onFreezingChanged = (_) => notifyListeners();
    fogDetector.onSample = (freezeIndex, moving) {
      freezeIndexHistory.add(freezeIndex);
      if (freezeIndexHistory.length > _freezeHistorySize) {
        freezeIndexHistory.removeRange(0, freezeIndexHistory.length - _freezeHistorySize);
      }
      notifyListeners();
    };
  }

  Future<void> setAllowDevelopmentPods(bool value) async {
    await _devMode.setAllowDevelopmentPods(value);
    allowDevelopmentPods = value;
    notifyListeners();
  }

  void scan() {
    if (isScanning) return;
    discovered = [];
    isScanning = true;
    lastError = null;
    notifyListeners();

    _scanSub?.cancel();
    _scanSub = ShoePodDriver.scan().listen(
      (results) {
        discovered = results;
        notifyListeners();
      },
      onDone: () {
        isScanning = false;
        notifyListeners();
      },
      onError: (Object e) {
        lastError = 'Scan error: $e';
        isScanning = false;
        notifyListeners();
      },
    );
  }

  Future<void> stopScan() async {
    await _scanSub?.cancel();
    await FlutterBluePlus.stopScan();
    isScanning = false;
    notifyListeners();
  }

  Future<bool> connect(BluetoothDevice device) async {
    lastError = null;
    notifyListeners();

    final driver = ShoePodDriver(
      device,
      keyLookup: (_) async => null, // not reached for a development pod
      saveRecords: _recordStore.save,
      allowDevelopmentPods: allowDevelopmentPods,
    );

    try {
      final saved = await driver.connect();
      _driver = driver;
      _lastDevice = device;
      isConnected = true;
      lastSyncedCount = saved;
      _wireStreams(driver);
      notifyListeners();
      return true;
    } on PodException catch (e) {
      lastError = e.message;
      notifyListeners();
      return false;
    } catch (e) {
      lastError = 'Could not connect: $e';
      notifyListeners();
      return false;
    }
  }

  /// Reconnects after an unexpected drop, using the same device.
  Future<bool> reconnect() async {
    final device = _lastDevice;
    if (device == null) return false;
    return connect(device);
  }

  void _wireStreams(ShoePodDriver driver) {
    _statusSub?.cancel();
    _statusSub = driver.status.listen((s) {
      status = s;
      notifyListeners();
    });
    _batterySub?.cancel();
    _batterySub = driver.batteryPercent.listen((b) {
      batteryPercent = b;
      notifyListeners();
    });
    _imuSub?.cancel();
    _imuSub = driver.imuSamples.listen((s) {
      liveMotion.add(s);
      if (liveMotion.length > _liveMotionWindow) {
        liveMotion.removeRange(0, liveMotion.length - _liveMotionWindow);
      }
      final magnitude = math.sqrt(s.ax * s.ax + s.ay * s.ay + s.az * s.az);
      fogDetector.push(s.podMs, magnitude);
      notifyListeners();
    });
    _connSub?.cancel();
    _connSub = driver.connection.listen((state) {
      if (state == BluetoothConnectionState.disconnected) {
        isConnected = false;
        status = null;
        batteryPercent = null;
        liveMotion.clear();
        fogDetector.reset();
        freezeIndexHistory.clear();
        notifyListeners();
      }
    });
  }

  Future<int> syncNow() async {
    final d = _driver;
    if (d == null) return 0;
    final n = await d.syncHistory();
    lastSyncedCount = n;
    notifyListeners();
    return n;
  }

  Future<void> startLive() async {
    liveMotionOn = true;
    notifyListeners();
    await _driver?.startLive();
  }

  Future<void> stopLive() async {
    liveMotionOn = false;
    notifyListeners();
    await _driver?.stopLive();
  }

  Future<void> disconnect() async {
    await _driver?.disconnect();
    await _driver?.dispose();
    _statusSub?.cancel();
    _batterySub?.cancel();
    _imuSub?.cancel();
    _connSub?.cancel();
    _driver = null;
    _lastDevice = null;
    isConnected = false;
    status = null;
    batteryPercent = null;
    liveMotion.clear();
    liveMotionOn = false;
    fogDetector.reset();
    freezeIndexHistory.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    _scanSub?.cancel();
    _statusSub?.cancel();
    _batterySub?.cancel();
    _imuSub?.cancel();
    _connSub?.cancel();
    _driver?.dispose();
    super.dispose();
  }
}
