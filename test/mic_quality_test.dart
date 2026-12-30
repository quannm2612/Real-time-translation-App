// 5.42 – chỉ dịch tiếng từ micro tai nghe đã ổn định; số đo micro ghi vào nhật ký.
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kovi_talk/audio/mic_stats.dart';
import 'package:kovi_talk/link/mic_gate.dart';
import 'package:kovi_talk/link/protocol.dart' show pcmLevel;

Uint8List tone(double db) {
  final d = ByteData(3200);
  final a = 32768 * pow(10, db / 20) * sqrt2;
  for (var i = 0; i < 1600; i++) {
    d.setInt16(i * 2, (a * sin(i * 0.2)).round().clamp(-32768, 32767), Endian.little);
  }
  return d.buffer.asUint8List();
}

void main() {
  test('mới mở: micro máy thì chưa dịch, tai nghe thu ổn định 2 giây mới dịch', () {
    final g = MicGate()..update('device', 0);
    expect(g.open(30000), isFalse);
    g.update('headset', 40000);
    expect(g.open(41000), isFalse);
    expect(g.open(42000), isTrue);
  });

  test('nhảy qua lại mỗi 3 giây (S20, 26/12 10:01): không lúc nào dịch bằng micro máy hay lúc chập chờn', () {
    final g = MicGate()..update('headset', 0);
    expect(g.open(2000), isTrue);
    var now = 10000;
    for (var i = 0; i < 6; i++) {
      g.update('device', now);
      for (var t = 0; t < 3000; t += 100) {
        expect(g.open(now + t), isFalse);
      }
      g.update('headset', now + 3000);
      for (var t = 3000; t < 6000; t += 100) {
        expect(g.open(now + t), isFalse);
      }
      now += 6000;
    }
    g.update('device', now);
    g.update('headset', now + 100);
    expect(g.open(now + 5000), isFalse);
    expect(g.open(now + 5100), isTrue);
  });

  test('"Dùng micro máy này": dịch liền, kể cả lúc tai nghe chập chờn; tai nghe ổn định rồi rớt lại thì hỏi lại', () {
    final g = MicGate()..update('device', 0);
    g.useDevice = true;
    expect(g.open(100), isTrue);
    g.update('headset', 1000);
    expect(g.open(1100), isTrue);
    expect(g.open(3000), isTrue);
    expect(g.useDevice, isFalse);
    g.update('device', 9000);
    expect(g.open(9100), isFalse);
  });

  test('người dùng tự chọn micro máy, hoặc bản Android chưa báo: dịch như cũ', () {
    expect((MicGate()..update('chosen', 0)).open(0), isTrue);
    expect(MicGate().open(0), isTrue);
  });

  test('số đo: nền, giọng, phần có tiếng, câu bỏ, độ chắc', () {
    final s = MicStats();
    for (var i = 0; i < 600; i++) {
      final p = tone(i % 10 < 3 ? -30 : -55);
      s.add(pcmLevel(p), pcm: p);
    }
    s
      ..addSentence(confidence: 0.9)
      ..addSentence(confidence: 0.7)
      ..addSentence(droppedFor: 'echo');
    expect(s.noiseDb, closeTo(-55, 1));
    expect(s.voiceDb, closeTo(-30, 1));
    expect(s.activeShare, closeTo(0.3, 0.01));
    expect(s.quiet, isFalse);
    expect(s.line(), allOf(contains('có tiếng 30%'), contains('2 câu, độ chắc 0.80'), contains('bỏ echo 1'), contains('băng HẸP')));
    expect(s.line(), isNot(contains('vỡ tiếng')));
  });

  test('số đo: im lặng, vỡ tiếng, chờ tai nghe', () {
    final quiet = MicStats();
    for (var i = 0; i < 600; i++) {
      quiet.add(0.05);
    }
    expect(quiet.quiet, isTrue);
    final loud = MicStats();
    for (var i = 0; i < 100; i++) {
      final p = tone(0);
      loud.add(pcmLevel(p), pcm: p);
    }
    expect(loud.line(), contains('vỡ tiếng'));
    final held = MicStats();
    for (var i = 0; i < 50; i++) {
      held.add(0.8, held: true);
    }
    expect(held.quiet, isFalse);
    expect(held.line(), 'chờ tai nghe 5 giây');
  });
}
