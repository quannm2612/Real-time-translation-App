// BẢN 5.32: thêm model dịch Gemini và Soniox dịch thẳng từ giọng nói (4 lựa chọn: Soniox, Claude, ChatGPT, Gemini).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kovi_talk/pipeline/caption.dart';
import 'package:kovi_talk/pipeline/host_pipeline.dart';
import 'package:kovi_talk/pipeline/soniox_translation.dart';
import 'package:kovi_talk/settings/app_settings.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:kovi_talk/stt/stt_source.dart';
import 'package:kovi_talk/translation/model_translators.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:test/test.dart';
import 'package:translator_core/translator_core.dart';

import 'stt_translation_test.dart' show FakeStt, FakeTranslator;

/// Micro giả có kèm chữ dịch (như Soniox bật dịch).
class TrStt extends FakeStt implements SttTranslationSource {
  final StreamController<SttToken> _tr = StreamController<SttToken>.broadcast();
  @override
  Stream<SttToken> get translations => _tr.stream;
  void tr(String text, {bool isFinal = true, String lang = 'ko'}) =>
      _tr.add(SttToken(text: text, isFinal: isFinal, language: lang));
}

class LocalGemini extends GeminiTranslator {
  final Uri url;
  LocalGemini(this.url, String model, {super.thinkingMode}) : super('k', model);
  @override
  Uri get endpoint => url;
}

