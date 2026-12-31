/// Thử máy nghe trực tiếp của OpenAI bằng file ghi âm, cùng cách với stt_benchmark.dart (Soniox): gửi từng mẩu 100 ms
/// đúng nhịp nói, ghi lại mọi gói trả về.
///
///   dart run tool/benchmark/openai_stt_benchmark.dart <file.pcm> --name ten
///
/// Âm thanh vào: PCM 16 bit 16 kHz một kênh (như stt_benchmark.dart); công cụ tự đổi sang 24 kHz, hoặc sang G.711 μ-law
/// 8 kHz với --format mulaw (giống app khi mạng yếu). Tham số khác:
///   --model gpt-live-transcribe (mặc định) | gpt-transcribe | gpt-realtime-whisper | gpt-4o-transcribe …
///   --langs vi,ko (mặc định; model một tiếng chỉ lấy tiếng đầu) --terms a,b,c (từ riêng) --prompt "bối cảnh"
///   --delay minimal|low|medium|high|xhigh (chỉ gpt-realtime-whisper) --noise near_field|far_field|off
///   --commit-every S (chốt lượt mỗi S giây; mặc định chỉ chốt một lần ở cuối) --start S / --seconds N
/// gpt-transcribe chỉ trả chữ sau mỗi lần chốt lượt, nên cần --commit-every.
/// Key: OPENAI_API_KEY trong biến môi trường hoặc tool/benchmark/keys.env. Kết quả: tool/benchmark/out/stt/<name>.jsonl
/// Chấm: dart run tool/benchmark/wer.dart <dap_an.txt> tool/benchmark/out/stt/<name>.jsonl
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:kovi_talk/stt/soniox.dart' show MulawDownsampler;

import 'stt_compare.dart';

final String _dir = File.fromUri(Platform.script).parent.path;
const String openAiRealtimeUrl = 'wss://api.openai.com/v1/realtime?intent=transcription';

String _key() {
  final env = Platform.environment['OPENAI_API_KEY'];
  if (env != null && env.isNotEmpty) return env;
  final f = File('$_dir/keys.env');
  if (f.existsSync()) {
    for (final l in f.readAsLinesSync()) {
      if (l.startsWith('OPENAI_API_KEY=')) return l.substring(15).trim();
    }
  }
  throw StateError('Thiếu OPENAI_API_KEY');
}

