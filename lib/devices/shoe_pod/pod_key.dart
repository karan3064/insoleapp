// NurvoSync Shoe Pod - claim secret ("pod key") and the ownership check answer.
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'pod_protocol.dart';

class PodKey {
  PodKey(this.serialHex, this.secret);

  /// 16 hex digits, e.g. "3F2A91C07B44E810" (shown to users as NSP-3F2A91C07B44E810).
  final String serialHex;

  /// 16-byte claim secret. Keep it in flutter_secure_storage (Keychain / Keystore), never in plain prefs.
  final Uint8List secret;

  static final _qr = RegExp(r'^NSP1:([0-9A-Fa-f]{16}):([0-9A-Fa-f]{32})$');

  /// Parses the QR text printed on the box and inside the pod case: "NSP1:<serial>:<secret>".
  static PodKey? parseQr(String text) {
    final m = _qr.firstMatch(text.trim());
    if (m == null) return null;
    return PodKey(m.group(1)!.toUpperCase(), hexBytes(m.group(2)!));
  }

  /// Development pods (never provisioned) use an all-zero secret.
  factory PodKey.development(String serialHex) => PodKey(serialHex, Uint8List(16));

  String get qrText => 'NSP1:$serialHex:${hexUpper(secret)}';

  /// Answer to write to the Auth characteristic:
  /// first 16 bytes of HMAC-SHA256(secret, "NSPA" + serial + nonce).
  static Uint8List authTag(List<int> secret, List<int> serial, List<int> nonce) {
    final mac = Hmac(sha256, secret).convert([...ascii.encode('NSPA'), ...serial, ...nonce]);
    return Uint8List.fromList(mac.bytes.sublist(0, 16));
  }
}
