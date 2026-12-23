import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'protocol.dart';
import 'tcp_link.dart';

/// Ghép đôi cố định (5.33), chế độ Điểm phát di động của máy chủ: mã phiên và khóa ghép đôi giữ nguyên giữa các phiên
/// (lưu trong kho bảo mật) → máy khách đã quét mã một lần thì lần sau nối lại thẳng, khỏi quét. Bắt tay hai chiều
/// (tcp_link.dart) nên khóa không đi qua mạng. "Đổi mã ghép đôi" trong Cài đặt tạo khóa mới: máy khách cũ hết nối được.
class HostPairing {
  static const _storage = FlutterSecureStorage();
  static const _key = 'hostPairingV1';

  /// Cổng TCP cố định của máy chủ (chế độ Điểm phát di động) – máy khách nhớ cổng này. Bận thì dùng cổng bất kỳ
  /// (máy khách phải quét lại mã).
  static const int tetherPort = 47320;

  /// Mở cổng cố định. Bận (phiên trước / app khác chưa nhả kịp) thì thử lại vài lần trong ~1 giây: rơi sang cổng khác
  /// là máy khách đã ghép đôi không tìm thấy máy chủ. Trả lỗi cuối cùng nếu vẫn không mở được, null nếu được (5.34).
  static Future<SocketException?> listen(
    TcpHostLink host, {
    int port = tetherPort,
    int tries = 5,
    Duration gap = const Duration(milliseconds: 250),
    bool Function()? cancelled,
  }) async {
    SocketException? last;
    for (var i = 0; i < tries; i++) {
      if (i > 0) await Future<void>.delayed(gap);
      if (cancelled?.call() ?? false) return null;
      try {
        await host.start(port: port);
        return null;
      } on SocketException catch (e) {
        last = e;
      }
    }
    return last;
  }

  /// Máy này đã từng làm máy chủ (có mã ghép đôi). Không tạo mã mới.
  static Future<bool> exists() async => (await _read())?.isNotEmpty ?? false;

  static Future<String?> _read() => _storage.read(key: _key);
  static Future<void> _write(String v) => _storage.write(key: _key, value: v);

  /// (mã, khóa) đã lưu; chưa có thì tạo và lưu.
  static Future<(String, String)> loadOrCreate() async {
    try {
      final raw = await _read();
      if (raw != null && raw.isNotEmpty) {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        final code = m['code'], secret = m['secret'];
        if (code is String && RegExp(r'^[A-Z0-9]{6}$').hasMatch(code) && secret is String &&
            RegExp(r'^[0-9a-f]{16}$').hasMatch(secret)) {
          return (code, secret);
        }
      }
    } catch (_) {}
    return reset();
  }

  /// Tạo mã + khóa mới (máy khách đã ghép đôi phải quét lại mã QR).
  static Future<(String, String)> reset() async {
    final keys = newSessionKeys();
    await _write(jsonEncode({'code': keys.$1, 'secret': keys.$2}));
    return keys;
  }
}
