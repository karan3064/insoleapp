// NurvoSync Shoe Pod - Bluetooth protocol (pure Dart, no Bluetooth package needed, so it is unit-testable).
// Matches pod firmware v1. All multi-byte values are little-endian unless stated.
import 'dart:typed_data';

class PodUuids {
  static const service = '6e400001-7a3b-4c1d-9e2f-4e5552564f00';
  static const imu = '6e400002-7a3b-4c1d-9e2f-4e5552564f00'; // notify, 17 B
  static const status = '6e400003-7a3b-4c1d-9e2f-4e5552564f00'; // read / notify, 9 B
  static const control = '6e400004-7a3b-4c1d-9e2f-4e5552564f00'; // write
  static const history = '6e400005-7a3b-4c1d-9e2f-4e5552564f00'; // notify
  static const auth = '6e400006-7a3b-4c1d-9e2f-4e5552564f00'; // read 18 B / write 16 B
  static const event = '6e400007-7a3b-4c1d-9e2f-4e5552564f00'; // notify, 6 B (firmware v1.3+)
  static const batteryService = '180f';
  static const batteryLevel = '2a19';

  /// Advertised name: "NurvoPod", or "NurvoPod-XXXX" while the pairing window is open.
  static const namePrefix = 'NurvoPod';
}

ByteData _view(List<int> b) => ByteData.sublistView(Uint8List.fromList(b));

String hexUpper(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join().toUpperCase();

Uint8List hexBytes(String h) => Uint8List.fromList(
    [for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)]);

class PodException implements Exception {
  PodException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Status characteristic (9 bytes).
class PodStatus {
  PodStatus(this.vbatMv, this.flags, this.stepsSincePowerOn, this.savedRecords);
  final int vbatMv;
  final int flags;
  final int stepsSincePowerOn; // resets when the pod restarts: not for daily totals
  final int savedRecords;

  bool get charging => flags & 0x01 != 0;
  bool get clockSet => flags & 0x02 != 0;
  bool get clockApproximate => flags & 0x04 != 0;

  static PodStatus parse(List<int> b) {
    if (b.length < 9) throw PodException('Status packet too short (${b.length} B)');
    final d = _view(b);
    return PodStatus(d.getUint16(0, Endian.little), d.getUint8(2), d.getUint32(3, Endian.little),
        d.getUint16(7, Endian.little));
  }
}

/// One IMU notification (17 bytes, 52 Hz while live motion is on).
class PodImuSample {
  PodImuSample(this.podMs, this.ax, this.ay, this.az, this.gx, this.gy, this.gz, this.flags);
  final int podMs; // pod uptime, for ordering and gaps
  final double ax, ay, az; // g
  final double gx, gy, gz; // degrees per second
  final int flags;

  static PodImuSample parse(List<int> b) {
    if (b.length < 17) throw PodException('IMU packet too short (${b.length} B)');
    final d = _view(b);
    double g(int o) => d.getInt16(o, Endian.little) / 1000.0; // mg -> g
    double r(int o) => d.getInt16(o, Endian.little) / 10.0; // 0.1 dps -> dps
    return PodImuSample(
        d.getUint32(0, Endian.little), g(4), g(6), g(8), r(10), r(12), r(14), d.getUint8(16));
  }
}

/// What the session recorder writes to sessions/session_<id>_motion.jsonl (one per line).
class MotionFrame {
  MotionFrame(this.time, this.podMs, this.ax, this.ay, this.az, this.gx, this.gy, this.gz, this.flags);

  /// [msSinceSessionStart] uses the phone clock, the same clock as PressureFrame.time.
  factory MotionFrame.fromSample(PodImuSample s, int msSinceSessionStart) => MotionFrame(
      msSinceSessionStart, s.podMs, s.ax, s.ay, s.az, s.gx, s.gy, s.gz, s.flags);

  final int time;
  final int podMs;
  final double ax, ay, az, gx, gy, gz;
  final int flags;

  Map<String, dynamic> toJson() => {
        'time': time, 'podMs': podMs,
        'ax': ax, 'ay': ay, 'az': az, 'gx': gx, 'gy': gy, 'gz': gz, 'flags': flags,
      };
}

/// One saved 5-minute step record from the pod's history.
class PodStepRecord {
  PodStepRecord(this.time, this.steps, this.flags);
  final int time; // end of the 5-minute interval: Unix seconds if [isUnixTime], else pod uptime
  final int steps;
  final int flags;

  bool get isUnixTime => flags & 0x01 != 0;
  bool get isBootMarker => flags & 0x02 != 0; // 0 steps, skip it
  bool get isApproximate => flags & 0x04 != 0;

