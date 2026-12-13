/// Nhớ sóng Wi-Fi của máy khách trong khoảng một phút gần nhất, để khi rớt mạng ghi lại TRƯỚC đó sóng ra sao.
///
/// Máy thật 29/11: máy khách rớt Wi-Fi 9 lần (có lần 7 phút) mà nhật ký không có số đo nào – lúc Android báo mất
/// Wi-Fi thì không còn gì để đo nữa. Nhìn vào các số trước khi rớt sẽ biết: sóng yếu dần (đi xa), tốc độ tụt, điểm phát
/// đổi kênh, hay sóng đang mạnh mà đứt đột ngột (điểm phát / Android chủ động ngắt).
library;

class WifiSample {
  final int atMs;
  final int rssi;
  final int freq;
  final int mbps;
  final bool screenOn;

  const WifiSample({
    required this.atMs,
    required this.rssi,
    required this.freq,
    required this.mbps,
    required this.screenOn,
  });

  /// Từ NativeBridge.wifiInfo(); null nếu máy đang không ở trong Wi-Fi nào.
  static WifiSample? fromInfo(Map<Object?, Object?>? m, int nowMs) {
    final rssi = (m?['rssi'] as num?)?.toInt();
    final freq = (m?['freq'] as num?)?.toInt();
    if (m == null || rssi == null || freq == null) return null;
    return WifiSample(
      atMs: nowMs,
      rssi: rssi,
      freq: freq,
      mbps: (m['link_mbps'] as num?)?.toInt() ?? 0,
      screenOn: m['screen_on'] != false,
    );
  }
}

class WifiTrail {
  final int keepMs;

  WifiTrail({this.keepMs = 60000});

  final List<WifiSample> _samples = [];
  int? _freq;

  bool get isEmpty => _samples.isEmpty;

  /// Thêm một lần đo. Trả về kênh cũ nếu kênh vừa đổi (điểm phát đổi kênh / máy sang mạng khác), không thì null.
  int? add(WifiSample s) {
    _samples.add(s);
    _prune(s.atMs);
    final before = _freq;
    _freq = s.freq;
    return before != null && before != s.freq ? before : null;
  }

  void _prune(int nowMs) => _samples.removeWhere((s) => nowMs - s.atMs > keepMs);

  /// Một dòng cho nhật ký, ví dụ: "-46 -47 -52 -71 dBm · 5745 MHz · 780 → 120 Mbps · màn hình tắt · đo lần cuối 3 giây
  /// trước". Null nếu không có số đo nào trong khoảng nhớ.
  String? summary(int nowMs) {
    _prune(nowMs);
    if (_samples.isEmpty) return null;
    final first = _samples.first;
    final last = _samples.last;
    final freqs = <int>[];
    var maxGap = 0;
    for (var i = 0; i < _samples.length; i++) {
      final s = _samples[i];
      if (freqs.isEmpty || freqs.last != s.freq) freqs.add(s.freq);
      if (i > 0 && s.atMs - _samples[i - 1].atMs > maxGap) maxGap = s.atMs - _samples[i - 1].atMs;
    }
    final off = _samples.where((s) => !s.screenOn).length;
    final screen = off == 0
        ? 'màn hình sáng'
        : off == _samples.length
            ? 'màn hình tắt'
            : 'màn hình ${first.screenOn ? 'sáng → ' : 'tắt → '}${last.screenOn ? 'sáng' : 'tắt'}';
    return [
      '${_samples.map((s) => s.rssi).join(' ')} dBm',
      '${freqs.join(' → ')} MHz',
      first.mbps == last.mbps ? '${last.mbps} Mbps' : '${first.mbps} → ${last.mbps} Mbps',
      screen,
      'đo lần cuối ${((nowMs - last.atMs) / 1000).round()} giây trước',
      // Đo mỗi 5 giây: hở lâu nghĩa là máy "ngủ", app không chạy được
      if (maxGap > 15000) 'có lúc ${(maxGap / 1000).round()} giây không đo được (máy ngủ)',
    ].join(' · ');
  }
}

/// Dòng nhật ký cho một lần dò Wi-Fi trong lúc máy khách chưa thấy máy chủ (sự kiện 'wifi_scan' của WifiLink.kt).
/// [kind] để biết kết quả có đổi so với lần trước không.
({String kind, String text}) describeWifiScan(Map<Object?, Object?> e, String ssid) {
  final reason = e['reason'] as String?;
  final age = (e['age_s'] as num?)?.toInt();
  final total = (e['total'] as num?)?.toInt() ?? 0;
  final onWifi = e['on_wifi'] == true;
  if (reason != null) {
    return (
      kind: 'unreadable:$reason',
      text: 'Dò Wi-Fi: không đọc được kết quả (${switch (reason) {
        'location_off' => 'máy đang tắt Vị trí',
        'no_permission' => 'thiếu quyền Vị trí, hoặc Android không cho dò khi app chạy nền',
        'stale' => 'Android chưa dò lại${age == null ? '' : ', kết quả cũ $age giây'}',
        _ => 'Android trả về danh sách rỗng – thường do app đang chạy nền / tắt màn hình',
      }})',
    );
  }
  if (e['found'] == true) {
    return (
      kind: 'found:$onWifi',
      text: 'Dò Wi-Fi: THẤY điểm phát "$ssid" ${e['rssi']} dBm · ${e['freq']} MHz nhưng máy '
          '${onWifi ? 'đang ở mạng khác' : 'chưa tự vào'}',
    );
  }
  return (kind: 'missing:$onWifi', text: 'Dò Wi-Fi: KHÔNG thấy điểm phát "$ssid" (thấy $total mạng khác)');
}
