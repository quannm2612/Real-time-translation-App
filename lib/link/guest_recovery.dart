import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'protocol.dart';

/// Only authenticated sessions are saved. Serialize writes so a late refresh
/// cannot overwrite a subsequent stop or a new pairing.
class GuestRecovery {
  static const _storage = FlutterSecureStorage();
  static const _key = 'guestRecoveryV1';
  static const lifetime = Duration(minutes: 15);
  static Future<void> _tail = Future.value();

  static Future<void> _write(String value) {
    final operation = _tail.then((_) => _storage.write(key: _key, value: value));
    _tail = operation.catchError((Object _) {});
    return operation;
  }

  static Future<void> remember(PairingInfo info, {DateTime? now}) =>
      _write(jsonEncode({
        'saved': (now ?? DateTime.now()).millisecondsSinceEpoch,
        'qr': info.toQr(),
      }));

  // Overwrite both the Wi-Fi credentials and the pairing secret in one operation.
  static Future<void> clear() => _write('');

  static Future<PairingInfo?> load({DateTime? now}) async {
    final pending = _tail;
    await pending;
    final raw = await _storage.read(key: _key);
    if (raw == null || raw.isEmpty || !identical(pending, _tail)) return null;
    try {
      final entry = jsonDecode(raw) as Map<String, dynamic>;
      final age = (now ?? DateTime.now()).millisecondsSinceEpoch - (entry['saved'] as int);
      final info = PairingInfo.fromQr(entry['qr'] as String);
      // Điểm phát di động: ghép đôi cố định (5.33), không hết hạn. Điểm phát riêng của app: tên mạng đổi mỗi phiên.
      if (info != null && (info.isTether || (age >= 0 && age < lifetime.inMilliseconds))) {
        return info;
      }
    } catch (_) {
      // Malformed or incompatible records must never be used for a connection.
    }
    await clear();
    return null;
  }
}
