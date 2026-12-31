/// Phần dùng chung để so các máy nghe (Soniox, OpenAI) trên cùng một file ghi âm: đổi tần số mẫu, gói cấu hình OpenAI,
/// lấy chữ cuối cùng từ file kết quả .jsonl và chấm tỉ lệ từ sai (WER) / tỉ lệ ký tự sai (CER).
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// PCM 16 bit một kênh 16 kHz → 24 kHz (OpenAI chỉ nhận 24 kHz). Nội suy tuyến tính, 2 mẫu vào → 3 mẫu ra.
Uint8List resample16kTo24k(Uint8List pcm16k) {
  final inp = ByteData.sublistView(pcm16k);
  final n = pcm16k.length ~/ 2;
  if (n == 0) return Uint8List(0);
  final m = n * 3 ~/ 2;
  final out = ByteData(m * 2);
  for (var j = 0; j < m; j++) {
    final pos = j * 2 / 3; // vị trí trong luồng 16 kHz
    final i = pos.floor();
    final f = pos - i;
    final a = inp.getInt16(i * 2, Endian.little);
    final b = i + 1 < n ? inp.getInt16((i + 1) * 2, Endian.little) : a;
    out.setInt16(j * 2, (a + (b - a) * f).round().clamp(-32768, 32767), Endian.little);
  }
  return out.buffer.asUint8List();
}

/// Gói `session.update` cho phiên chỉ nghe (WebSocket `wss://api.openai.com/v1/realtime?intent=transcription`).
///
/// Theo SDK openai 7.83: `gpt-live-transcribe` và `gpt-transcribe` nhận `languages` (nhiều tiếng), `keywords`, `prompt`;
/// model khác nhận một `language`. `gpt-live-transcribe` và `gpt-realtime-whisper` không có VAD nên `turn_detection` phải
/// là null. `delay` chỉ dùng cho `gpt-realtime-whisper`.
Map<String, dynamic> openAiSessionUpdate({
  String model = 'gpt-live-transcribe',
  List<String> languages = const ['vi', 'ko'],
  List<String> keywords = const [],
  String? prompt,
  String? delay,
  String? noise, // near_field | far_field | off | null (giữ mặc định của OpenAI)
  bool mulaw = false,
}) {
  final multi = model == 'gpt-live-transcribe' || model == 'gpt-transcribe';
  final transcription = <String, dynamic>{
    'model': model,
    if (multi && languages.isNotEmpty) 'languages': languages,
    if (!multi && languages.isNotEmpty) 'language': languages.first,
    if (multi && keywords.isNotEmpty) 'keywords': keywords,
    if (prompt != null && prompt.isNotEmpty && model != 'gpt-realtime-whisper') 'prompt': prompt,
    if (delay != null && model == 'gpt-realtime-whisper') 'delay': delay,
  };
  return {
    'type': 'session.update',
    'session': {
      'type': 'transcription',
      'audio': {
        'input': {
          'format': mulaw ? {'type': 'audio/pcmu'} : {'type': 'audio/pcm', 'rate': 24000},
          'transcription': transcription,
          'turn_detection': null,
          if (noise == 'off') 'noise_reduction': null,
          if (noise == 'near_field' || noise == 'far_field') 'noise_reduction': {'type': noise},
        },
      },
    },
  };
}

