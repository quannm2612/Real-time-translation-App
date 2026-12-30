/// Đo điện máy đang dùng (5.40) để biết phần nào tốn pin: mỗi lần kiểm tra pin lấy một mẫu dòng điện, cộng dồn theo tình
/// trạng lúc đó (màn hình tắt / sáng, đang dịch / tạm dừng, nén / không nén). Chỉ ghi vào nhật ký.
library;

class PowerMeter {
  /// Ghi nhật ký mỗi chừng này; test đặt ngắn hơn.
  static int reportEveryMs = 5 * 60 * 1000;

  final Map<String, _Use> _window = {};
  final Map<String, _Use> _total = {};
  int? _lastMs;
  int? _windowMs;

  /// Dòng điện đọc từ Android ra mA. Android quy định đơn vị là µA nhưng nhiều máy Samsung trả mA; dấu cũng mỗi hãng một
  /// kiểu. Điện thoại không bao giờ dùng tới 20.000 mA, và dùng dưới 20 mA thì không phải lúc đang dịch.
  static double? milliamps(Object? raw) {
    if (raw is! num || raw == 0) return null;
    final v = raw.abs().toDouble();
    if (v > 2e7) return null; // Integer.MIN_VALUE = máy không hỗ trợ
    return v >= 20000 ? v / 1000 : v;
  }

  /// Thêm một mẫu ([m] từ NativeBridge.deviceHealth); trả về dòng cần ghi nhật ký (null = chưa tới lúc).
  String? add(Map<Object?, Object?> m, String label, int nowMs) {
    final last = _lastMs;
    _lastMs = nowMs;
    final ma = milliamps(m['current']);
    // Đang sạc: dòng điện là của bộ sạc, không phải máy dùng
    if (ma == null || m['charging'] == true) {
      _window.clear();
      _windowMs = null;
      return null;
    }
    final v = m['volt_mv'];
    final volt = v is num && v > 2500 && v < 5000 ? v / 1000 : 3.85;
    final ms = last == null ? 0 : (nowMs - last).clamp(0, 60000);
    final key = '${m['screen_on'] == true ? 'màn hình sáng' : 'màn hình tắt'}, $label';
    for (final map in [_window, _total]) {
      (map[key] ??= _Use()).add(ma, volt, ms);
    }
    final since = _windowMs ??= nowMs;
    if (nowMs - since < reportEveryMs) return null;
    final line = 'Điện đang dùng: ${_text(_window)} · pin ${m['level'] ?? '?'}%';
    _window.clear();
    _windowMs = nowMs;
    return line;
  }

  /// Tổng kết cả phiên; null = không có số liệu.
  String? summary() => _total.values.every((u) => u.ms < 1000) ? null : 'Điện cả phiên: ${_text(_total)}';

  static String _text(Map<String, _Use> map) {
    final list = map.entries.where((e) => e.value.ms >= 1000).toList()..sort((a, b) => b.value.ms.compareTo(a.value.ms));
    return list.map((e) {
      final u = e.value;
      final t = u.ms >= 60000 ? '${(u.ms / 60000).toStringAsFixed(1)} phút' : '${u.ms ~/ 1000} giây';
      return '${e.key} ~${(u.ma / u.n).round()} mA (${(u.watt / u.n).toStringAsFixed(1)} W, $t)';
    }).join(' | ');
  }
}

class _Use {
  double ma = 0, watt = 0;
  int n = 0, ms = 0;
  void add(double a, double volt, int t) {
    ma += a;
    watt += a * volt / 1000;
    n++;
    ms += t;
  }
}
