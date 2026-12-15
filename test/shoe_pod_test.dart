// flutter test test/shoe_pod_test.dart
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:solesync/devices/shoe_pod/pod_key.dart';
import 'package:solesync/devices/shoe_pod/pod_protocol.dart';

void main() {
  test('ownership check matches the firmware test vector', () {
    final tag = PodKey.authTag(hexBytes('00112233445566778899AABBCCDDEEFF'),
        hexBytes('3F2A91C07B44E810'), hexBytes('0102030405060708'));
    expect(hexUpper(tag), '7939E15CAA0E2A0C85EAC3894F9F5E2E');
  });

  test('QR code parses', () {
    final k = PodKey.parseQr('NSP1:3f2a91c07b44e810:00112233445566778899aabbccddeeff')!;
    expect(k.serialHex, '3F2A91C07B44E810');
    expect(hexUpper(k.secret), '00112233445566778899AABBCCDDEEFF');
    expect(PodKey.parseQr('NSP1:123:456'), isNull);
  });

  test('auth info parses', () {
    final b = [1, 0x05, ...hexBytes('3F2A91C07B44E810'), 1, 2, 3, 4, 5, 6, 7, 8];
    final a = PodAuthInfo.parse(b);
    expect(a.serialText, 'NSP-3F2A91C07B44E810');
    expect(a.isDevelopmentPod, isTrue);
    expect(a.pairingOpen, isTrue);
    expect(a.authorised, isFalse);
    expect(hexUpper(a.nonce), '0102030405060708');
  });

  test('status parses', () {
    // 3900 mV, flags charger+clock, 1234 steps, 7 records
    final s = PodStatus.parse([0x3C, 0x0F, 0x03, 0xD2, 0x04, 0, 0, 7, 0]);
    expect(s.vbatMv, 3900);
    expect(s.charging, isTrue);
    expect(s.clockSet, isTrue);
    expect(s.stepsSincePowerOn, 1234);
    expect(s.savedRecords, 7);
  });

  test('IMU sample parses', () {
    final d = ByteData(17)
      ..setUint32(0, 5000, Endian.little)
      ..setInt16(4, 0, Endian.little)
      ..setInt16(6, -500, Endian.little)
      ..setInt16(8, 1000, Endian.little)
      ..setInt16(10, 1234, Endian.little)
      ..setInt16(12, 0, Endian.little)
      ..setInt16(14, -10, Endian.little)
      ..setUint8(16, 2);
    final s = PodImuSample.parse(d.buffer.asUint8List());
    expect(s.podMs, 5000);
    expect(s.ay, -0.5);
    expect(s.az, 1.0);
    expect(s.gx, 123.4);
    expect(s.gz, -1.0);
  });

  test('history packets parse', () {
    final d = ByteData(17)
      ..setUint8(0, 0xA1)
      ..setUint32(1, 1764750000, Endian.little)
      ..setUint16(5, 312, Endian.little)
      ..setUint8(7, 0x01)
      ..setUint32(9, 1764750300, Endian.little)
      ..setUint16(13, 0, Endian.little)
      ..setUint8(15, 0x03);
    final p = HistoryPacket.parse(d.buffer.asUint8List());
    expect(p.records.length, 2);
    expect(p.records[0].steps, 312);
    expect(p.records[0].intervalEndUtc, DateTime.fromMillisecondsSinceEpoch(1764750000000, isUtc: true));
    expect(p.records[1].isBootMarker, isTrue);
    expect(HistoryPacket.parse([0xA2, 0x2C, 0x01]).endCount, 300);
  });

  test('commands encode', () {
    expect(PodCommands.setClock(DateTime.fromMillisecondsSinceEpoch(1764750000000, isUtc: true)),
        [0x01, 0xB0, 0xF2, 0x2F, 0x69]);
    expect(PodCommands.clearHistory(300), [0x03, 0x2C, 0x01]);
  });

  group('v1.3 gesture/fall events', () {
    test('event packets parse each type', () {
      final toeUp = PodEvent.parse([0x01, 0x00, 0x88, 0x13, 0x00, 0x00]);
      expect(toeUp.type, PodEventType.toeUp);
      expect(toeUp.podMs, 5000);
      expect(toeUp.isDevelopmentPod, isFalse);
      expect(toeUp.notYetCalibrated, isFalse);
      expect(toeUp.wasStoredWhileDisconnected, isFalse);

      final heelUp = PodEvent.parse([0x02, 0x06, 0, 0, 0, 0]);
      expect(heelUp.type, PodEventType.heelUp);
      expect(heelUp.notYetCalibrated, isTrue);
      expect(heelUp.wasStoredWhileDisconnected, isTrue);

      final fall = PodEvent.parse([0x03, 0x05, 0, 0, 0, 0]);
      expect(fall.type, PodEventType.fall);
      expect(fall.isDevelopmentPod, isTrue);
      expect(fall.wasStoredWhileDisconnected, isTrue);
    });

    test('an unknown event type throws', () {
      expect(() => PodEvent.parse([0x09, 0, 0, 0, 0, 0]), throwsA(isA<PodException>()));
    });

    test('v1.3 commands encode', () {
      expect(PodCommands.calibrateFlat, [0x06]);
      expect(PodCommands.setShoeSide(isRightShoe: true), [0x07, 1]);
      expect(PodCommands.setShoeSide(isRightShoe: false), [0x07, 0]);
      expect(PodCommands.setFeaturesEnabled(gestures: true, fallDetection: false), [0x08, 0x01]);
      expect(PodCommands.setFeaturesEnabled(gestures: false, fallDetection: true), [0x08, 0x02]);
      expect(PodCommands.setFeaturesEnabled(gestures: true, fallDetection: true), [0x08, 0x03]);
    });
  });
}
