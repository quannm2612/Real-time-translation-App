import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kovi_talk/audio/audio_tools.dart';

/// Tiếng mô phỏng: tổng các sóng hài từ 150 Hz tới [maxHz], biên độ giảm dần theo tần số.
Uint8List voice(int maxHz, {int frame = 0}) {
  const fs = 16000;
  final out = ByteData(3200);
  final comps = [for (var f = 150; f < maxHz; f += 137) (f, 1.0 / (1 + f / 500))];
  for (var i = 0; i < 1600; i++) {
    final t = (frame * 1600 + i) / fs;
    var v = 0.0;
    for (final (f, a) in comps) {
      v += a * sin(2 * pi * f * t + f);
    }
    out.setInt16(i * 2, (v * 2500).round().clamp(-32768, 32767), Endian.little);
  }
  return out.buffer.asUint8List();
}

void main() {
  test('phân biệt micro băng rộng (16 kHz) và băng hẹp (8 kHz)', () {
    final wide = BandwidthMeter();
    final narrow = BandwidthMeter();
    for (var k = 0; k < 40; k++) {
      wide.add(voice(7600, frame: k), 1.0);
      narrow.add(voice(3400, frame: k), 1.0);
    }
    expect(wide.narrowband, isFalse);
    expect(narrow.narrowband, isTrue);
  });

  test('chưa đủ tiếng nói thì chưa kết luận, im lặng không được tính', () {
    final m = BandwidthMeter();
    for (var k = 0; k < 40; k++) {
      m.add(voice(7600, frame: k), 0.1); // quá nhỏ → bỏ qua
    }
    expect(m.narrowband, isNull);
  });

  test('giữ đúng 15 giây gần nhất và đóng gói WAV', () {
    final ring = AudioRingBuffer(seconds: 1);
    for (var k = 0; k < 15; k++) {
      ring.add(Uint8List(3200)); // 100 ms mỗi gói
    }
    expect(ring.lengthBytes, lessThanOrEqualTo(32000));
    final wav = wavBytes(ring.takeAll());
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
    expect(ByteData.sublistView(wav).getUint32(24, Endian.little), 16000);
    expect(wav.length, 44 + ring.lengthBytes);
  });
}
