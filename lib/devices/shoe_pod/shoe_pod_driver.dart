// NurvoSync Shoe Pod driver for the Flutter app (flutter_blue_plus 1.x).
//
// Owns everything Bluetooth for one pod. Screens and the HealthStore never touch UUIDs or bytes.
// Order on every connection (spec section 7):
//   connect -> discover -> ownership check -> set clock -> status -> history sync (+ clear) -> battery
// Live motion is switched on only while a screen or a recording needs it.
import 'dart:async';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'pod_key.dart';
import 'pod_protocol.dart';

/// Must store the records durably (SQLite) and complete only once they are saved:
/// the pod deletes its copy right after this returns. De-duplicate on (serial, time, steps).
typedef SavePodRecords = Future<void> Function(String serialHex, List<PodStepRecord> records);

/// Returns the pod's key: from secure storage (scanned QR), or from the backend's
/// getDeviceKey(serial) for the owner's other phones. null = this account has no key for it.
typedef PodKeyLookup = Future<PodKey?> Function(String serialHex);

class ShoePodDriver {
  ShoePodDriver(
    this.device, {
    required this.keyLookup,
    required this.saveRecords,
    this.allowDevelopmentPods = false,
    this.syncEvery = const Duration(minutes: 5),
  });

  final BluetoothDevice device;
  final PodKeyLookup keyLookup;
  final SavePodRecords saveRecords;
  final bool allowDevelopmentPods; // true only in the app's Developer mode
  final Duration syncEvery;

  BluetoothCharacteristic? _imu, _status, _control, _history, _auth, _battery, _event;
  String? _serialHex;
  bool _historyNotifyOn = false;
  bool _syncing = false;
  Timer? _syncTimer;
  StreamSubscription<List<int>>? _imuSub;

  final _statusCtrl = StreamController<PodStatus>.broadcast();
  final _batteryCtrl = StreamController<int>.broadcast();
  final _imuCtrl = StreamController<PodImuSample>.broadcast();
  final _eventCtrl = StreamController<PodEvent>.broadcast();

  /// "3F2A91C07B44E810" once connected and authorised.
  String? get serialHex => _serialHex;
  Stream<BluetoothConnectionState> get connection => device.connectionState;
  Stream<PodStatus> get status => _statusCtrl.stream;
  Stream<int> get batteryPercent => _batteryCtrl.stream;
  Stream<PodImuSample> get imuSamples => _imuCtrl.stream;

  /// Gesture/fall events (firmware v1.3+). Pods on older firmware never have this
  /// characteristic, so [events] simply stays silent for them.
  Stream<PodEvent> get events => _eventCtrl.stream;

  // ---------------------------------------------------------------- scanning (Add-a-device flow)

  /// Nearby pods. While a pod's pairing window is open it advertises "NurvoPod-XXXX"
  /// (last 4 digits of its serial): show that so the user picks the right one.
  static Stream<List<ScanResult>> scan({Duration timeout = const Duration(seconds: 15)}) {
    FlutterBluePlus.startScan(withServices: [Guid(PodUuids.service)], timeout: timeout);
    return FlutterBluePlus.onScanResults.map((list) => list
        .where((r) => r.advertisementData.advName.startsWith(PodUuids.namePrefix))
        .toList());
  }

  // ---------------------------------------------------------------- connection

