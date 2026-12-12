// Chuyển từ tests/test_transcript_logger_and_config.py (phần cài đặt sẽ làm lại cho Android ở Bước 6).
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:translator_core/translator_core.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('transcript_test'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('ghi .jsonl và xuất .md', () {
    final logger = TranscriptLogger(tmp.path, enabled: true);
    logger.write(SubtitleItem(
      sentenceId: 'a', order: 1, streamId: 'loopback', speaker: 'Đối tác',
      sourceLang: 'ko', targetLang: 'vi', sourceText: '안녕하세요', translatedText: 'Xin chào', latencyMs: 10.0,
    ));
    logger.write(SubtitleItem(
      sentenceId: 'b', order: 2, streamId: 'microphone', speaker: 'Tôi',
      sourceLang: 'vi', targetLang: 'ko', sourceText: 'Cảm ơn',
      flags: ['translation_error'], errorMessage: 'lỗi mạng',
    ));
    final mdPath = logger.close();
    final lines = File(logger.jsonlPath).readAsLinesSync();
    expect((jsonDecode(lines[0]) as Map)['translated_text'], 'Xin chào');
    final md = File(mdPath!).readAsStringSync();
    expect(md, contains('Đối tác · KO→VI'));
    expect(md, contains('> 안녕하세요'));
    expect(md, contains('Chưa dịch'));
  });

  test('tắt lưu thì không ghi gì', () {
    final dir = '${tmp.path}${Platform.pathSeparator}logs';
    final logger = TranscriptLogger(dir, enabled: false);
    logger.write(SubtitleItem(
      sentenceId: 'a', order: 1, streamId: 'loopback', speaker: 'Đối tác',
      sourceLang: 'ko', targetLang: 'vi', sourceText: 'x', translatedText: 'y',
    ));
    expect(logger.close(), isNull);
    expect(Directory(dir).existsSync(), isFalse);
  });
}
