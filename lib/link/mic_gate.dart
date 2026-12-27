/// Chỉ dịch tiếng từ micro tai nghe (5.42).
///
/// Máy thật 25–26/12: lúc mới mở, tai nghe chưa nối xong mà app đã nghe bằng micro của máy (đang nằm trong túi), nên
/// dịch ra câu linh tinh; có lúc micro nhảy qua lại giữa tai nghe và máy suốt 7 phút. Giờ: tai nghe phải thu ổn định
/// [steadyMs] rồi mới dịch; vừa rớt cách đây chưa lâu thì chờ [flakySteadyMs]. Người dùng bấm "Dùng micro máy này" thì
/// dịch bằng micro máy cho tới khi tai nghe ổn định lại.
library;

class MicGate {
  static int steadyMs = 2000;
  static int flakySteadyMs = 5000;

  /// Rớt trong chừng này trước đó thì coi là đang chập chờn.
  static const int flakyWindowMs = 60000;

  /// "headset" | "device" (micro máy chỉ vì chưa có tai nghe) | "chosen" (micro máy, đúng ý người dùng) | null (chưa rõ)
  String? kind;
  int? _since;
  int? _lostMs;
  bool _steady = false;

  /// Người dùng đã bấm "Dùng micro máy này".
  bool useDevice = false;

  void update(String? next, int now) {
    if (next == kind) return;
    if (kind == 'headset' && next == 'device') _lostMs = now;
    kind = next;
    _steady = false;
    _since = next == 'headset' ? now : null;
  }

  /// Có dịch tiếng đang thu không.
  bool open(int now) {
    if (kind == 'headset' && !_steady) {
      final lost = _lostMs;
      final need = lost != null && now - lost < flakyWindowMs ? flakySteadyMs : steadyMs;
      if (now - _since! >= need) {
        _steady = true;
        useDevice = false; // tai nghe đã dùng được: lần rớt sau lại hỏi
      }
    }
    return switch (kind) {
      'headset' => _steady || useDevice,
      'device' => useDevice,
      _ => true,
    };
  }
}
