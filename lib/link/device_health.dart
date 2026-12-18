/// Theo dõi pin và nhiệt độ của một máy, có "vùng đệm" để cảnh báo không bật / tắt liên tục.
///
/// - Pin yếu: còn ≤ 20% và không cắm sạc. Hết cảnh báo khi cắm sạc hoặc pin ≥ 25%.
/// - Nóng: Android báo máy nóng mức "nặng" trở lên (thermal ≥ 3) hoặc pin ≥ 42°C; hết khi thermal < 2 và pin < 40°C.
///   Từ bản 5.22 chỉ ghi vào nhật ký, KHÔNG hiện / bíp / báo máy kia (người dùng thấy phiền: máy thật hay báo
///   "nóng mức 3" ở 36–37°C mà vẫn chạy bình thường).
library;

class DeviceHealth {
  static const int lowBatteryOn = 20;
  static const int lowBatteryOff = 25;
  static const double hotOnC = 42;
  static const double hotOffC = 40;
  static const int thermalSevere = 3;
  static const int thermalModerate = 2;

  int? level;
  bool charging = false;
  double? tempC;
  int thermal = -1;

  bool lowBattery = false;
  bool hot = false;

  /// Cập nhật từ NativeBridge.deviceHealth(). Trả về true nếu chữ cảnh báo đổi.
  bool update(Map<Object?, Object?> m) {
    final before = signature;
    final lv = m['level'];
    level = lv is num ? lv.round().clamp(0, 100) : level;
    charging = m['charging'] == true;
    final t = m['temp_c'];
    // Một số máy báo nhiệt độ vô lý (0 hoặc > 100) khi cảm biến lỗi: bỏ qua
    tempC = (t is num && t > 0 && t < 100) ? t.toDouble() : null;
    final th = m['thermal'];
    thermal = th is num ? th.toInt() : -1;

    final l = level;
    if (l != null) {
      if (!lowBattery && !charging && l <= lowBatteryOn) lowBattery = true;
      if (lowBattery && (charging || l >= lowBatteryOff)) lowBattery = false;
    }
    final temp = tempC;
    if (!hot && (thermal >= thermalSevere || (temp != null && temp >= hotOnC))) hot = true;
    if (hot && thermal < thermalModerate && (temp == null || temp < hotOffC)) hot = false;
    return signature != before;
  }

  /// Chữ cảnh báo chỉ đổi khi trạng thái đổi hoặc pin tụt thêm 5%.
  String get signature => lowBattery ? 'L${(level ?? 0) ~/ 5}' : '';

  // Mọi câu ở đây là tiếng Việt; màn hình đổi sang ngôn ngữ đang chọn lúc hiện lên (lib/l10n).

  /// Cảnh báo trên chính máy này (máy chủ).
  String? ownOnHost() {
    final parts = <String>[
      if (lowBattery) 'Pin máy này còn ${level ?? '?'}% – cắm sạc dự phòng. Hết pin là hai máy mất kết nối.',
    ];
    return parts.isEmpty ? null : parts.join('\n');
  }

  /// Cảnh báo trên chính máy này (máy khách).
  String? ownOnGuest() {
    final parts = <String>[
      if (lowBattery) 'Pin máy này còn ${level ?? '?'}% – hãy cắm sạc.',
    ];
    return parts.isEmpty ? null : parts.join('\n');
  }

  /// Máy chủ báo cho máy khách biết.
  String? hostForGuest() {
    final parts = <String>[
      if (lowBattery) 'Máy chủ: pin còn ${level ?? '?'}%. Hết pin là ngừng dịch.',
    ];
    return parts.isEmpty ? null : parts.join('\n');
  }

  /// Máy khách báo cho máy chủ biết.
  String? guestForHost() {
    final parts = <String>[
      if (lowBattery) 'Máy khách: pin còn ${level ?? '?'}% – nhắc người kia cắm sạc.',
    ];
    return parts.isEmpty ? null : parts.join('\n');
  }
}