/// Chữ cuối cùng trong một file kết quả .jsonl (mỗi dòng một gói, có thể kèm trường `t`).
///
/// - Soniox: nối các token `is_final`, bỏ chữ dịch (`translation_status` = `translation`) và dấu `<end>` / `<fin>`.
/// - OpenAI: mỗi lượt (`item_id`) lấy `transcript` của gói `...transcription.completed`; lượt chưa xong thì nối các `delta`.
String transcriptFromJsonl(String jsonl) {
  final soniox = StringBuffer();
  final order = <String>[];
  final completed = <String, String>{};
  final deltas = <String, StringBuffer>{};
  for (final line in const LineSplitter().convert(jsonl)) {
    if (line.trim().isEmpty) continue;
    final Object? d;
    try {
      d = jsonDecode(line);
    } on FormatException {
      continue;
    }
    if (d is! Map) continue;
    final tokens = d['tokens'];
    if (tokens is List) {
      for (final t in tokens) {
        if (t is! Map || t['is_final'] != true || t['translation_status'] == 'translation') continue;
        final text = ((t['text'] as String?) ?? '').replaceAll('\uFFFD', '').replaceAll('<end>', ' ').replaceAll('<fin>', ' ');
        soniox.write(text);
      }
      continue;
    }
    final type = d['type'];
    final id = (d['item_id'] as String?) ?? '';
    if (type == 'conversation.item.input_audio_transcription.delta') {
      if (!order.contains(id)) order.add(id);
      deltas.putIfAbsent(id, StringBuffer.new).write((d['delta'] as String?) ?? '');
    } else if (type == 'conversation.item.input_audio_transcription.completed') {
      if (!order.contains(id)) order.add(id);
      completed[id] = (d['transcript'] as String?) ?? '';
    }
  }
  if (order.isEmpty) return soniox.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  return [for (final id in order) completed[id] ?? deltas[id]?.toString() ?? '']
      .join(' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// Chuẩn hóa trước khi chấm: chữ thường, bỏ dấu câu, tách số khỏi chữ ("3만" → "3 만"), bỏ dấu phẩy / chấm trong số
/// ("2,000" → "2000"). Không đổi số ↔ chữ: "ba" và "3" vẫn tính là khác, như nhau cho mọi máy nghe.
/// Trong đáp án, `____` hoặc `...` là chỗ người nói không nghe rõ: thành [gapToken].
List<String> normalizeWords(String s) {
  var t = s.toLowerCase().replaceAll(RegExp(r'_{2,}|\.{3,}|…'), ' $gapToken ');
  t = t.replaceAllMapped(RegExp(r'(\d)[.,](?=\d{3}(\D|$))'), (m) => m[1]!);
  t = t.replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}\s]', unicode: true), ' ');
  t = t.replaceAllMapped(RegExp(r'(\p{N})(?=[\p{L}])|(\p{L}\p{M}*)(?=\p{N})', unicode: true), (m) => '${m[0]} ');
  return t.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
}

/// Chỗ trống trong đáp án: khớp với bao nhiêu chữ nghe được cũng không tính lỗi, và không tính vào tổng số từ.
const String gapToken = 'zzchotrongzz';

/// Số lỗi (thay + thiếu + thừa) để biến đáp án [a] thành chữ nghe được [b]. Phần tử [gap] của [a] khớp 0..n phần tử của
/// [b] không mất gì.
int _editDistance<T>(List<T> a, List<T> b, T gap) {
  var prev = List<int>.generate(b.length + 1, (j) => j);
  for (var i = 1; i <= a.length; i++) {
    final isGap = a[i - 1] == gap;
    final cur = List<int>.filled(b.length + 1, 0)..[0] = isGap ? prev[0] : prev[0] + 1;
    for (var j = 1; j <= b.length; j++) {
      cur[j] = isGap
          ? min(prev[j], cur[j - 1])
          : min(min(prev[j] + 1, cur[j - 1] + 1), prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1));
    }
    prev = cur;
  }
  return prev[b.length];
}

class ErrorRate {
  final int errors;
  final int total;
  const ErrorRate(this.errors, this.total);
  double get rate => total == 0 ? (errors == 0 ? 0 : 1) : errors / total;
  @override
  String toString() => '${(rate * 100).toStringAsFixed(1)}% ($errors/$total)';
}

/// Tỉ lệ từ sai: (thay + thiếu + thừa) / số từ của đáp án.
ErrorRate wordErrorRate(String reference, String hypothesis) {
  final r = normalizeWords(reference), h = normalizeWords(hypothesis).where((w) => w != gapToken).toList();
  return ErrorRate(_editDistance(r, h, gapToken), r.where((w) => w != gapToken).length);
}

/// Tỉ lệ ký tự sai, bỏ khoảng trắng: công bằng hơn cho tiếng Hàn (một "từ" tiếng Hàn dài, sai một âm là sai cả từ).
ErrorRate charErrorRate(String reference, String hypothesis) {
  List<String> chars(String s) => [
        for (final w in normalizeWords(s))
          if (w == gapToken) gapToken else ...w.runes.map(String.fromCharCode),
      ];
  final r = chars(reference), h = chars(hypothesis).where((c) => c != gapToken).toList();
  return ErrorRate(_editDistance(r, h, gapToken), r.where((c) => c != gapToken).length);
}