  /// null = time unknown (pod restarted with no saved clock): count the steps, label the time "unknown".
  DateTime? get intervalEndUtc =>
      isUnixTime ? DateTime.fromMillisecondsSinceEpoch(time * 1000, isUtc: true) : null;
}

/// A History notification: either records ("A1") or the end marker ("A2" + count).
class HistoryPacket {
  HistoryPacket.records(this.records) : endCount = null;
  HistoryPacket.end(this.endCount) : records = const [];
  final List<PodStepRecord> records;
  final int? endCount;

  static HistoryPacket parse(List<int> b) {
    if (b.isEmpty) throw PodException('Empty history packet');
    final d = _view(b);
    if (b[0] == 0xA2 && b.length >= 3) return HistoryPacket.end(d.getUint16(1, Endian.little));
    if (b[0] != 0xA1) throw PodException('Unknown history packet 0x${b[0].toRadixString(16)}');
    final recs = <PodStepRecord>[];
    for (var o = 1; o + 8 <= b.length; o += 8) {
      recs.add(PodStepRecord(d.getUint32(o, Endian.little), d.getUint16(o + 4, Endian.little), b[o + 6]));
    }
    return HistoryPacket.records(recs);
  }
}

/// Auth characteristic read (18 bytes).
class PodAuthInfo {
  PodAuthInfo(this.version, this.flags, this.serial, this.nonce);
  final int version;
  final int flags;
  final Uint8List serial; // 8 bytes, big-endian
  final Uint8List nonce; // 8 bytes, new for every connection

  bool get isDevelopmentPod => flags & 0x01 != 0; // not provisioned: all-zero secret
  bool get authorised => flags & 0x02 != 0;
  bool get pairingOpen => flags & 0x04 != 0;
  String get serialHex => hexUpper(serial);
  String get serialText => 'NSP-$serialHex';

  static PodAuthInfo parse(List<int> b) {
    if (b.length < 18) throw PodException('Auth packet too short (${b.length} B)');
    return PodAuthInfo(b[0], b[1], Uint8List.fromList(b.sublist(2, 10)),
        Uint8List.fromList(b.sublist(10, 18)));
  }
}

enum PodEventType { toeUp, heelUp, fall }

/// Event characteristic notification (6 bytes, firmware v1.3+): toe-up,
/// heel-up or fall, detected and timed entirely on the pod (interrupt-
/// driven, not polled) -- see the gesture/fall firmware design doc. The
/// pod decides *that* something happened; the app decides what it means
/// (which action, if any) -- no action/mapping data travels over BLE.
class PodEvent {
  PodEvent(this.type, this.flags, this.podMs);
  final PodEventType type;
  final int flags;
  final int podMs; // same clock as PodImuSample.podMs

  bool get isDevelopmentPod => flags & 0x01 != 0;
  bool get notYetCalibrated => flags & 0x02 != 0;

  /// True if this event happened while the phone was out of range and the
  /// pod queued it for delivery on reconnect -- matters most for a fall:
  /// the app should still run the SOS flow even though it's arriving late.
  bool get wasStoredWhileDisconnected => flags & 0x04 != 0;

  static PodEvent parse(List<int> b) {
    if (b.length < 6) throw PodException('Event packet too short (${b.length} B)');
    final d = _view(b);
    final type = switch (b[0]) {
      0x01 => PodEventType.toeUp,
      0x02 => PodEventType.heelUp,
      0x03 => PodEventType.fall,
      _ => throw PodException('Unknown event type 0x${b[0].toRadixString(16)}'),
    };
    return PodEvent(type, b[1], d.getUint32(2, Endian.little));
  }
}

/// Control commands. Always write with response.
class PodCommands {
  static List<int> setClock(DateTime now) {
    final d = ByteData(5)
      ..setUint8(0, 0x01)
      ..setUint32(1, now.toUtc().millisecondsSinceEpoch ~/ 1000, Endian.little);
    return d.buffer.asUint8List();
  }

  static const sendHistory = [0x02];

  /// The pod clears only if it still holds exactly [count] records.
  static List<int> clearHistory(int count) => [0x03, count & 0xFF, (count >> 8) & 0xFF];

  /// The pod forgets every paired phone and disconnects. Send before removing / giving the pod away.
  static const forgetPhones = [0x04];

  /// Opens the pairing window for 2 minutes, to add a second phone.
  static const openPairing = [0x05];

  // --- Firmware v1.3+ (gesture controls, on-pod fall detection) ---

  /// Saves the current tilt as "flat" -- manual fallback; the pod also
  /// calibrates this automatically after 3s of stillness post-walk.
  static const calibrateFlat = [0x06];

  static List<int> setShoeSide({required bool isRightShoe}) => [0x07, isRightShoe ? 1 : 0];

  /// Both off by default until the user opts in, per the firmware's own
  /// false-trigger safety posture (Parkinson's/dystonia foot postures can
  /// otherwise look like a deliberate gesture).
  static List<int> setFeaturesEnabled({required bool gestures, required bool fallDetection}) =>
      [0x08, (gestures ? 0x01 : 0) | (fallDetection ? 0x02 : 0)];
}
