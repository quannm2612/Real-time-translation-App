/// Công cụ kiểm tra chất lượng micro (để biết nhận dạng sai là do tai nghe hay do Soniox).
library;

import 'dart:typed_data';

/// Đo micro đang thu băng rộng (16 kHz) hay băng hẹp (8 kHz – kiểu cuộc gọi đời cũ).
///
/// Cách đo: lọc thông cao 5 kHz (Butterworth bậc 4) rồi so năng lượng phần trên 5 kHz với tổng năng lượng,
/// chỉ tính các gói đang có tiếng nói. Âm thanh băng hẹp được nâng lên 16 kHz gần như không có gì trên 4 kHz.
/// Thử bằng tín hiệu mô phỏng: băng rộng ≈ 0,03, băng hẹp ≤ 0,0003 → ngưỡng 0,003.
class BandwidthMeter {
  static const double narrowbandThreshold = 0.003;
  static const int minVoicedFrames = 30;

  // Hệ số bộ lọc thông cao 5 kHz tại 16 kHz (một tầng bậc 2, dùng hai lần)
  static const double _b0 = 0.18669433, _b1 = -0.37338867, _b2 = 0.18669433;
  static const double _a1 = 0.46293802, _a2 = 0.20971536;

  double _hfEnergy = 0;
  double _totalEnergy = 0;
  int voicedFrames = 0;

  /// [level] là độ lớn 0..1 của gói (pcmLevel); gói nhỏ hơn [voiceLevel] coi là im lặng, bỏ qua.
  void add(Uint8List pcm, double level, {double voiceLevel = 0.4}) {
    if (level < voiceLevel) return;
    final n = pcm.length ~/ 2;
    if (n == 0) return;
    final data = ByteData.sublistView(pcm);
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0; // tầng 1
    var u1 = 0.0, u2 = 0.0, z1 = 0.0, z2 = 0.0; // tầng 2
    var hf = 0.0, total = 0.0;
    for (var i = 0; i < n; i++) {
      final x = data.getInt16(i * 2, Endian.little).toDouble();
      final y = _b0 * x + _b1 * x1 + _b2 * x2 - _a1 * y1 - _a2 * y2;
      x2 = x1;
      x1 = x;
      y2 = y1;
      y1 = y;
      final z = _b0 * y + _b1 * u1 + _b2 * u2 - _a1 * z1 - _a2 * z2;
      u2 = u1;
      u1 = y;
      z2 = z1;
      z1 = z;
      // Bỏ 32 mẫu đầu (bộ lọc chưa ổn định)
      if (i >= 32) {
        hf += z * z;
        total += x * x;
      }
    }
    if (total <= 0) return;
    _hfEnergy += hf;
    _totalEnergy += total;
    voicedFrames++;
  }

  /// Số đo do máy kia gửi sang (5.40: máy khách tự nén nên máy chủ không có âm thanh gốc để đo).
  double? reported;

  /// Tỉ lệ năng lượng trên 5 kHz (null khi chưa đủ dữ liệu).
  double? get ratio => reported ?? _measured;

  double? get _measured => voicedFrames < minVoicedFrames || _totalEnergy <= 0 ? null : _hfEnergy / _totalEnergy;

  /// true = băng hẹp, false = băng rộng, null = chưa đủ dữ liệu (cần nói khoảng 3 giây).
  bool? get narrowband {
    final r = ratio;
    return r == null ? null : r < narrowbandThreshold;
  }

  void reset() {
    _hfEnergy = 0;
    _totalEnergy = 0;
    voicedFrames = 0;
    reported = null;
  }
}

/// Giữ N giây âm thanh gần nhất (PCM 16-bit, 16 kHz, mono).
class AudioRingBuffer {
  final int maxBytes;
  final List<Uint8List> _chunks = [];
  int _bytes = 0;

  AudioRingBuffer({int seconds = 15, int sampleRate = 16000}) : maxBytes = seconds * sampleRate * 2;

  void add(Uint8List pcm) {
    _chunks.add(Uint8List.fromList(pcm));
    _bytes += pcm.length;
    while (_bytes > maxBytes && _chunks.isNotEmpty) {
      _bytes -= _chunks.removeAt(0).length;
    }
  }

  int get lengthBytes => _bytes;

  Uint8List takeAll() {
    final out = Uint8List(_bytes);
    var off = 0;
    for (final c in _chunks) {
      out.setRange(off, off + c.length, c);
      off += c.length;
    }
    return out;
  }
}

/// Đóng gói PCM 16-bit mono thành file WAV.
Uint8List wavBytes(Uint8List pcm, {int sampleRate = 16000}) {
  final out = Uint8List(44 + pcm.length);
  final h = ByteData.sublistView(out, 0, 44);
  void ascii(int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      h.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  h.setUint32(4, 36 + pcm.length, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  h.setUint32(16, 16, Endian.little);
  h.setUint16(20, 1, Endian.little); // PCM
  h.setUint16(22, 1, Endian.little); // mono
  h.setUint32(24, sampleRate, Endian.little);
  h.setUint32(28, sampleRate * 2, Endian.little);
  h.setUint16(32, 2, Endian.little);
  h.setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  h.setUint32(40, pcm.length, Endian.little);
  out.setRange(44, out.length, pcm);
  return out;
}