SttToken fin(String t) => SttToken(text: t, isFinal: true, language: 'ko');
Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  setUp(() {
    SonioxTranslationCollector.quiet = const Duration(milliseconds: 120);
    SonioxTranslationCollector.stall = const Duration(milliseconds: 300);
    SonioxTranslationCollector.maxWait = const Duration(milliseconds: 600);
    SonioxTranslationCollector.ignoredWait = const Duration(milliseconds: 250);
    SonioxTranslationCollector.giveUpWhenNext = const Duration(milliseconds: 400);
  });

  group('Soniox: tách chữ dịch', () {
    test('chữ dịch không lẫn vào chữ gốc; dấu hết đoạn của chữ dịch không thành dấu hết câu', () {
      final m = parseSonioxMessage({
        'tokens': [
          {'text': 'Xin', 'is_final': true, 'language': 'vi', 'translation_status': 'original'},
          {'text': ' chào', 'is_final': true, 'language': 'vi', 'translation_status': 'original'},
          {'text': '안녕', 'is_final': true, 'language': 'ko', 'translation_status': 'translation', 'source_language': 'vi'},
          {'text': '하세요<end>', 'is_final': true, 'language': 'ko', 'translation_status': 'translation'},
          {'text': ' anh', 'is_final': false, 'language': 'vi', 'translation_status': 'original'},
          {'text': ' 형', 'is_final': false, 'language': 'ko', 'translation_status': 'translation'},
          {'text': 'hello', 'is_final': true, 'language': 'en', 'translation_status': 'none'},
        ],
      });
      expect([for (final t in m.finalTokens) t.text], ['Xin', ' chào', 'hello']);
      expect(m.finalTokens.any((t) => t.isEndpoint), isFalse);
      expect(m.partialToken?.text, ' anh');
      expect([for (final t in m.translationFinals) t.isEndpoint ? '|' : t.text], ['안녕', '하세요', '|']);
      expect(m.translationPartial?.text, ' 형');
    });

    test('không bật dịch: như cũ, chữ dịch đang nghe rỗng', () {
      final m = parseSonioxMessage({
        'tokens': [
          {'text': 'Xin', 'is_final': true, 'language': 'vi'},
        ],
      });
      expect(m.finalTokens.single.text, 'Xin');
      expect(m.translationFinals, isEmpty);
      expect(m.translationPartial?.text, '');
    });

    test('cấu hình: một chiều theo micro, hai chiều cho micro chung; mọi nấc lùi đều giữ phần dịch', () {
      expect(sonioxTranslationConfig(target: 'ko'), {'type': 'one_way', 'target_language': 'ko'});
      expect(sonioxTranslationConfig(), {'type': 'two_way', 'language_a': 'vi', 'language_b': 'ko'});
      final ladder = buildSonioxRequestLadder(languageHints: ['vi'], translation: sonioxTranslationConfig(target: 'ko'));
      expect([for (final r in ladder) r['translation']], everyElement({'type': 'one_way', 'target_language': 'ko'}));
      expect(buildSonioxStartRequest().containsKey('translation'), isFalse);
    });
  });

  group('Soniox: gán chữ dịch cho từng câu', () {
    test('chữ dịch tới sau khi câu đã chốt → chờ đủ rồi lấy; hiện dần trong lúc chờ', () async {
      final c = SonioxTranslationCollector();
      final seen = <String>[];
      final f = c.claim(moreComing: () => false, onProgress: seen.add);
      await wait(30);
      c.add(fin('안녕'));
      c.add(const SttToken(text: '하세', isFinal: false));
      await wait(30);
      c.add(fin('하세요.'));
      expect(await f, '안녕하세요.');
      expect(seen, containsAll(['안녕하세', '안녕하세요.']));
    });

    test('hai câu trong một lượt nói: câu đầu chỉ lấy câu dịch đầu', () async {
      final c = SonioxTranslationCollector();
      c.add(fin('안녕하세요. '));
      c.add(fin('반가워요.'));
      var talking = true;
      final first = c.claim(moreComing: () => talking);
      final second = c.claim(moreComing: () => false);
      expect(await first, '안녕하세요.');
      talking = false;
      expect(await second, '반가워요.');
    });

    test('Soniox không dịch → null sau thời gian chờ; câu sau không bị kẹt', () async {
      final c = SonioxTranslationCollector();
      final w = Stopwatch()..start();
      expect(await c.claim(moreComing: () => false), isNull);
      expect(w.elapsedMilliseconds, lessThan(900));
      final b = c.claim(moreComing: () => false);
      c.add(fin('네.'));
      expect(await b, '네.');
    });

    test('câu bị bỏ qua (nhiễu, tiếng người kia) dọn phần dịch của nó, chờ ngắn', () async {
      final c = SonioxTranslationCollector();
      final w = Stopwatch()..start();
      expect(await c.claim(moreComing: () => false, ignored: true), isNull);
      expect(w.elapsedMilliseconds, lessThan(400));
      c.add(fin('잡음.'));
      expect(await c.claim(moreComing: () => false, ignored: true), '잡음.');
      c.add(fin('진짜 문장.'));
      expect(await c.claim(moreComing: () => false), '진짜 문장.');
    });

    test('câu chưa có chữ dịch nào mà câu sau đã chốt → thôi chờ, không lấy bản dịch của câu sau', () async {
      final c = SonioxTranslationCollector();
      final a = c.claim(moreComing: () => false);
      await wait(150);
      final b = c.claim(moreComing: () => false);
      await wait(350); // a đã chờ 500 ms > 400 ms
      c.add(fin('두 번째 문장.'));
      expect(await a, isNull);
      expect(await b, '두 번째 문장.');
    });

    test('chữ dịch không có dấu hết câu → lấy sau khi ngừng ra chữ', () async {
      final c = SonioxTranslationCollector();
      c.add(fin('알겠어'));
      final w = Stopwatch()..start();
      expect(await c.claim(moreComing: () => false), '알겠어');
      expect(w.elapsedMilliseconds, lessThan(550));
    });
  });

  group('HostPipeline với Soniox dịch thẳng', () {
    late TrStt host;
    late List<Caption> captions;
    HostPipeline make({TranslationRouter? router}) {
      captions = [];
      return HostPipeline(
        settings: AppSettings(primaryProvider: 'soniox', sonioxKey: 'k'),
        onCaption: captions.add,
        onLive: (a, b) {},
        onChanged: () {},
        sttFactory: (speaker, own) => speaker == 'host' ? (host = TrStt()) : TrStt(),
        routerOverride: router,
      )..start();
    }

    Caption last() => {for (final c in captions) c.id: c}.values.last;

    test('dùng chữ dịch của Soniox, không gọi model chữ', () async {
      final fallback = FakeTranslator('du-phong', reply: 'DỰ PHÒNG');
      final p = make(router: TranslationRouter(primary: fallback));
      host
        ..say('Xin chào anh.', 'vi')
        ..end();
      await wait(20);
      host.tr('안녕하세요 ');
      host.tr('형.');
      await wait(400);
      final c = last();
      expect(c.isFinal, isTrue);
      expect(c.translatedText, '안녕하세요 형.');
      expect(c.modelName, 'Soniox');
      expect(c.targetLang, 'ko');
      expect(fallback.calls, 0);
      await p.stop();
    });

    test('Soniox bỏ sót câu → model dự phòng dịch bù', () async {
      final fallback = FakeTranslator('du-phong', reply: 'DỰ PHÒNG');
      final p = make(router: TranslationRouter(primary: fallback));
      host
        ..say('Câu này Soniox không dịch.', 'vi')
        ..end();
      await wait(1000);
      final c = last();
      expect(c.translatedText, 'DỰ PHÒNG');
      expect(c.usedFallback, isTrue);
      expect(fallback.calls, 1);
      await p.stop();
    });

    test('một máy, tự động: câu Hàn không được Soniox dịch không nhận nhầm bản dịch tiếng Hàn của câu Việt nói sau',
        () async {
      captions = [];
      final p = HostPipeline(
        settings: AppSettings(primaryProvider: 'soniox', sonioxKey: 'k'),
        onCaption: captions.add,
        onLive: (a, b) {},
        onChanged: () {},
        autoLanguage: true,
        sttFactory: (speaker, own) => host = TrStt(),
        routerOverride: TranslationRouter(primary: FakeTranslator('du-phong', reply: 'DỰ PHÒNG')),
      )..start();
      host
        ..say('배고파.', 'ko')
        ..end();
      await wait(100);
      host
        ..say('Ăn gì?', 'vi')
        ..end();
      await wait(20);
      host.tr('뭐 먹을래?');
      await wait(1200);
      final all = {for (final c in captions) c.id: c}.values.toList();
      final ko = all.firstWhere((c) => c.sourceText == '배고파.');
      final vi = all.firstWhere((c) => c.sourceText == 'Ăn gì?');
      expect(vi.translatedText, '뭐 먹을래?');
      expect(vi.modelName, 'Soniox');
      expect(ko.translatedText, 'DỰ PHÒNG', reason: 'không được là "뭐 먹을래?"');
      await p.stop();
    });

    test('không có model dự phòng → báo lỗi câu đó, phiên vẫn chạy', () async {
      final p = make();
      expect(p.warnings, isEmpty);
      host
        ..say('Câu một.', 'vi')
        ..end();
      await wait(900);
      expect(last().flags, contains('translation_error'));
      host
        ..say('Câu hai.', 'vi')
        ..end();
      await wait(20);
      host.tr('두 번째.');
      await wait(400);
      expect(last().translatedText, '두 번째.');
      await p.stop();
    });
  });

  group('Gemini', () {
    test('mức suy nghĩ theo đời model', () {
      List<Object?> l(String m, String mode) => geminiThinkingLadder(m, mode);
      expect(l('gemini-3.5-flash-lite', 'off').first, {'thinkingLevel': 'MINIMAL'});
      expect(l('gemini-3.8-flash', 'off').first, {'thinkingLevel': 'LOW'});
      expect(l('gemini-4-hydrogen', 'off').first, {'thinkingLevel': 'LOW'});
      expect(l('gemini-3.1-pro-preview', 'off').first, {'thinkingLevel': 'LOW'});
      expect(l('gemini-2.5-flash', 'off').first, {'thinkingBudget': 0});
      expect(l('gemini-3.5-flash-lite', 'low').first, {'thinkingLevel': 'LOW'});
      expect(l('gemini-3.5-flash-lite', 'default'), [null]);
      for (final m in ['gemini-3.5-flash-lite', 'gemini-4-neon', 'gemini-2.5-flash', 'la']) {
        expect(l(m, 'off').last, isNull, reason: 'luôn có nấc cuối không gửi gì');
      }
    });

    test('yêu cầu: lời dặn hệ thống, câu cần dịch, không gửi temperature', () {
      final b = GeminiTranslator('k', 'gemini-3.5-flash-lite', thinkingMode: 'off').body('xin chào');
      expect(jsonEncode(b), isNot(contains('temperature')));
      expect(((b['contents'] as List).single as Map)['parts'], [
        {'text': 'xin chào'},
      ]);
      expect((b['generationConfig'] as Map)['thinkingConfig'], {'thinkingLevel': 'MINIMAL'});
      expect(GeminiTranslator('k', 'models/gemini-x').endpoint.path, '/v1beta/models/gemini-x:streamGenerateContent');
      expect(GeminiTranslator('k', 'gemini-x').headers, {'x-goog-api-key': 'k'});
    });

    test('đọc luồng trả về: bỏ phần suy nghĩ, ghi nhận bị cắt, lỗi giữa chừng', () {
      final g = GeminiTranslator('k', 'gemini-x');
      var cut = false;
      String? ev(Map<String, Object?> m) => g.onEvent(null, jsonEncode(m), () => cut = true);
      expect(
          ev({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {'text': 'nghĩ…', 'thought': true},
                    {'text': '<dich>Xin'},
                  ],
                },
              },
            ],
          }),
          '<dich>Xin');
      expect(
          ev({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {'text': ' chào'},
                  ],
                },
                'finishReason': 'MAX_TOKENS',
              },
            ],
          }),
          ' chào');
      expect(cut, isTrue);
      expect(() => ev({'candidates': [{'finishReason': 'SAFETY'}]}), throwsA(isA<TranslationError>()));
      expect(
          () => ev({
                'error': {'code': 429, 'message': 'x', 'status': 'RESOURCE_EXHAUSTED'},
              }),
          throwsA(isA<TranslationError>().having((e) => e.fatal, 'fatal', isFalse)));
    });

    test('phân loại lỗi', () {
      final g = GeminiTranslator('k', 'gemini-x');
      expect(g.classify(400, '{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT"}}').fatal, isTrue);
      expect(g.classify(404, '{}').message, contains('Sai tên model'));
      expect(g.classify(429, '{"error":{"message":"Resource exhausted"}}').fatal, isFalse);
      expect(g.classify(429, '{"error":{"message":"Quota exceeded, limit: 0"}}').fatal, isTrue);
      // Lời báo thật của Google (19/12): gói miễn phí quá 15 câu / phút, có cả chữ "billing" → vẫn là tạm thời.
      const perMinute = '{"error":{"code":429,"message":"You exceeded your current quota, please check your plan and '
          'billing details. * Quota exceeded for metric: generativelanguage.googleapis.com/'
          'generate_content_free_tier_requests, limit: 15, model: gemini-3.5-flash-lite","status":"RESOURCE_EXHAUSTED",'
          '"details":[{"violations":[{"quotaId":"GenerateRequestsPerMinutePerProjectPerModel-FreeTier"}]}]}}';
      expect(g.classify(429, perMinute).fatal, isFalse);
      expect(g.classify(429, perMinute).message, contains('mỗi phút'));
      expect(g.classify(429, perMinute.replaceAll('PerMinute', 'PerDay')).fatal, isTrue);
      expect(g.classify(503, '{}').fatal, isFalse);
    });

    test('model không nhận mức suy nghĩ (400) → lùi nấc, dịch tiếp; câu sau không thử lại', () async {
      final bodies = <Map<String, dynamic>>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final b = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
        bodies.add(b);
        final level = ((b['generationConfig'] as Map)['thinkingConfig'] as Map?)?['thinkingLevel'];
        if (level == 'MINIMAL') {
          req.response.statusCode = 400;
          req.response.write('{"error":{"code":400,"message":"thinking_level MINIMAL is not supported","status":"INVALID_ARGUMENT"}}');
        } else {
          req.response.headers.set('Content-Type', 'text/event-stream; charset=utf-8');
          req.response.write('data: ${jsonEncode({
                'candidates': [
                  {
                    'content': {
                      'parts': [
                        {'text': '<dich>Chào</dich>'},
                      ],
                    },
                    'finishReason': 'STOP',
                  },
                ],
              })}\r\n\r\n');
        }
        await req.response.close();
      });
      final t = LocalGemini(Uri.parse('http://127.0.0.1:${server.port}/'), 'gemini-3.6-flash-v532', thinkingMode: 'off');
      expect((await t.start('a').result).text, 'Chào');
      expect((await t.start('b').result).text, 'Chào');
      expect([for (final b in bodies) ((b['generationConfig'] as Map)['thinkingConfig'] as Map?)?['thinkingLevel']],
          ['MINIMAL', 'LOW', 'LOW']);
      t.close();
      await server.close(force: true);
    });
  });

  group('Cài đặt', () {
    test('Soniox dịch thẳng không cần key model chữ; dự phòng không thể là Soniox', () {
      final s = AppSettings(primaryProvider: 'soniox', sonioxKey: 'k', primaryModel: '');
      expect(s.missingSetup, isNull);
      expect(s.sonioxTranslates, isTrue);
      expect(s.primaryLabel, contains('Soniox'));
      expect(AppSettings(sonioxKey: 'k', primaryProvider: 'gemini', primaryModel: 'gemini-x').missingSetup,
          contains('Google (Gemini)'));
      final g = AppSettings(sonioxKey: 'k', primaryProvider: 'gemini', primaryModel: 'gemini-x', geminiKey: 'g');
      expect(g.missingSetup, isNull);
      expect(g.keyFor('gemini'), 'g');
      expect(
          AppSettings(fallbackEnabled: true, fallbackProvider: 'soniox', fallbackModel: 'x', sonioxKey: 'k').fallbackUsable,
          isFalse);
      expect(createTranslator('gemini', 'g', 'gemini-x'), isA<GeminiTranslator>());
      expect(translationProviders, ['soniox', 'anthropic', 'openai', 'gemini']);
    });
  });
}
