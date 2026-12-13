/// Đo độ trễ từng chặng của hai chiều dịch (chạy trên máy chủ) để biết câu chậm vì đâu.
///
/// Người dùng thật (29/11): "bản dịch từ máy khách về máy chủ chậm hơn nhiều so với máy chủ sang máy khách".
/// Nhật ký cũ chỉ có thời gian DỊCH (tính từ lúc Soniox chốt câu) – chiều máy khách → máy chủ lại nhanh hơn (trung vị
/// 1,2 giây so với 1,8 giây) → phần chậm nằm ở chặng khác: âm thanh máy khách đi qua Wi-Fi tới máy chủ, Soniox xử lý
/// chậm, hoặc chờ tới lượt đọc. Lớp này đo từng chặng, mỗi 5 phút ghi một dòng tóm tắt vào nhật ký.
library;

import 'dart:math';

/// Âm thanh máy khách tới máy chủ chậm bao nhiêu so với lúc thu.
///
/// Mỗi gói âm thanh mang giờ thu theo đồng hồ MÁY KHÁCH; hai đồng hồ lệch nhau một khoảng cố định (chưa biết).
/// Độ lệch = giờ máy chủ nhận − giờ máy khách thu = (lệch đồng hồ) + (thời gian đi đường). Giá trị NHỎ NHẤT trong
/// vài phút gần đây ≈ lệch đồng hồ + đường đi nhanh nhất (vài ms) → độ trễ của một gói = độ lệch − giá trị nhỏ nhất.
class ArrivalLag {
  /// Khoảng nhớ giá trị nhỏ nhất: [bucketMs] × [buckets] (mặc định 5 phút).
  final int bucketMs;
  final int buckets;

  ArrivalLag({this.bucketMs = 5000, this.buckets = 60});

  final Map<int, int> _bucketMin = {};

  /// Độ trễ của gói vừa nhận (mili giây).
  int lastLagMs = 0;

  int add(int nowMs, int packetTimeMs) {
    final offset = nowMs - packetTimeMs;
    final b = nowMs ~/ bucketMs;
    final cur = _bucketMin[b];
    if (cur == null || offset < cur) _bucketMin[b] = offset;
    _bucketMin.removeWhere((k, _) => k <= b - buckets);
    final base = _bucketMin.values.reduce(min);
    lastLagMs = offset - base;
    return lastLagMs;
  }

  void reset() {
    _bucketMin.clear();
    lastLagMs = 0;
  }
}

/// Các mẫu độ trễ trong một khoảng thời gian (theo khóa), để tóm tắt.
class LatencyWindow {
  final Map<String, List<int>> _samples = {};

  void add(String key, int ms) {
    if (ms < 0) ms = 0;
    (_samples[key] ??= <int>[]).add(ms);
  }

  int count(String key) => _samples[key]?.length ?? 0;

  bool get isEmpty => _samples.values.every((v) => v.isEmpty);

  /// Trung vị (mili giây), null nếu chưa có mẫu.
  int? median(String key) {
    final v = _samples[key];
    if (v == null || v.isEmpty) return null;
    final s = [...v]..sort();
    return s[s.length ~/ 2];
  }

  /// Phần trăm thứ [p] (0..1) theo mili giây, null nếu chưa có mẫu.
  int? percentile(String key, double p) {
    final v = _samples[key];
    if (v == null || v.isEmpty) return null;
    final s = [...v]..sort();
    return s[min(s.length - 1, (s.length * p).floor())];
  }

  int? maxOf(String key) {
    final v = _samples[key];
    if (v == null || v.isEmpty) return null;
    return v.reduce(max);
  }

  /// "thường 1.2 s, lâu nhất 4.0 s"; từ 20 mẫu trở lên thêm "95% dưới 3.1 s". Null nếu chưa có mẫu.
  String? describe(String key) {
    final m = median(key);
    if (m == null) return null;
    final p95 = count(key) >= 20 ? ', 95% dưới ${_s(percentile(key, 0.95)!)}' : '';
    return 'thường ${_s(m)}$p95, lâu nhất ${_s(maxOf(key)!)}';
  }

  static String _s(int ms) => '${(ms / 1000).toStringAsFixed(1)} s';

  void clear() => _samples.clear();

  /// Dòng tóm tắt cho nhật ký (null nếu không có câu nào).
  /// Khóa: g_link (âm thanh máy khách qua Wi-Fi), g_stt / h_stt (Soniox chậm so với âm thanh nhận được),
  /// g_tr / h_tr (dịch, tính từ lúc Soniox chốt câu), g_first / h_first (model trả chữ đầu tiên sau bao lâu), g_read / h_read (từ lúc chốt câu tới lúc bắt đầu đọc vào tai).
  String? summary(int minutes) {
    final body = _body();
    return body == null ? null : 'Độ trễ $minutes phút qua – $body';
  }

  /// Dòng tổng kết cả phiên (để so hai phiên với cài đặt khác nhau).
  String? sessionSummary(String settings) {
    final body = _body();
    return body == null ? null : 'Độ trễ CẢ PHIÊN ($settings) – $body';
  }

  String? _body() {
    final g = count('g_tr');
    final h = count('h_tr');
    if (g == 0 && h == 0) return null;
    String part(String label, String key) {
      final d = describe(key);
      return d == null ? '' : ' · $label $d';
    }

    final guest = 'Đối tác→Tôi ($g câu):'
        '${part('âm thanh qua Wi-Fi tới chậm', 'g_link')}'
        '${part('Soniox chậm', 'g_stt')}'
        '${part('dịch', 'g_tr')}'
        '${part('trong đó chờ chữ đầu', 'g_first')}'
        '${part('bắt đầu đọc vào tai Tôi sau', 'g_read')}';
    final host = 'Tôi→Đối tác ($h câu):'
        '${part('Soniox chậm', 'h_stt')}'
        '${part('dịch', 'h_tr')}'
        '${part('trong đó chờ chữ đầu', 'h_first')}'
        '${part('máy khách bắt đầu đọc sau', 'h_read')}';
    return '$guest | $host';
  }
}