  /// Connects and runs the full sequence. Throws [PodException] with a message for the user.
  /// [autoConnect] = true for background reconnection of an already-paired pod.
  Future<int> connect({bool autoConnect = false}) async {
    if (autoConnect) {
      await device.connect(autoConnect: true, mtu: null);
      await device.connectionState.firstWhere((s) => s == BluetoothConnectionState.connected);
    } else {
      await device.connect(timeout: const Duration(seconds: 15));
    }
    _historyNotifyOn = false;
    _imuSub = null;

    final services = await device.discoverServices();
    BluetoothCharacteristic? find(String svc, String chr) {
      for (final s in services) {
        if (s.uuid != Guid(svc)) continue;
        for (final c in s.characteristics) {
          if (c.uuid == Guid(chr)) return c;
        }
      }
      return null;
    }

    _imu = find(PodUuids.service, PodUuids.imu);
    _status = find(PodUuids.service, PodUuids.status);
    _control = find(PodUuids.service, PodUuids.control);
    _history = find(PodUuids.service, PodUuids.history);
    _auth = find(PodUuids.service, PodUuids.auth);
    _battery = find(PodUuids.batteryService, PodUuids.batteryLevel);
    _event = find(PodUuids.service, PodUuids.event); // firmware v1.3+ only; absent on older pods
    if (_auth == null || _control == null || _status == null || _history == null || _imu == null) {
      await device.disconnect();
      throw PodException('This pod needs a firmware update (v1 or newer).');
    }

    await _authenticate();
    await _control!.write(PodCommands.setClock(DateTime.now()), withoutResponse: false);

    final statusSub = _status!.onValueReceived.listen((v) {
      try {
        _statusCtrl.add(PodStatus.parse(v));
      } on PodException catch (_) {}
    });
    device.cancelWhenDisconnected(statusSub);
    await _status!.read(); // also arrives through onValueReceived
    await _status!.setNotifyValue(true);

    if (_event != null) {
      final eventSub = _event!.onValueReceived.listen((v) {
        try {
          _eventCtrl.add(PodEvent.parse(v));
        } on PodException catch (_) {}
      });
      device.cancelWhenDisconnected(eventSub);
      await _event!.setNotifyValue(true);
    }

    var saved = 0;
    try {
      saved = await syncHistory();
    } catch (_) {
      // incomplete or interrupted: nothing was cleared on the pod; the periodic sync retries
    }

    if (_battery != null) {
      final batSub = _battery!.onValueReceived.listen((v) {
        if (v.isNotEmpty) _batteryCtrl.add(v[0]);
      });
      device.cancelWhenDisconnected(batSub);
      await _battery!.read();
      await _battery!.setNotifyValue(true);
    }

    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(syncEvery, (_) => syncHistory().catchError((_) => 0));
    final stateSub = device.connectionState.listen((s) {
      if (s == BluetoothConnectionState.disconnected) {
        _syncTimer?.cancel();
        _historyNotifyOn = false;
        _imuSub = null;
      }
    });
    device.cancelWhenDisconnected(stateSub, delayed: true);
    return saved;
  }

  Future<void> disconnect() async {
    _syncTimer?.cancel();
    await device.disconnect();
  }

  // ---------------------------------------------------------------- ownership check

  Future<void> _authenticate() async {
    PodAuthInfo info;
    try {
      // First encrypted read: the phone pairs here if it hasn't yet (system pairing prompt).
      info = PodAuthInfo.parse(await _auth!.read());
    } catch (_) {
      await device.disconnect();
      throw PodException('This phone is not paired with the pod. Put the pod on its charger '
          '(its light blinks every second) and try again within 2 minutes.');
    }
    _serialHex = info.serialHex;

    PodKey? key;
    if (info.isDevelopmentPod) {
      if (!allowDevelopmentPods) {
        await device.disconnect();
        throw PodException('${info.serialText} is a development pod that was never provisioned.');
      }
      key = PodKey.development(info.serialHex);
    } else {
      key = await keyLookup(info.serialHex);
    }
    if (key == null) {
      await device.disconnect();
      throw PodException('No key for ${info.serialText}. Scan the QR code on its box to add it.');
    }
    if (key.serialHex != info.serialHex) {
      await device.disconnect();
      throw PodException('That QR code belongs to NSP-${key.serialHex}, not ${info.serialText}.');
    }
    try {
      await _auth!.write(PodKey.authTag(key.secret, info.serial, info.nonce), withoutResponse: false);
    } catch (_) {
      await device.disconnect();
      throw PodException('${info.serialText} refused the key: it belongs to another account, '
          'or it was re-provisioned.');
    }
  }

  // ---------------------------------------------------------------- step history

