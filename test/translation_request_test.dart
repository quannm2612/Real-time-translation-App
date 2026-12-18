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
  final bool truncated;
  int calls = 0;

  ReplyTranslator(this.model, this.raw, {this.truncated = false});

  @override
  String get displayName => 'Fake · $model';

  @override
  TranslationCall start(String userMessage, {void Function(String text)? onPartial}) {
    calls++;
    final text = extractTranslation(raw);
    return TranslationCall(
        Future.value(), Future.value(TranslationOutput(text: text, latencyMs: 1, truncated: truncated)), () {});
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

  group('dịch lại một lần khi bản dịch bị cắt / con số lệch (5.33)', () {
    String? recheck(TranslationOutput o) =>
        o.truncated ? 'bị cắt' : (o.text.contains('20') ? 'con số không khớp' : null);

    test('model chính trả bản bị cắt → dùng model dự phòng', () async {
      final cut = ReplyTranslator('cut', '<dich>Ngày mai không được giao hàng</dich>', truncated: true);
      final good = ReplyTranslator('good', '<dich>Ngày mai không được giao hàng trước khi kiểm tra.</dich>');
      final r = await TranslationRouter(primary: cut, fallback: good).translate('x', recheck: recheck);
      expect(r.text, 'Ngày mai không được giao hàng trước khi kiểm tra.');
      expect(r.truncated, isFalse);
      expect(r.usedFallback, isTrue);
    });

    test('không có model dự phòng → thử lại model chính đúng một lần', () async {
      final wrong = ReplyTranslator('wrong', '<dich>Có 20 người</dich>');
      final r = await TranslationRouter(primary: wrong, retryDelay: Duration.zero).translate('x', recheck: recheck);
      expect(wrong.calls, 2);
      expect(r.text, 'Có 20 người', reason: 'lần cuối vẫn lệch: giữ bản dịch để hiện chữ, không báo lỗi');
    });

    test('cả hai model đều lệch → trả bản của model dự phòng, không báo lỗi', () async {
      final a = ReplyTranslator('a', '<dich>Có 20 người</dich>');
      final b = ReplyTranslator('b', '<dich>20 người</dich>');
      final r = await TranslationRouter(primary: a, fallback: b).translate('x', recheck: recheck);
      expect(r.text, '20 người');
      expect([a.calls, b.calls], [1, 1]);
    });

    test('bản dịch ổn → chỉ gọi một lần', () async {
      final ok = ReplyTranslator('ok', '<dich>Có hai người</dich>');
      final fb = ReplyTranslator('fb', '<dich>x</dich>');
      await TranslationRouter(primary: ok, fallback: fb).translate('x', recheck: recheck);
      expect([ok.calls, fb.calls], [1, 0]);
    });
  });
}
