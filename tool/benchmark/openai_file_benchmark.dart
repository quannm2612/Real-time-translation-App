/// Thử OpenAI kiểu nghe trọn file (không phải nghe trực tiếp): gửi cả file ghi âm một lần qua HTTPS, nhận lại chữ.
/// Dùng khi không mở được WebSocket (ví dụ máy cloud), hoặc để so độ chính xác khi máy nghe có đủ cả câu.
///
///   dart run tool/benchmark/openai_file_benchmark.dart <file> --name ten
///
/// File vào: PCM 16 bit 16 kHz một kênh (.pcm, như stt_benchmark.dart; công cụ tự bọc thành WAV), hoặc file âm thanh
/// OpenAI đọc được (.wav .m4a .mp3 .mp4 .ogg .webm .flac). Tham số khác:
///   --model gpt-transcribe (mặc định) | gpt-4o-transcribe | whisper-1 …  --langs vi,ko  --terms a,b,c  --prompt "…"
///   --runs N (chạy N lần, kết quả <name>_1 … <name>_N)
///   --chunking auto (OpenAI tự cắt đoạn theo chỗ ngắt tiếng; bỏ trống thì cả file nghe như một khối, file dài dễ bị bỏ mất
///   cả đoạn: đo 31/12 mất gần hết 4 phút có gió)
/// Key: OPENAI_API_KEY trong biến môi trường hoặc tool/benchmark/keys.env.
/// Kết quả: tool/benchmark/out/stt/<name>.txt (chữ) và <name>.json (gói trả về). Chấm: wer.dart với file .txt.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

final String _dir = File.fromUri(Platform.script).parent.path;
const String openAiTranscriptionsUrl = 'https://api.openai.com/v1/audio/transcriptions';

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

/// Bọc PCM 16 bit một kênh thành file WAV.
Uint8List pcmToWav(Uint8List pcm, {int rate = 16000}) {
  final h = ByteData(44);
  void tag(int at, String s) {
    for (var i = 0; i < 4; i++) {
      h.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  h.setUint32(4, 36 + pcm.length, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  h.setUint32(16, 16, Endian.little);
  h.setUint16(20, 1, Endian.little); // PCM
  h.setUint16(22, 1, Endian.little); // một kênh
  h.setUint32(24, rate, Endian.little);
  h.setUint32(28, rate * 2, Endian.little);
  h.setUint16(32, 2, Endian.little);
  h.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  h.setUint32(40, pcm.length, Endian.little);
  return Uint8List.fromList([...h.buffer.asUint8List(), ...pcm]);
}

/// Thân multipart/form-data. Mảng gửi dạng `ten[]`, như SDK chính thức của OpenAI.
Uint8List multipartBody(String boundary, Map<String, Object> fields, String fileName, Uint8List file) {
  final b = BytesBuilder(copy: false);
  void text(String s) => b.add(utf8.encode(s));
  fields.forEach((k, v) {
    for (final value in v is List ? v : [v]) {
      text('--$boundary\r\nContent-Disposition: form-data; name="${v is List ? '$k[]' : k}"\r\n\r\n$value\r\n');
    }
  });
  text('--$boundary\r\nContent-Disposition: form-data; name="file"; filename="$fileName"\r\n'
      'Content-Type: application/octet-stream\r\n\r\n');
  b.add(file);
  text('\r\n--$boundary--\r\n');
  return b.takeBytes();
}

Future<void> main(List<String> argv) async {
  if (argv.isEmpty) {
    stderr.writeln('Cách dùng: dart run tool/benchmark/openai_file_benchmark.dart <file> [--name ten] [--model …]');
    exit(2);
  }
  final a = <String, String>{};
  for (var i = 1; i + 1 < argv.length; i += 2) {
    a[argv[i].substring(2)] = argv[i + 1];
  }
  final path = argv[0];
  final model = a['model'] ?? 'gpt-transcribe';
  final name = a['name'] ?? model;
  final runs = int.parse(a['runs'] ?? '1');
  final raw = File(path).readAsBytesSync();
  final isPcm = path.toLowerCase().endsWith('.pcm');
  final file = isPcm ? pcmToWav(raw) : raw;
  final fileName = isPcm ? 'audio.wav' : path.split(Platform.pathSeparator).last;
  if (file.length > 25 * 1024 * 1024) stderr.writeln('Cảnh báo: file ${file.length >> 20} MB, OpenAI có thể từ chối file lớn');

  final multi = model == 'gpt-transcribe';
  final langs = [for (final l in (a['langs'] ?? 'vi,ko').split(',')) if (l.trim().isNotEmpty) l.trim()];
  final terms = [for (final t in (a['terms'] ?? '').split(',')) if (t.trim().isNotEmpty) t.trim()];
  final fields = <String, Object>{
    'model': model,
    'response_format': 'json',
    if (multi && langs.isNotEmpty) 'languages': langs,
    if (!multi && langs.isNotEmpty) 'language': langs.first,
    if (terms.isNotEmpty) 'keywords': terms,
    if (a['prompt'] != null) 'prompt': a['prompt']!,
    if (a['chunking'] != null) 'chunking_strategy': a['chunking']!,
  };

  final client = HttpClient()..findProxy = HttpClient.findProxyFromEnvironment;
  final outDir = Directory('$_dir/out/stt')..createSync(recursive: true);
  var failed = false;
  for (var r = 1; r <= runs; r++) {
    final runName = runs == 1 ? name : '${name}_$r';
    final boundary = 'kovi${Random().nextInt(1 << 32)}';
    final body = multipartBody(boundary, fields, fileName, file);
    final sw = Stopwatch()..start();
    final req = await client.postUrl(Uri.parse(openAiTranscriptionsUrl));
    req.headers
      ..set('Authorization', 'Bearer ${_key()}')
      ..set('Content-Type', 'multipart/form-data; boundary=$boundary')
      ..contentLength = body.length;
    req.add(body);
    final res = await req.close();
    final text = await res.transform(utf8.decoder).join();
    File('${outDir.path}/$runName.json').writeAsStringSync(text);
    if (res.statusCode != 200) {
      print('$runName: LỖI ${res.statusCode}: $text');
      failed = true;
      continue;
    }
    final transcript = ((jsonDecode(text) as Map)['text'] as String?) ?? '';
    File('${outDir.path}/$runName.txt').writeAsStringSync(transcript);
    print('$runName: ${(raw.length / (isPcm ? 32000 : 1)).toStringAsFixed(isPcm ? 1 : 0)}${isPcm ? ' giây' : ' byte'}, '
        'trả lời sau ${sw.elapsedMilliseconds} ms');
    print(transcript);
  }
  client.close();
  exit(failed ? 1 : 0);
}
