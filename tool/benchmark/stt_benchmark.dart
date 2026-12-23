/// Thử Soniox thật bằng file ghi âm: gửi từng mẩu 100 ms đúng nhịp nói, cùng gói cấu hình với app, ghi lại mọi gói trả về.
///
///   dart run tool/benchmark/stt_benchmark.dart <file.pcm> --format pcm|mulaw|opus --hints vi,en --name ten
///
/// Âm thanh vào: PCM 16 bit 16 kHz một kênh. --format opus cần thêm file cùng tên đuôi .opk (các gói Opus 20 ms, mỗi gói
/// có 2 byte độ dài đứng trước), app tự đóng gói Ogg. Tham số khác: --terms a,b,c (từ riêng), --translate ko|vi|two_way,
/// --eos off (bỏ trang hết luồng Ogg), --start S / --seconds N (chỉ gửi N giây, từ giây thứ S).
/// Key: SONIOX_API_KEY trong biến môi trường hoặc tool/benchmark/keys.env. Kết quả: tool/benchmark/out/stt/<name>.jsonl
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:kovi_talk/stt/ogg_opus.dart';
import 'package:kovi_talk/stt/soniox.dart';

final String _dir = File.fromUri(Platform.script).parent.path;

String _key() {
  final env = Platform.environment['SONIOX_API_KEY'];
  if (env != null && env.isNotEmpty) return env;
  for (final l in File('$_dir/keys.env').readAsLinesSync()) {
    if (l.startsWith('SONIOX_API_KEY=')) return l.substring(15).trim();
  }
  throw StateError('Thiếu SONIOX_API_KEY');
}

Future<void> main(List<String> argv) async {
  final a = <String, String>{};
  for (var i = 1; i + 1 < argv.length; i += 2) {
    a[argv[i].substring(2)] = argv[i + 1];
  }
  final format = a['format'] ?? 'pcm';
  final start = (double.parse(a['start'] ?? '0') * 10).round(); // tính theo mẩu 100 ms
  final all = File(argv[0]).readAsBytesSync();
  final pcm = Uint8List.sublistView(all, min(start * 3200, all.length));
  final hints = (a['hints'] ?? 'vi,en').split(',');
  final terms = [for (final t in (a['terms'] ?? '').split(',')) if (t.trim().isNotEmpty) t.trim()];
  final tr = a['translate'];
  var request = buildSonioxStartRequest(
    languageHints: hints,
    contextTerms: terms,
    translation: tr == null ? null : sonioxTranslationConfig(target: tr == 'two_way' ? null : tr),
  );
  if (format != 'pcm') request = lowBandwidthRequest(request, opus: format == 'opus');

  // Các mẩu 100 ms
  final chunks = <Uint8List>[];
  final ogg = OggOpusWriter();
  if (format == 'opus') {
    final raw = File(argv[0].replaceAll(RegExp(r'\.pcm$'), '.opk')).readAsBytesSync();
    final packets = <Uint8List>[];
    for (var p = 0; p + 2 <= raw.length;) {
      final n = raw[p] | (raw[p + 1] << 8);
      packets.add(Uint8List.sublistView(raw, p + 2, p + 2 + n));
      p += 2 + n;
    }
    final first = start * 5;
    for (var i = first; i < packets.length; i += 5) {
      final body = ogg.pages(packets.sublist(i, min(i + 5, packets.length)));
      chunks.add(i == first ? Uint8List.fromList([...ogg.header(), ...body]) : body);
    }
  } else {
    final down = MulawDownsampler();
    for (var i = 0; i < pcm.length; i += 3200) {
      final c = Uint8List.fromList(pcm.sublist(i, min(i + 3200, pcm.length)));
      chunks.add(format == 'mulaw' ? down.convert(c) : c);
    }
  }
  final limit = a['seconds'] == null ? chunks.length : min(chunks.length, (double.parse(a['seconds']!) * 10).round());

  final ws = await WebSocket.connect(sonioxUrl, headers: {'Authorization': 'Bearer ${_key()}'});
  final out = File('$_dir/out/stt/${a['name'] ?? format}.jsonl')..parent.createSync(recursive: true);
  final sink = out.openWrite();
  final sw = Stopwatch()..start();
  var sentBytes = 0, frames = 0;
  String? error;
  final done = Completer<void>();
  ws.listen((m) {
    frames++;
    final d = jsonDecode(m as String) as Map<String, dynamic>;
    if (d['error_message'] != null) error = '${d['error_code']} ${d['error_message']}';
    sink.writeln(jsonEncode({'t': sw.elapsedMilliseconds, ...d}));
  }, onDone: () => done.isCompleted ? null : done.complete(), onError: (Object e) => error ??= '$e');
  ws.add(jsonEncode(request));
  sink.writeln(jsonEncode({'t': 0, 'request': request}));
  for (var i = 0; i < limit && !done.isCompleted; i++) {
    final wait = i * 100 - sw.elapsedMilliseconds;
    if (wait > 0) await Future<void>.delayed(Duration(milliseconds: wait));
    ws.add(chunks[i]);
    sentBytes += chunks[i].length;
  }
  if (format == 'opus' && a['eos'] != 'off') ws.add(ogg.end());
  ws.add('');
  final endMs = sw.elapsedMilliseconds;
  sink.writeln(jsonEncode({'t': endMs, 'end': true}));
  await done.future.timeout(const Duration(seconds: 15), onTimeout: () {});
  await ws.close();
  await sink.close();
  print('${a['name'] ?? format}: gửi ${limit / 10} giây, ${(sentBytes * 8 / (limit / 10) / 1000).toStringAsFixed(1)} kbps, '
      '$frames gói trả về, đóng sau ${sw.elapsedMilliseconds - endMs} ms${error == null ? '' : ', LỖI: $error'}');
  exit(error == null ? 0 : 1);
}
