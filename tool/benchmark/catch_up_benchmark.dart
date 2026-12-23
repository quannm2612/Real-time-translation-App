/// Thử gửi bù với Soniox thật bằng đúng lớp SonioxStream của app: nói bình thường, mất kết nối vài giây, rồi cả đoạn đó
/// tới dồn một lượt. Đo: có bỏ âm thanh không, bao lâu thì theo kịp, có bị hiểu nhầm là mạng chậm không.
///   dart run tool/benchmark/catch_up_benchmark.dart <file.pcm> [giây rớt=9]
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:kovi_talk/stt/soniox.dart';

Future<void> main(List<String> a) async {
  final dir = File.fromUri(Platform.script).parent.path;
  final key = File('$dir/keys.env').readAsLinesSync().firstWhere((l) => l.startsWith('SONIOX_API_KEY=')).substring(15).trim();
  final pcm = File(a[0]).readAsBytesSync();
  final gap = a.length > 1 ? int.parse(a[1]) * 10 : 90;
  final s = SonioxStream(
      apiKey: key, label: 'guest', startRequest: buildSonioxStartRequest(languageHints: const ['vi', 'en']), onEvent: print);
  final text = StringBuffer();
  final sw = Stopwatch()..start();
  s.tokens.listen((t) {
    if (t.isFinal) text.write(t.isEndpoint ? ' | ' : t.text);
  });
  s.start();
  Uint8List chunk(int i) => Uint8List.fromList(pcm.sublist(i * 3200, i * 3200 + 3200));
  const before = 80, after = 120;
  final t0 = sw.elapsedMilliseconds;
  int? caughtUp;
  var maxLag = 0;
  for (var i = 0; i < before + gap + after; i++) {
    final wait = t0 + i * 100 - sw.elapsedMilliseconds;
    if (wait > 0) await Future<void>.delayed(Duration(milliseconds: wait));
    if (i == before + gap) {
      s.expectCatchUp(gap * 100);
      for (var k = before; k < before + gap; k++) {
        s.sendAudio(chunk(k));
      }
    }
    if (i < before || i >= before + gap) s.sendAudio(chunk(i));
    if (i > before + gap) {
      if (s.lagMs > maxLag) maxLag = s.lagMs;
      if (caughtUp == null && maxLag > 2000 && s.heldMs < 200 && s.lagMs < 700) caughtUp = (i - before - gap) * 100;
    }
  }
  await Future<void>.delayed(const Duration(seconds: 2));
  print('bù ${gap / 10} giây: bỏ ${s.droppedMs} ms, theo kịp sau ${caughtUp ?? '-'} ms, trễ cao nhất $maxLag ms, '
      'chuyển âm thanh nhẹ ${s.lowBandwidthSwitches} lần');
  print(text);
  await s.stop();
  exit(0);
}
