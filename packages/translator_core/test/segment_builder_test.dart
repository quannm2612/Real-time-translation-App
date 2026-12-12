// Chuyển từ tests/test_segment_builder.py. Dữ liệu mô phỏng đúng cách Soniox gửi token:
// mảnh nhỏ của từ, tự mang dấu cách ở đầu khi bắt đầu từ mới, và token "<end>".
import 'package:test/test.dart';
import 'package:translator_core/translator_core.dart';

double feed(SegmentBuilder sb, List<String> pieces, double t0, {double step = 0.05, String? language}) {
  var now = t0;
  for (final p in pieces) {
    sb.addToken(SttToken(text: p, isFinal: true, language: language), currentTime: now);
    now += step;
  }
  return now;
}

CompletedSentence? endToken(SegmentBuilder sb, double now) =>
    sb.addToken(const SttToken(text: '', isFinal: true, isEndpoint: true), currentTime: now);

void main() {
  group('Tiếng Hàn', () {
    test('phủ định không bị cắt trước <end>', () {
      final sb = SegmentBuilder(language: 'ko', silenceThresholdMs: 700);
      var now = feed(sb, ['저는', ' 그', ' 제안에', ' 동의'], 1000.0);
      expect(sb.state, SegmentState.accumulating);
      expect(sb.checkSilenceTimeout(currentTime: now + 0.5), isNull);
      now = feed(sb, ['하지', ' 않습니다', '.'], now + 0.5);
      expect(sb.state, SegmentState.awaitingEndpoint);
      expect(sb.checkSilenceTimeout(currentTime: now + 0.3), isNull);
      final done = sb.checkSilenceTimeout(currentTime: now + 0.8);
      expect(done, isNotNull);
      expect(done!.text, '저는 그 제안에 동의하지 않습니다.');
      expect(done.language, 'ko');
      expect(done.isFallbackSplit, isFalse);
    });

    test('liên từ nối vế chặn chốt câu kể cả khi có <end>', () {
      final sb = SegmentBuilder(language: 'ko');
      var now = feed(sb, ['보고서를', ' 검토', '했는데'], 2000.0);
      endToken(sb, now);
      expect(sb.state, SegmentState.accumulating);
      expect(sb.checkSilenceTimeout(currentTime: now + 1.0), isNull);
      now = feed(sb, [' 문제가', ' 없습니다', '.'], now + 1.2);
      final done = sb.checkSilenceTimeout(currentTime: now + 0.8);
      expect(done!.text, '보고서를 검토했는데 문제가 없습니다.');
    });

    test('ngập ngừng ngắn không cắt câu', () {
      final sb = SegmentBuilder(language: 'ko');
      var now = feed(sb, ['내일', ' 회의는'], 3000.0);
      expect(sb.checkSilenceTimeout(currentTime: now + 0.6), isNull);
      now = feed(sb, [' 오전', ' 10', '시로', ' 변경', '되었습니다', '.'], now + 0.6);
      final done = sb.checkSilenceTimeout(currentTime: now + 0.8);
      expect(done!.text, '내일 회의는 오전 10시로 변경되었습니다.');
    });

    test('chữ <end> không bao giờ vào văn bản và chốt câu ngay', () {
      final sb = SegmentBuilder(language: 'ko');
      final now = feed(sb, ['안', '녕', '하', '세', '요', '.', ' 저', '는', ' 마', '이', '클', '이', '에', '요', '.'], 4000.0);
      final done = sb.addToken(const SttToken(text: '<end>', isFinal: true), currentTime: now);
      expect(done, isNotNull);
      expect(done!.text, '안녕하세요. 저는 마이클이에요.');
    });

    test('tắt tùy chọn chốt theo <end> thì chờ im lặng', () {
      final sb = SegmentBuilder(language: 'ko', finalizeOnSttEndpoint: false);
      final now = feed(sb, ['좋', '아', '요', '.'], 4500.0);
      expect(endToken(sb, now), isNull);
      expect(sb.checkSilenceTimeout(currentTime: now + 0.8)!.text, '좋아요.');
    });

    test('câu bỏ dở được gửi đi với cờ chưa trọn câu', () {
      final sb = SegmentBuilder(language: 'ko', abandonTimeoutS: 4.0);
      final now = feed(sb, ['회의를', ' 했는데'], 5000.0);
      expect(sb.checkSilenceTimeout(currentTime: now + 3.0), isNull);
      final done = sb.checkSilenceTimeout(currentTime: now + 4.1);
      expect(done, isNotNull);
      expect(done!.isFallbackSplit, isTrue);
      expect(sb.state, SegmentState.idle);
    });

    test('nói liên tục quá lâu bị cắt câu kèm cờ', () {
      final sb = SegmentBuilder(language: 'ko', maxSentenceDurationS: 20.0);
      CompletedSentence? result;
      const t0 = 6000.0;
      for (var i = 0; i < 30; i++) {
        result = sb.addToken(SttToken(text: ' 단어$i', isFinal: true), currentTime: t0 + i);
        if (result != null) break;
      }
      expect(result, isNotNull);
      expect(result!.isFallbackSplit, isTrue);
      expect(result.durationS, greaterThanOrEqualTo(20.0));
    });

    test('token tạm thời bị bỏ qua', () {
      final sb = SegmentBuilder(language: 'ko');
      expect(sb.addToken(const SttToken(text: '임시', isFinal: false), currentTime: 1.0), isNull);
      expect(sb.currentText, '');
    });
  });

  group('Tiếng Việt', () {
    test('chờ dấu câu hoặc <end>', () {
      final sb = SegmentBuilder(language: 'vi');
      var now = feed(sb, ['Chúng', ' tôi', ' sẽ', ' giao', ' hàng'], 7000.0);
      expect(sb.state, SegmentState.accumulating);
      expect(sb.checkSilenceTimeout(currentTime: now + 1.0), isNull);
      now = feed(sb, [' vào', ' thứ', ' Hai', '.'], now + 1.0);
      final done = sb.checkSilenceTimeout(currentTime: now + 0.8);
      expect(done!.text, 'Chúng tôi sẽ giao hàng vào thứ Hai.');
      expect(done.language, 'vi');
    });

    test('<end> chốt câu ngay', () {
      final sb = SegmentBuilder(language: 'vi');
      final now = feed(sb, ['Được', ' rồi', ' anh'], 8000.0);
      final done = endToken(sb, now);
      expect(done, isNotNull);
      expect(done!.text, 'Được rồi anh');
      expect(done.speechEndTime, now);
    });

    test('quy tắc liên từ tiếng Hàn không áp dụng cho tiếng Việt', () {
      final sb = SegmentBuilder(language: 'vi');
      final now = feed(sb, ['Tôi', ' đồng', ' ý'], 9000.0);
      expect(endToken(sb, now), isNotNull);
    });
  });

  group('Tự nhận diện', () {
    test('đổi ngôn ngữ thì chốt câu trước đó', () {
      final sb = SegmentBuilder(language: 'auto');
      var now = feed(sb, ['네', ',', ' 좋아요', '.'], 10000.0, language: 'ko');
      final done = sb.addToken(const SttToken(text: 'Vâng', isFinal: true, language: 'vi'), currentTime: now + 0.1);
      expect(done, isNotNull);
      expect(done!.text, '네, 좋아요.');
      expect(done.language, 'ko');
      now = feed(sb, [' cảm', ' ơn', '.'], now + 0.2, language: 'vi');
      final second = sb.checkSilenceTimeout(currentTime: now + 0.8);
      expect(second!.text, 'Vâng cảm ơn.');
      expect(second.language, 'vi');
    });

    test('ngôn ngữ theo đa số, và "unknown" khi rỗng', () {
      final sb = SegmentBuilder(language: 'auto');
      feed(sb, ['Hello', ' world', '.'], 11000.0, language: 'en');
      expect(sb.currentLanguage(), 'en');
      sb.reset();
      expect(sb.currentLanguage(), 'unknown');
    });
  });

  test('flush trả phần còn lại với cờ chưa trọn câu', () {
    final sb = SegmentBuilder(language: 'ko');
    feed(sb, ['그래서', ' 우리는'], 12000.0);
    final leftover = sb.flush(currentTime: 12001.0);
    expect(leftover!.text, '그래서 우리는');
    expect(leftover.isFallbackSplit, isTrue);
    expect(sb.flush(), isNull);
  });
}
