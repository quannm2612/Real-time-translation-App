/// Báo lỗi bằng tiếng bíp trong tai nghe + rung máy, để người đang nói chuyện (không nhìn màn hình) biết có lỗi.
///
/// Mỗi giây [LinkSession] đưa vào danh sách lỗi đang có (khóa → chữ). Quy tắc để không làm phiền:
/// - Lỗi phải kéo dài ít nhất [confirmMs] mới báo (mất kết nối 1 giây rồi tự nối lại thì không báo).
/// - Mỗi lỗi chỉ báo MỘT lần, dù kéo dài bao lâu.
/// - Hai lần báo cách nhau ít nhất [minGapMs]; lỗi mới xuất hiện trong lúc đó được gộp vào lần báo kế tiếp
///   (nếu khi ấy vẫn còn).
/// - Lỗi vừa hết rồi quay lại trong [repeatSameMs] (mạng chập chờn) thì không báo lại.
/// - "Sóng yếu" (câu dịch chậm vài giây nhưng vẫn chạy) chỉ báo khi kéo dài [slowConfirmMs]: chậm thoáng qua
///   vẫn hiện chữ trên màn hình nhưng không bíp.
class ErrorAlerter {
  static int confirmMs = 2000;
  static int slowConfirmMs = 20000;

  /// Các lỗi "chậm nhưng vẫn chạy" – chờ lâu hơn mới báo
  static const Set<String> slowKeys = {'status:weak', 'peer:weak'};
  static int minGapMs = 20000;
  static int repeatSameMs = 120000;

  /// Gọi khi cần báo: các lỗi mới (khóa → chữ).
  final void Function(Map<String, String> fresh) onAlert;

  ErrorAlerter(this.onAlert);

  final Map<String, int> _since = {};
  final Set<String> _announced = {};
  final Map<String, int> _clearedAt = {};
  int? _lastAlertMs;

  /// Số lần đã báo (tiếng bíp + rung) trong phiên
  int alerts = 0;

  void update(Map<String, String> problems, int nowMs) {
    for (final k in _since.keys.toList()) {
      if (problems.containsKey(k)) continue;
      _since.remove(k);
      if (_announced.remove(k)) _clearedAt[k] = nowMs;
    }
    _clearedAt.removeWhere((_, t) => nowMs - t > repeatSameMs);
    final fresh = <String, String>{};
    for (final e in problems.entries) {
      final since = _since.putIfAbsent(e.key, () => nowMs);
      final need = slowKeys.contains(e.key) ? slowConfirmMs : confirmMs;
      if (_announced.contains(e.key) || nowMs - since < need) continue;
      if (_clearedAt.containsKey(e.key)) {
        // Vừa báo lỗi này cách đây chưa lâu (chập chờn) → coi như đã báo
        _announced.add(e.key);
        continue;
      }
      fresh[e.key] = e.value;
    }
    if (fresh.isEmpty) return;
    final last = _lastAlertMs;
    if (last != null && nowMs - last < minGapMs) return; // chờ đủ khoảng cách, lần sau báo gộp
    _announced.addAll(fresh.keys);
    _lastAlertMs = nowMs;
    alerts++;
    onAlert(fresh);
  }

  void reset() {
    _since.clear();
    _announced.clear();
    _clearedAt.clear();
    _lastAlertMs = null;
  }
}
