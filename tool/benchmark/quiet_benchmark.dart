/// Đo với Soniox thật: im lặng / ồn rồi nói (bản 5.35 tưởng im lặng là mạng tắc, bỏ âm thanh, mất chữ đầu câu).
///   dart run tool/benchmark/quiet_benchmark.dart <file.pcm> <giây im> <ồn dBFS, 0 = im hẳn> [bắt đầu từ gói thứ mấy của file]
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:kovi_talk/stt/soniox.dart';

Future<void> main(List<String> a) async {
  final dir = File.fromUri(Platform.script).parent.path;
  final key = File('$dir/keys.env').readAsLinesSync().firstWhere((l) => l.startsWith('SONIOX_API_KEY=')).substring(15).trim();
  final pcm = File(a[0]).readAsBytesSync();
  final quiet = int.parse(a[1]) * 10, db = double.parse(a[2]), off = a.length > 3 ? int.parse(a[3]) : 0;
  if (Platform.environment['KHONG_GIU'] == '1') SonioxStream.maxInFlightMs = SonioxStream.maxInFlightQuietMs = 1 << 30;
  final rnd = Random(1);
  final amp = db == 0 ? 0.0 : 32768 * pow(10, db / 20) * sqrt(3);
  Uint8List noise() {
    final d = ByteData(3200);
    for (var i = 0; i < 1600; i++) {
      d.setInt16(i * 2, ((rnd.nextDouble() * 2 - 1) * amp).round().clamp(-32768, 32767), Endian.little);
    }
    return d.buffer.asUint8List();
  }

  final s = SonioxStream(
      apiKey: key, label: 'host', startRequest: buildSonioxStartRequest(languageHints: const ['vi', 'en']));
  final sw = Stopwatch()..start();
  final text = StringBuffer();
  int? first;
  s.tokens.listen((t) {
    if (t.text.trim().isNotEmpty && !t.isEndpoint && sw.elapsedMilliseconds > quiet * 100) first ??= sw.elapsedMilliseconds;
    if (t.isFinal) text.write(t.isEndpoint ? ' | ' : t.text);
  });
  s.start();
  final lags = <int>[], gaps = <int>[];
  var seen = -1, at = 0, maxHeld = 0;
  for (var i = 0; i < quiet + 100; i++) {
    final w = i * 100 - sw.elapsedMilliseconds;
    if (w > 0) await Future<void>.delayed(Duration(milliseconds: w));
    final k = off + i - quiet;
    s.sendAudio(i < quiet ? noise() : Uint8List.sublistView(pcm, k * 3200, k * 3200 + 3200));
    maxHeld = max(maxHeld, s.heldMs);
    if (s.hasLag && s.lagMs != seen && i < quiet) {
      if (at > 0) gaps.add((i - at) * 100);
      lags.add(seen = s.lagMs);
      at = i;
    }
  }
  await Future<void>.delayed(const Duration(milliseconds: 2500));
  gaps.sort();
  lags.sort();
  print('im ${a[1]}s ồn $db dB: bỏ ${s.droppedMs} ms, giữ tối đa $maxHeld ms, chuyển âm thanh nhẹ ${s.lowBandwidthSwitches} lần, '
      'chữ đầu sau khi nói ${first == null ? '-' : first! - quiet * 100} ms\n'
      '   lúc im: trễ giữa ${lags.isEmpty ? '-' : lags[lags.length ~/ 2]} cao nhất ${lags.reversed.take(4)} · khoảng cách báo dài nhất ${gaps.reversed.take(4)}\n   $text');
  await s.stop();
  exit(0);
}