Future<void> main(List<String> argv) async {
  if (argv.isEmpty) {
    stderr.writeln('Cách dùng: dart run tool/benchmark/openai_stt_benchmark.dart <file.pcm> [--name ten] [--model …]');
    exit(2);
  }
  final a = <String, String>{};
  for (var i = 1; i + 1 < argv.length; i += 2) {
    a[argv[i].substring(2)] = argv[i + 1];
  }
  final model = a['model'] ?? 'gpt-live-transcribe';
  final mulaw = a['format'] == 'mulaw';
  final name = a['name'] ?? model;
  final all = File(argv[0]).readAsBytesSync();
  final start = (double.parse(a['start'] ?? '0') * 10).round(); // theo mẩu 100 ms
  var pcm = Uint8List.sublistView(all, min(start * 3200, all.length));
  if (a['seconds'] != null) {
    pcm = Uint8List.sublistView(pcm, 0, min(pcm.length, (double.parse(a['seconds']!) * 32000).round() & ~1));
  }

  // Các mẩu 100 ms
  final chunks = <Uint8List>[];
  if (mulaw) {
    final down = MulawDownsampler();
    for (var i = 0; i < pcm.length; i += 3200) {
      chunks.add(down.convert(Uint8List.fromList(pcm.sublist(i, min(i + 3200, pcm.length)))));
    }
  } else {
    final up = resample16kTo24k(pcm);
    for (var i = 0; i < up.length; i += 4800) {
      chunks.add(Uint8List.sublistView(up, i, min(i + 4800, up.length)));
    }
  }
  final commitEvery = a['commit-every'] == null ? 0 : (double.parse(a['commit-every']!) * 10).round();

  final request = openAiSessionUpdate(
    model: model,
    languages: [for (final l in (a['langs'] ?? 'vi,ko').split(',')) if (l.trim().isNotEmpty) l.trim()],
    keywords: [for (final t in (a['terms'] ?? '').split(',')) if (t.trim().isNotEmpty) t.trim()],
    prompt: a['prompt'],
    delay: a['delay'],
    noise: a['noise'],
    mulaw: mulaw,
  );

  final url = Platform.environment['OPENAI_REALTIME_URL'] ?? openAiRealtimeUrl; // đổi địa chỉ để thử với máy chủ giả
  final ws = await WebSocket.connect(url, headers: {'Authorization': 'Bearer ${_key()}'});
  final out = File('$_dir/out/stt/$name.jsonl')..parent.createSync(recursive: true);
  final sink = out.openWrite();
  final sw = Stopwatch()..start();
  var frames = 0, sentBytes = 0, pendingCommits = 0;
  int? firstText;
  String? error;
  final updated = Completer<void>();
  final closed = Completer<void>();
  var allCommitted = Completer<void>();
  ws.listen((m) {
    frames++;
    final d = jsonDecode(m as String) as Map<String, dynamic>;
    final type = d['type'] as String?;
    if (type == 'error') error = '${(d['error'] as Map?)?['code']} ${(d['error'] as Map?)?['message']}';
    if (type == 'session.updated' && !updated.isCompleted) updated.complete();
    if (type == 'error' && !updated.isCompleted) updated.complete();
    if ((type?.endsWith('transcription.delta') ?? false) && firstText == null) firstText = sw.elapsedMilliseconds;
    if (type == 'conversation.item.input_audio_transcription.completed' ||
        type == 'conversation.item.input_audio_transcription.failed') {
      if (--pendingCommits <= 0 && !allCommitted.isCompleted) allCommitted.complete();
    }
    sink.writeln(jsonEncode({'t': sw.elapsedMilliseconds, ...d}));
  }, onDone: () => closed.isCompleted ? null : closed.complete(), onError: (Object e) => error ??= '$e');

  ws.add(jsonEncode(request));
  sink.writeln(jsonEncode({'t': 0, 'request': request}));
  await updated.future.timeout(const Duration(seconds: 10), onTimeout: () {});
  if (error != null) {
    await ws.close();
    await sink.close();
    print('$name: LỖI khi cấu hình: $error');
    exit(1);
  }

  sw.reset();
  void commit() {
    ws.add(jsonEncode({'type': 'input_audio_buffer.commit'}));
    pendingCommits++;
    if (allCommitted.isCompleted) allCommitted = Completer<void>();
  }

  for (var i = 0; i < chunks.length && !closed.isCompleted; i++) {
    final wait = i * 100 - sw.elapsedMilliseconds;
    if (wait > 0) await Future<void>.delayed(Duration(milliseconds: wait));
    ws.add(jsonEncode({'type': 'input_audio_buffer.append', 'audio': base64Encode(chunks[i])}));
    sentBytes += chunks[i].length;
    if (commitEvery > 0 && (i + 1) % commitEvery == 0 && i + 1 < chunks.length) commit();
  }
  final endMs = sw.elapsedMilliseconds;
  commit();
  sink.writeln(jsonEncode({'t': endMs, 'end': true}));
  await allCommitted.future.timeout(const Duration(seconds: 30), onTimeout: () {});
  final lastMs = sw.elapsedMilliseconds;
  await ws.close();
  await sink.close();

  final text = transcriptFromJsonl(out.readAsStringSync());
  print('$name: gửi ${chunks.length / 10} giây, ${(sentBytes * 8 / max(1, chunks.length / 10) / 1000).toStringAsFixed(0)} kbps, '
      '$frames gói trả về, chữ đầu sau ${firstText ?? '-'} ms, xong sau ${lastMs - endMs} ms kể từ lúc gửi hết'
      '${error == null ? '' : ', LỖI: $error'}');
  print(text);
  exit(error == null ? 0 : 1);
}
