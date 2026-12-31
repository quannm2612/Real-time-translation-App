import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import '../tool/benchmark/stt_compare.dart';

void main() {
  test('đổi 16 kHz sang 24 kHz: 2 mẫu thành 3, giữ đúng giá trị ở điểm trùng', () {
    final inp = ByteData(8)
      ..setInt16(0, 0, Endian.little)
      ..setInt16(2, 300, Endian.little)
      ..setInt16(4, -300, Endian.little)
      ..setInt16(6, 600, Endian.little);
    final out = ByteData.sublistView(resample16kTo24k(inp.buffer.asUint8List()));
    expect(out.lengthInBytes, 12);
    final s = [for (var i = 0; i < 6; i++) out.getInt16(i * 2, Endian.little)];
    expect(s[0], 0);
    expect(s[1], 200); // 2/3 đường từ 0 tới 300
    expect(s[3], -300); // trùng mẫu thứ 3 của luồng vào
  });

  test('gói cấu hình: gpt-live-transcribe dùng languages + keywords, tắt VAD; model một tiếng dùng language', () {
    final live = openAiSessionUpdate(keywords: ['Icheon'], noise: 'near_field');
    final input = live['session']['audio']['input'] as Map;
    expect(live['type'], 'session.update');
    expect(live['session']['type'], 'transcription');
    expect(input['format'], {'type': 'audio/pcm', 'rate': 24000});
    expect(input['transcription'], {'model': 'gpt-live-transcribe', 'languages': ['vi', 'ko'], 'keywords': ['Icheon']});
    expect(input.containsKey('turn_detection'), isTrue);
    expect(input['turn_detection'], isNull);
    expect(input['noise_reduction'], {'type': 'near_field'});

    final whisper = openAiSessionUpdate(model: 'gpt-realtime-whisper', delay: 'low', prompt: 'x', mulaw: true);
    final w = whisper['session']['audio']['input'] as Map;
    expect(w['transcription'], {'model': 'gpt-realtime-whisper', 'language': 'vi', 'delay': 'low'});
    expect(w['format'], {'type': 'audio/pcmu'});
    expect(w.containsKey('noise_reduction'), isFalse);
  });

  test('lấy chữ từ kết quả Soniox: chỉ token chốt, bỏ chữ dịch và <end>', () {
    final jsonl = [
      jsonEncode({'t': 0, 'request': {}}),
      jsonEncode({
        'tokens': [
          {'text': 'Xin', 'is_final': true},
          {'text': ' chào', 'is_final': true},
          {'text': '<end>', 'is_final': true},
          {'text': '안녕', 'is_final': true, 'translation_status': 'translation'},
          {'text': ' em', 'is_final': false},
        ]
      }),
      jsonEncode({
        'tokens': [
          {'text': ' em', 'is_final': true},
        ]
      }),
    ].join('\n');
    expect(transcriptFromJsonl(jsonl), 'Xin chào em');
  });

  test('lấy chữ từ kết quả OpenAI: completed thay cho delta, lượt chưa xong thì nối delta', () {
    String ev(String type, String id, Map<String, dynamic> extra) =>
        jsonEncode({'t': 1, 'type': 'conversation.item.input_audio_transcription.$type', 'item_id': id, ...extra});
    final jsonl = [
      ev('delta', 'a', {'delta': 'Xin chà'}),
      ev('delta', 'b', {'delta': '안녕'}),
      ev('completed', 'a', {'transcript': 'Xin chào.'}),
      ev('delta', 'b', {'delta': '하세요'}),
    ].join('\n');
    expect(transcriptFromJsonl(jsonl), 'Xin chào. 안녕하세요');
  });

  test('chuẩn hóa và chấm: bỏ dấu câu, tách số, WER và CER', () {
    expect(normalizeWords('Anh ở Icheon, 3만 원 – 2,000원!'), ['anh', 'ở', 'icheon', '3', '만', '원', '2000', '원']);
    expect(wordErrorRate('mai anh đi Seoul', 'Mai anh đi Seoul.').errors, 0);
    final r = wordErrorRate('mai anh đi seoul', 'mai em đi'); // một từ thay, một từ thiếu
    expect(r.errors, 2);
    expect(r.total, 4);
    expect(charErrorRate('오늘 비가 와', '오늘 비 와').errors, 1);
    expect(wordErrorRate('', '').rate, 0);
  });
}
