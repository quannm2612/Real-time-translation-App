/// Chạy đúng lớp SonioxStream của app với một file ghi âm, để xem lúc Soniox im app có tự mở lại và lấy lại chữ không.
///
///   dart run tool/benchmark/silence_benchmark.dart <file.pcm> [vi|ko] [off]
///
/// off = tắt phần tự mở lại, để so. Mỗi giây ghi một dòng ".." nếu đang trễ hoặc vừa bỏ âm thanh.
/// PCM 16 bit 16 kHz một kênh, gửi đúng nhịp nói. Tốn tiền Soniox theo độ dài file (và mỗi lần mở phiên).
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:kovi_talk/stt/builtin_terms.dart';
import 'package:kovi_talk/stt/soniox.dart';

Future<void> main(List<String> argv) async {
  final dir = File.fromUri(Platform.script).parent.path;
  final key = Platform.environment['SONIOX_API_KEY'] ??
      File('$dir/keys.env').readAsLinesSync().firstWhere((l) => l.startsWith('SONIOX_API_KEY=')).substring(15).trim();
  final pcm = File(argv[0]).readAsBytesSync();
  if (argv.length > 2 && argv[2] == 'off') SilentGuard.firstWaitMs = SilentGuard.maxWaitMs = 1 << 30;
  final sw = Stopwatch();
  String at() => '[${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)}]';
  final s = SonioxStream(
    apiKey: key,
    label: 'host',
    startRequest: buildSonioxStartRequest(
        languageHints: [argv.length > 1 ? argv[1] : 'vi', 'en'], contextTerms: withBuiltinPlaces(const [])),
    onEvent: (e) => print('${at()} ## $e'),
  );
  final line = StringBuffer();
  s.tokens.listen((t) {
    if (!t.isFinal) return;
    if (!t.isEndpoint) {
      line.write(t.text);
    } else if (line.isNotEmpty) {
      print('${at()} ${line.toString().trim()}');
      line.clear();
    }
  });
  s.start();
  var dropped = 0;
  Timer.periodic(const Duration(seconds: 1), (_) {
    if (s.lagMs < 1000 && s.heldMs == 0 && s.droppedMs == dropped) return;
    print('${at()} .. trễ ${s.lagMs} ms · giữ ${s.heldMs} ms · bỏ thêm ${s.droppedMs - dropped} ms');
    dropped = s.droppedMs;
  });
  while (!s.connected) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  sw.start();
  for (var i = 0; i < pcm.length; i += 3200) {
    final wait = i ~/ 32 - sw.elapsedMilliseconds;
    if (wait > 0) await Future<void>.delayed(Duration(milliseconds: wait));
    s.sendAudio(Uint8List.fromList(pcm.sublist(i, min(i + 3200, pcm.length))));
  }
  s.finalize();
  await Future<void>.delayed(const Duration(seconds: 4));
  if (line.isNotEmpty) print('${at()} ${line.toString().trim()}');
  print('${at()} mở lại vì im: ${s.silentRestarts} · vì lặp câu: ${s.stuckRestarts} · bỏ ${s.droppedMs} ms âm thanh');
  await s.stop();
  exit(0);
}