  /// Downloads the saved steps, saves them through [saveRecords], then lets the pod clear them.
  /// Returns the number of step records saved. Safe to interrupt at any point: nothing is
  /// cleared on the pod that has not been saved here first.
  Future<int> syncHistory() async {
    if (_syncing || _history == null || _serialHex == null) return 0;
    _syncing = true;
    final records = <PodStepRecord>[];
    final done = Completer<int>();
    final sub = _history!.onValueReceived.listen((v) {
      try {
        final p = HistoryPacket.parse(v);
        if (p.endCount != null) {
          if (!done.isCompleted) done.complete(p.endCount!);
        } else {
          records.addAll(p.records);
        }
      } on PodException catch (e) {
        if (!done.isCompleted) done.completeError(e);
      }
    });
    try {
      if (!_historyNotifyOn) {
        await _history!.setNotifyValue(true);
        _historyNotifyOn = true;
      }
      await _control!.write(PodCommands.sendHistory, withoutResponse: false);
      final count = await done.future.timeout(const Duration(seconds: 30));
      if (count != records.length) {
        throw PodException('History incomplete (${records.length} of $count): retrying next time.');
      }
      final steps = records.where((r) => !r.isBootMarker).toList();
      await saveRecords(_serialHex!, steps); // durable BEFORE the clear
      await _control!.write(PodCommands.clearHistory(count), withoutResponse: false);
      return steps.length;
    } finally {
      await sub.cancel();
      _syncing = false;
    }
  }

  // ---------------------------------------------------------------- live motion

  /// Switches the pod's gyroscope on and streams 52 Hz samples on [imuSamples].
  Future<void> startLive() async {
    if (_imu == null) return;
    if (_imuSub == null) {
      _imuSub = _imu!.onValueReceived.listen((v) {
        try {
          _imuCtrl.add(PodImuSample.parse(v));
        } on PodException catch (_) {}
      });
      device.cancelWhenDisconnected(_imuSub!);
    }
    await _imu!.setNotifyValue(true);
  }

  /// Always call when the live screen closes or a recording stops: saves the pod's battery.
  Future<void> stopLive() async {
    if (_imu != null && device.isConnected) await _imu!.setNotifyValue(false);
  }

  // ---------------------------------------------------------------- owner commands

  /// Lets the owner pair a second phone or tablet within the next 2 minutes.
  Future<void> openPairingWindow() =>
      _control!.write(PodCommands.openPairing, withoutResponse: false);

  /// "Remove device": the pod forgets every paired phone and disconnects.
  /// Then clear the owner in the backend.
  Future<void> forgetAllPhones() async {
    try {
      await _control!.write(PodCommands.forgetPhones, withoutResponse: false);
    } catch (_) {
      // the pod may disconnect before the write response arrives
    }
  }

  // ------------------------------------------------------- gestures & fall detection (firmware v1.3+)

  /// Tells the pod which foot it's on (only flips the tilt sign used for gesture detection).
  /// No-op on firmware before v1.3 (the pod just ignores the unknown opcode).
  Future<void> setShoeSide({required bool isRightShoe}) =>
      _control!.write(PodCommands.setShoeSide(isRightShoe: isRightShoe), withoutResponse: false);

  /// Forces a manual "flat" calibration now, instead of waiting for the pod's automatic
  /// post-walk stillness check.
  Future<void> calibrateFlat() =>
      _control!.write(PodCommands.calibrateFlat, withoutResponse: false);

  /// Turns gesture controls and/or on-pod fall detection on or off. Both are off by default
  /// on the pod, since unusual foot postures (Parkinson's, dystonia, MS) can look like gestures.
  Future<void> setFeaturesEnabled({required bool gestures, required bool fallDetection}) =>
      _control!.write(
        PodCommands.setFeaturesEnabled(gestures: gestures, fallDetection: fallDetection),
        withoutResponse: false,
      );

  Future<void> dispose() async {
    _syncTimer?.cancel();
    await _statusCtrl.close();
    await _batteryCtrl.close();
    await _imuCtrl.close();
    await _eventCtrl.close();
  }
}
