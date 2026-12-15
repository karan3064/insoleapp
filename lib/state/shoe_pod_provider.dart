import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:geolocator/geolocator.dart';

import '../devices/shoe_pod/pod_protocol.dart';
import '../devices/shoe_pod/shoe_pod_driver.dart';
import '../models/fall_event.dart';
import '../models/fog_event.dart';
import '../models/safe_zone.dart';
import '../models/track_point.dart';
import '../services/dev_mode_service.dart';
import '../services/fall_detector.dart';
import '../services/freeze_index_detector.dart';
import '../services/geofence_service.dart';
import '../services/geofence_tracker.dart';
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

  /// Fall detection, from the same live IMU stream -- only runs while the
  /// pod is actively streaming motion (startLive/Live motion screen open),
  /// same as fogDetector. True always-on fall detection (phone not even
  /// open) would need the pod's own firmware to detect and report falls
  /// itself, which it doesn't do yet -- this is the software-only MVP.
  final fallDetector = FallDetector();
  final List<FallEvent> fallEvents = [];
  final _geofenceService = GeofenceService();
  String? _patientUid;
  SafeZone? _safeZone;
  final _geofenceTracker = GeofenceTracker();

  /// Phone-GPS walk tracking while live motion is on (spec section 10:
  /// "Location from the phone" -- the pod itself has no GPS). Same
  /// mechanism as the insole's `BleProvider.path`/`totalDistanceKm`.
  final List<TrackPoint> path = [];
  double totalDistanceKm = 0;
  StreamSubscription<Position>? _positionSub;

  /// Gesture/fall events reported by the pod itself (firmware v1.3+; empty on
  /// older firmware, since the pod never sends them). Both features are off
  /// on the pod until [setFeaturesEnabled] turns them on, matching the pod's
  /// own off-by-default behaviour.
  static const _podEventHistorySize = 20;
  final List<PodEvent> podEvents = [];
  bool gesturesEnabled = false;
  bool fallDetectionEnabled = false;

  StreamSubscription<PodStatus>? _statusSub;
  StreamSubscription<int>? _batterySub;
  StreamSubscription<PodImuSample>? _imuSub;
  StreamSubscription<PodEvent>? _eventSub;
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
    fallDetector.onFallDetected = (e) {
      fallEvents.add(e);
      notifyListeners();
      final uid = _patientUid;
      if (uid == null) return;
      unawaited(_geofenceService
          .recordFallEvent(uid, e)
          .catchError((Object e) => debugPrint('pod recordFallEvent failed: $e')));
    };
  }

  /// Set from outside (SplashScreen/SafetyScreen), same as
  /// `BleProvider.configureSafety` -- the pod doesn't reach into
  /// auth/Firestore itself. Pass [updateZone]: true (with [zone], which
  /// may then be null to clear it) only from call sites that actually
  /// have the zone on hand (SafetyScreen); login/logout just update the
  /// uid and leave whatever zone is already configured untouched.
  void configureSafety({required String? uid, bool updateZone = false, SafeZone? zone}) {
    _patientUid = uid;
    if (updateZone) _safeZone = zone;
    _geofenceTracker.reset();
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
      fallDetector.push(s.podMs, magnitude);
      notifyListeners();
    });
    _eventSub?.cancel();
    _eventSub = driver.events.listen((e) {
      podEvents.add(e);
      if (podEvents.length > _podEventHistorySize) {
        podEvents.removeRange(0, podEvents.length - _podEventHistorySize);
      }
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
        fallDetector.reset();
        _positionSub?.cancel();
        notifyListeners();
      }
    });
  }

  // ------------------------------------------------------- gestures & fall detection (firmware v1.3+)

  /// Turns gesture controls and/or on-pod fall detection on or off on the pod itself. No-op
  /// (but harmless) against firmware before v1.3, which just ignores the unknown opcode.
  Future<void> setFeaturesEnabled({required bool gestures, required bool fallDetection}) async {
    await _driver?.setFeaturesEnabled(gestures: gestures, fallDetection: fallDetection);
    gesturesEnabled = gestures;
    fallDetectionEnabled = fallDetection;
    notifyListeners();
  }

  /// Tells the pod which foot it's on, so it can flip the gesture-tilt sign correctly.
  Future<void> setShoeSide({required bool isRightShoe}) =>
      _driver!.setShoeSide(isRightShoe: isRightShoe);

  /// Forces a manual "flat" calibration now, instead of waiting for the pod's automatic
  /// post-walk stillness check.
  Future<void> calibrateFlat() => _driver!.calibrateFlat();

  Future<void> _startLocationTracking() async {
    final permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      final requested = await Geolocator.requestPermission();
      if (requested == LocationPermission.denied || requested == LocationPermission.deniedForever) {
        return;
      }
    }
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) return;

    await _positionSub?.cancel();
    _positionSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 3),
    ).listen((position) {
      final point = TrackPoint(latitude: position.latitude, longitude: position.longitude);
      if (path.isNotEmpty) {
        final last = path.last;
        totalDistanceKm +=
            Geolocator.distanceBetween(last.latitude, last.longitude, point.latitude, point.longitude) / 1000;
      }
      path.add(point);
      _checkGeofence(point);
      notifyListeners();
    });
  }

  /// Same alert pipe as the insole's safe-zone breach (section 9/10: safety
  /// geofencing "works with whichever device is worn").
  void _checkGeofence(TrackPoint point) {
    final zone = _safeZone;
    final uid = _patientUid;
    if (zone == null || uid == null) return;
    if (!_geofenceTracker.checkBreach(zone, point.latitude, point.longitude)) return;

    final distanceMeters = Geolocator.distanceBetween(zone.latitude, zone.longitude, point.latitude, point.longitude);
    unawaited(_geofenceService
        .recordBreach(uid, latitude: point.latitude, longitude: point.longitude, distanceMeters: distanceMeters)
        .catchError((Object e) => debugPrint('pod geofence recordBreach failed: $e')));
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
    path.clear();
    totalDistanceKm = 0;
    notifyListeners();
    await _driver?.startLive();
    unawaited(_startLocationTracking());
  }

  Future<void> stopLive() async {
    liveMotionOn = false;
    await _positionSub?.cancel();
    notifyListeners();
    await _driver?.stopLive();
  }

  Future<void> disconnect() async {
    await _driver?.disconnect();
    await _driver?.dispose();
    _statusSub?.cancel();
    _batterySub?.cancel();
    _imuSub?.cancel();
    _eventSub?.cancel();
    _connSub?.cancel();
    _positionSub?.cancel();
    _driver = null;
    _lastDevice = null;
    isConnected = false;
    status = null;
    batteryPercent = null;
    liveMotion.clear();
    liveMotionOn = false;
    fogDetector.reset();
    freezeIndexHistory.clear();
    fallDetector.reset();
    notifyListeners();
  }

  @override
  void dispose() {
    _scanSub?.cancel();
    _statusSub?.cancel();
    _batterySub?.cancel();
    _imuSub?.cancel();
    _eventSub?.cancel();
    _connSub?.cancel();
    _positionSub?.cancel();
    _driver?.dispose();
    super.dispose();
  }
}
