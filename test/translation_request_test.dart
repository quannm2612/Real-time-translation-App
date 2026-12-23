import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kovi_talk/translation/model_translators.dart';
import 'package:kovi_talk/translation/translation_request.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:translator_core/translator_core.dart';

/// Model giả trả về đúng chuỗi cho trước (đã qua bước lấy phần trong thẻ, giống model thật).
class ReplyTranslator implements ModelTranslator {
  @override
  final String model;
  @override
  String get provider => 'openai';
  final String raw;
  int calls = 0;

  ReplyTranslator(this.model, this.raw);

  @override
  String get displayName => 'Fake · $model';

  @override
  TranslationCall start(String userMessage, {void Function(String text)? onPartial}) {
    calls++;
    final text = extractTranslation(raw);
    return TranslationCall(Future.value(), Future.value(TranslationOutput(text: text, latencyMs: 1)), () {});
  }

  @override
  Future<List<ModelInfo>> listModels() async => const [];

  @override
  void close() {}
}

const String leaked = '감사합니다 would be 합니다체, so avoid. Need 해요체: "정말 감사해요" — the source "Dạ, thật là cảm ơn cô" '
    'addresses a female teacher/superior "cô". Translation: "네, 정말 감사해요." Keep it simple. I\'ll go with 네, 정말 감사해요.';

void main() {
  test('yêu cầu dịch có thẻ <dich>', () {
    final m = buildTranslationMessage('Dạ, thật là cảm ơn cô.', 'vi', 'ko');
    expect(m, contains('<text>\nDạ, thật là cảm ơn cô.\n</text>'));
    expect(m, contains('<dich>'));
  });

  test('chỉ lấy phần trong thẻ, bỏ lời suy nghĩ bên ngoài', () {
    expect(extractTranslation('Hmm, 해요체 thì… <dich>네, 정말 감사해요.</dich> xong'), '네, 정말 감사해요.');
    expect(extractTranslation('Xin chào.'), 'Xin chào.');
    // Đang về dần: chưa thấy thẻ mở thì chưa hiện gì; thẻ đóng về dở không hiện ra
    expect(extractTranslation('Let me think about', partial: true), '');
    expect(extractTranslation('<dich>네, 정말</di', partial: true), '네, 정말');
  });

  test('nhận ra bản dịch kèm lời giải thích', () {
    expect(suspiciousTranslation('Dạ, thật là cảm ơn cô.', leaked, 'ko'), isNotNull);
    expect(suspiciousTranslation('Dạ, thật là cảm ơn cô.', '네, 정말 감사해요.', 'ko'), isNull);
    expect(suspiciousTranslation('JLPT 시험장이 여기 아니에요?', 'Đây không phải là địa điểm thi JLPT sao?', 'vi'), isNull);
    expect(suspiciousTranslation('네.', 'Vâng. This would be the polite form, I\'ll go with it.', 'vi'), isNotNull);
  });

  test('bản dịch hỏng → tự chuyển sang model dự phòng', () async {
    final bad = ReplyTranslator('bad', leaked);
    final good = ReplyTranslator('good', '<dich>네, 정말 감사해요.</dich>');
    final router = TranslationRouter(primary: bad, fallback: good);
    final r = await router.translate(
      'x',
      validate: (t) => suspiciousTranslation('Dạ, thật là cảm ơn cô.', t, 'ko'),
    );
    expect(r.text, '네, 정말 감사해요.');
    expect(r.usedFallback, isTrue);
  });
}
