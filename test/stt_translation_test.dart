import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kovi_talk/pipeline/caption.dart';
import 'package:kovi_talk/pipeline/host_pipeline.dart';
import 'package:kovi_talk/pipeline/speaker_stream.dart';
import 'package:kovi_talk/settings/app_settings.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:kovi_talk/stt/stt_source.dart';
import 'package:kovi_talk/translation/model_translators.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:translator_core/translator_core.dart';

// ------------------------------------------------------------------ nguồn STT giả
class FakeStt implements SttSource {
  final StreamController<SttToken> _tokens = StreamController<SttToken>.broadcast();
  final StreamController<String> _status = StreamController<String>.broadcast();
  int audioChunks = 0;
  int finalizeCalls = 0;

  @override
  Stream<SttToken> get tokens => _tokens.stream;
  @override
  Stream<String> get status => _status.stream;
  @override
  void start() => _status.add('connected');
  @override
  void sendAudio(Uint8List pcm) => audioChunks++;
  @override
  void finalize() => finalizeCalls++;
  @override
  Future<void> stop() async {}

  void say(String text, String lang) => _tokens.add(SttToken(text: text, isFinal: true, language: lang));
  void end() => _tokens.add(const SttToken(text: '', isFinal: true, isEndpoint: true));
}

// ------------------------------------------------------------------ model dịch giả
class FakeTranslator implements ModelTranslator {
  @override
  final String provider;
  @override
  final String model;
  final Duration firstDelay;
  final TranslationError? error;
  final String reply;
  int calls = 0;

  /// Số lần đầu bị lỗi tạm thời (giả lập mất mạng)
  int failTimes;
  String? lastMessage;

  FakeTranslator(
    this.model, {
    this.provider = 'anthropic',
    this.firstDelay = Duration.zero,
    this.error,
    this.reply = 'OK',
    this.failTimes = 0,
  });

  @override
  String get displayName => 'Fake · $model';

  @override
  TranslationCall start(String userMessage, {void Function(String text)? onPartial}) {
    calls++;
    lastMessage = userMessage;
    final transient = failTimes > 0;
    if (transient) failTimes--;
    final first = Completer<void>();
    final done = Completer<TranslationOutput>();
    var aborted = false;
    Future<void>.delayed(firstDelay, () {
      if (aborted) return;
      final err = error ?? (transient ? TranslationError('mất mạng') : null);
      if (err != null) {
        first.completeError(err);
        done.completeError(err);
        return;
      }
      first.complete();
      onPartial?.call(reply);
      done.complete(TranslationOutput(text: reply, latencyMs: 1));
    });
    unawaited(first.future.catchError((Object _) {}));
    unawaited(done.future.then((_) {}, onError: (Object _) {}));
    return TranslationCall(first.future, done.future, () {
      aborted = true;
      if (!first.isCompleted) first.completeError(TranslationError('Đã hủy'));
      if (!done.isCompleted) done.completeError(TranslationError('Đã hủy'));
    });
  }

  @override
  Future<List<ModelInfo>> listModels() async => const [];

  @override
  void close() {}
}

Future<void> settle([int ms = 50]) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  group('Soniox', () {
    test('tách token final, tạm thời, <end> và <fin>', () {
      final m = parseSonioxMessage({
        'tokens': [
          {'text': 'Xin', 'is_final': true, 'language': 'vi', 'start_ms': 0, 'end_ms': 200},
          {'text': ' chào', 'is_final': true, 'language': 'vi'},
          {'text': '<end>', 'is_final': true},
          {'text': '<fin>', 'is_final': true},
          {'text': ' anh', 'is_final': false, 'language': 'vi'},
          {'text': '<end>', 'is_final': false},
        ],
      });
      expect(m.finalTokens.map((t) => t.text), ['Xin', ' chào', '', '']);
      expect(m.finalTokens[2].isEndpoint, isTrue);
      expect(m.finalTokens[3].isEndpoint, isTrue);
      expect(m.finalTokens[0].language, 'vi');
      expect(m.partialToken!.text, ' anh');
    });

    test('lỗi 401 được nhận ra', () {
      final m = parseSonioxMessage({'error_code': 401, 'error_type': 'unauthenticated', 'error_message': 'bad key'});
      expect(m.errorCode, 401);
      expect(sonioxNonRetryableCodes.contains(m.errorCode), isTrue);
    });

    test('gói cấu hình: gợi ý cả hai ngôn ngữ và bật tự nhận diện', () {
      final r = buildSonioxStartRequest(languageHints: ['vi', 'ko'], endpointPreset: 'fast');
      expect(r['language_hints'], ['vi', 'ko']);
      expect(r['enable_language_identification'], true);
      expect(r['model'], 'stt-rt-v6');
      expect(r['endpoint_latency_adjustment_level'], 2);
      expect(r.containsKey('api_key'), isFalse);
    });
  });

  group('SSE và phản hồi của Claude / GPT', () {
    test('ghép đúng sự kiện bị cắt giữa chừng', () {
      final p = SseParser();
      final events = [
        ...p.add('event: content_block_delta\ndata: {"type":"content_bl'),
        ...p.add('ock_delta","delta":{"type":"text_delta","text":"안"}}\n\n'),
        ...p.add('data: [DONE]\r\n\r\n'),
      ];
      expect(events.length, 2);
      expect(events[0].$1, 'content_block_delta');
      expect(events[1].$2, '[DONE]');
    });

    test('Claude: lấy chữ, nhận cờ bị cắt, lỗi quá tải là lỗi tạm thời', () {
      final t = AnthropicTranslator('k', 'claude-haiku-5-5');
      var truncated = false;
      expect(t.onEvent('content_block_delta', '{"type":"content_block_delta","delta":{"type":"text_delta","text":"Xin"}}', () {}), 'Xin');
      t.onEvent('message_delta', '{"type":"message_delta","delta":{"stop_reason":"max_tokens"}}', () => truncated = true);
      expect(truncated, isTrue);
      expect(
        () => t.onEvent('error', '{"type":"error","error":{"type":"overloaded_error","message":"busy"}}', () {}),
        throwsA(isA<TranslationError>().having((e) => e.fatal, 'fatal', isFalse)),
      );
      expect(t.classify(401, '{}').fatal, isTrue);
      expect(t.classify(529, '{}').fatal, isFalse);
      t.close();
    });

    test('GPT: lấy chữ, bỏ qua [DONE], tự hạ mức suy luận khi model không nhận', () {
      final t = OpenAITranslator('k', 'test-model-${DateTime.now().microsecondsSinceEpoch}');
      expect(t.onEvent(null, '{"choices":[{"delta":{"content":"안녕"},"finish_reason":null}]}', () {}), '안녕');
      expect(t.onEvent(null, '[DONE]', () {}), isNull);
      expect(t.body('x')['reasoning_effort'], 'none');
      expect(t.adjustAfterError(400, '{"error":{"message":"Unsupported value: reasoning_effort"}}'), isTrue);
      expect(t.body('x')['reasoning_effort'], 'minimal');
      expect(t.adjustAfterError(500, 'reasoning_effort'), isFalse);
      expect(t.classify(401, '{}').fatal, isTrue);
      expect(t.classify(429, '{"error":{"message":"Rate limit"}}').fatal, isFalse);
      t.close();
    });
  });

  group('Chuyển model dự phòng', () {
    test('model chính quá chậm → dùng model dự phòng', () async {
      final slow = FakeTranslator('slow', firstDelay: const Duration(seconds: 2));
      final fast = FakeTranslator('fast', provider: 'openai', reply: 'nhanh');
      final r = TranslationRouter(primary: slow, fallback: fast, firstTokenTimeout: const Duration(milliseconds: 200));
      final out = await r.translate('x');
      expect(out.text, 'nhanh');
      expect(out.usedFallback, isTrue);
    });

    test('model chính lỗi fatal → bỏ qua ở các câu sau', () async {
      final bad = FakeTranslator('bad', error: TranslationError('sai key', fatal: true));
      final good = FakeTranslator('good', reply: 'tốt');
      final fatals = <String>[];
      final r = TranslationRouter(primary: bad, fallback: good, onFatal: fatals.add);
      expect((await r.translate('1')).text, 'tốt');
      expect((await r.translate('2')).text, 'tốt');
      expect(bad.calls, 1);
      expect(fatals.length, 1);
    });

    test('chỉ có một model, lỗi tạm thời → thử lại một lần', () async {
      final flaky = FakeTranslator('flaky', error: TranslationError('mạng'));
      final r = TranslationRouter(primary: flaky, retryDelay: Duration.zero);
      await expectLater(r.translate('x'), throwsA(isA<TranslationError>()));
      expect(flaky.calls, 2);
    });
  });

  group('Nhận dạng theo người nói', () {
    test('chốt câu khi Soniox báo hết câu', () async {
      final stt = FakeStt();
      final sentences = <CompletedSentence>[];
      final s = SpeakerStream(speaker: 'host', ownLanguage: 'vi', stt: stt, onSentence: sentences.add, onLive: (_) {}, onStatus: (_) {})
        ..start();
      stt
        ..say('Tôi', 'vi')
        ..say(' đồng', 'vi')
        ..say(' ý.', 'vi')
        ..end();
      await settle();
      expect(sentences.single.text, 'Tôi đồng ý.');
      expect(sentences.single.language, 'vi');
      await s.stop();
    });

    test('Giữ để nói: chỉ gửi âm thanh khi giữ, buông thì finalize và chốt cả câu', () async {
      final stt = FakeStt();
      final sentences = <CompletedSentence>[];
      final s = SpeakerStream(
        speaker: 'guest',
        ownLanguage: 'ko',
        stt: stt,
        onSentence: sentences.add,
        onLive: (_) {},
        onStatus: (_) {},
        pttTail: const Duration(milliseconds: 20),
      )..start();
      s.setPushToTalk(true);
      s.addAudio(Uint8List(10));
      expect(stt.audioChunks, 0);
      s.press();
      s.addAudio(Uint8List(10));
      expect(stt.audioChunks, 1);
      stt
        ..say('회의를', 'ko')
        ..say(' 했는데', 'ko'); // dừng ở liên từ: chế độ tự động sẽ chưa chốt
      s.release();
      await settle(60);
      expect(stt.finalizeCalls, 1);
      stt.end(); // token <fin>
      await settle();
      expect(sentences.single.text, '회의를 했는데');
      expect(sentences.single.isFallbackSplit, isFalse);
      await s.stop();
    });
  });

  group('Quy tắc 1: mỗi micro chỉ dịch một ngôn ngữ', () {
    test('câu tiếng Hàn lọt vào micro tiếng Việt thì không dịch', () async {
      final stts = <String, FakeStt>{};
      final translator = FakeTranslator('t', reply: '번역');
      final captions = <Caption>[];
      final p = HostPipeline(
        settings: AppSettings(),
        onCaption: captions.add,
        onLive: (_, __) {},
        onChanged: () {},
        sttFactory: (speaker, own) => stts[speaker] = FakeStt(),
        routerOverride: TranslationRouter(primary: translator),
      )..start();
      stts['host']!
        ..say('안녕하세요', 'ko')
        ..say('.', 'ko')
        ..end();
      await settle();
      stts['host']!
        ..say('Xin', 'vi')
        ..say(' chào.', 'vi')
        ..end();
      await settle(100);
      final finals = {for (final c in captions) c.id: c}.values.toList();
      final korean = finals.firstWhere((c) => c.sourceText.startsWith('안녕'));
      final viet = finals.firstWhere((c) => c.sourceText.startsWith('Xin'));
      expect(korean.ignored, isTrue);
      expect(viet.ignored, isFalse);
      expect(viet.targetLang, 'ko');
      expect(viet.translatedText, '번역');
      expect(viet.isFinal, isTrue);
      expect(translator.calls, 1);
      await p.stop();
    });
  });

  test('phụ đề chuyển sang JSON rồi đọc lại không đổi', () {
    final c = Caption(
      id: 'host_1_1',
      order: 3,
      speaker: 'host',
      sourceLang: 'vi',
      targetLang: 'ko',
      sourceText: '1.500 sản phẩm',
      translatedText: '1,500개',
      isFinal: true,
      flags: ['number_mismatch'],
      speechEndMs: 1000,
      translatedMs: 2400,
      sourceHighlights: [
        [0, 5],
      ],
    );
    final back = Caption.fromJson(c.toJson());
    expect(back.toJson(), c.toJson());
    expect(back.totalLatencyMs, 1400);
  });

  group('Tiếng Anh', () {
    Future<List<CompletedSentence>> run(List<(String, String)> tokens) async {
      final stt = FakeStt();
      final out = <CompletedSentence>[];
      final st = SpeakerStream(speaker: 'host', ownLanguage: 'vi', stt: stt, onSentence: out.add, onLive: (_) {}, onStatus: (_) {})
        ..start();
      for (final (text, lang) in tokens) {
        stt.say(text, lang);
      }
      stt.end();
      await settle();
      await st.stop();
      return out;
    }

    test('từ tiếng Anh chen giữa câu tiếng Việt không làm cắt câu', () async {
      final out = await run([('Tôi', 'vi'), (' có', 'vi'), (' meeting', 'en'), (' lúc', 'vi'), (' 3', 'vi'), (' giờ.', 'vi')]);
      expect(out.single.text, 'Tôi có meeting lúc 3 giờ.');
      expect(out.single.language, 'vi');
    });

    test('câu mở đầu bằng 1 từ tiếng Anh vẫn là câu tiếng Việt', () async {
      final out = await run([('Meeting', 'en'), (' lúc', 'vi'), (' 3', 'vi'), (' giờ.', 'vi')]);
      expect(out.single.text, 'Meeting lúc 3 giờ.');
      expect(out.single.language, 'vi');
    });

    test('câu toàn tiếng Anh là câu tiếng Anh', () async {
      final out = await run([('Hello', 'en'), (' how', 'en'), (' are', 'en'), (' you?', 'en')]);
      expect(out.single.text, 'Hello how are you?');
      expect(out.single.language, 'en');
    });
  });

  group('Quy tắc cho máy chủ', () {
    late Map<String, FakeStt> stts;
    late List<Caption> captions;
    late FakeTranslator translator;
    late HostPipeline p;

    setUp(() {
      stts = {};
      captions = [];
      translator = FakeTranslator('t', reply: '번역');
      p = HostPipeline(
        settings: AppSettings(),
        onCaption: captions.add,
        onLive: (_, __) {},
        onChanged: () {},
        sttFactory: (speaker, own) => stts[speaker] = FakeStt(),
        routerOverride: TranslationRouter(primary: translator),
      )..start();
    });

    tearDown(() => p.stop());

    Caption latest(String prefix) => {for (final c in captions) c.id: c}.values.lastWhere((c) => c.sourceText.startsWith(prefix));

    test('tiếng Anh ở micro máy chủ được dịch sang tiếng Hàn', () async {
      stts['host']!
        ..say('See', 'en')
        ..say(' you', 'en')
        ..say(' tomorrow.', 'en')
        ..end();
      await settle(100);
      final c = latest('See');
      expect(c.ignored, isFalse);
      expect(c.sourceLang, 'en');
      expect(c.targetLang, 'ko');
      expect(c.translatedText, '번역');
    });

    test('tiếng bản dịch vọng lại vào micro người nghe thì không dịch', () async {
      stts['host']!
        ..say('Xin', 'vi')
        ..say(' chào.', 'vi')
        ..end();
      await settle(100);
      expect(latest('Xin').translatedText, '번역');
      // Máy khách nghe "번역" trong tai, micro của họ thu lại đúng câu đó
      stts['guest']!
        ..say('번역.', 'ko')
        ..end();
      await settle(100);
      final echo = latest('번역');
      expect(echo.ignored, isTrue);
      expect(echo.ignoreReason, 'echo');
      expect(translator.calls, 1);
    });

    test('tiếng Anh của người kia lọt vào micro (micro kia to hơn) thì không dịch', () async {
      final loud = ByteData(3200);
      for (var i = 0; i < 1600; i++) {
        loud.setInt16(i * 2, i.isEven ? 20000 : -20000, Endian.little);
      }
      for (var i = 0; i < 5; i++) {
        p.addGuestAudio(loud.buffer.asUint8List());
        p.addHostAudio(Uint8List(3200));
      }
      stts['host']!
        ..say('Thank', 'en')
        ..say(' you', 'en')
        ..say(' very', 'en')
        ..say(' much.', 'en')
        ..end();
      await settle(100);
      final c = latest('Thank');
      expect(c.ignored, isTrue);
      expect(c.ignoreReason, 'crosstalk');
      expect(translator.calls, 0);
    });
  });

  test('độ giống nhau của hai câu', () {
    expect(textSimilarity('안녕하세요.', '안녕하세요'), 1.0);
    expect(textSimilarity('Xin chào anh', 'xin chao anh'), lessThan(1.0));
    expect(textSimilarity('Hôm nay trời đẹp quá', 'Hôm nay trời đẹp'), greaterThan(0.6));
    expect(textSimilarity('Cảm ơn', 'Hẹn gặp lại'), lessThan(0.3));
  });

  test('dòng chữ đang nghe của micro máy chủ không hiện tiếng Hàn lọt vào', () async {
    final stt = FakeStt();
    final lives = <String>[];
    final st = SpeakerStream(speaker: 'host', ownLanguage: 'vi', stt: stt, onSentence: (_) {}, onLive: lives.add, onStatus: (_) {})
      ..start();
    stt._tokens.add(const SttToken(text: '안녕하세요', isFinal: false, language: 'ko'));
    await settle();
    expect(lives.last, '');
    stt._tokens.add(const SttToken(text: 'Xin chào', isFinal: false, language: 'vi'));
    await settle();
    expect(lives.last, 'Xin chào');
    await st.stop();
  });

  group('Độ ổn định', () {
    test('mất mạng: câu lỗi được dịch lại khi có mạng', () async {
      final stts = <String, FakeStt>{};
      final translator = FakeTranslator('t', reply: '번역', failTimes: 2);
      final captions = <Caption>[];
      final p = HostPipeline(
        settings: AppSettings(),
        onCaption: captions.add,
        onLive: (_, __) {},
        onChanged: () {},
        sttFactory: (speaker, own) => stts[speaker] = FakeStt(),
        routerOverride: TranslationRouter(primary: translator, retryDelay: Duration.zero),
      )..start();
      stts['host']!
        ..say('Xin', 'vi')
        ..say(' chào.', 'vi')
        ..end();
      await settle(100);
      Caption last() => {for (final c in captions) c.id: c}.values.last;
      expect(last().flags, contains('translation_error'));
      p.setInternet(false);
      expect(p.status.containsKey('internet'), isTrue);
      p.setInternet(true);
      await settle(100);
      expect(last().flags, isNot(contains('translation_error')));
      expect(last().translatedText, '번역');
      expect(p.status.containsKey('internet'), isFalse);
      await p.stop();
    });

    test('file từ khóa được đưa vào bản dịch', () async {
      final stts = <String, FakeStt>{};
      final translator = FakeTranslator('t', reply: '납기가 언제예요?');
      final p = HostPipeline(
        settings: AppSettings(),
        onCaption: (_) {},
        onLive: (_, __) {},
        onChanged: () {},
        glossary: const Glossary([GlossaryEntry('납기', 'thời hạn giao hàng')]),
        sttFactory: (speaker, own) => stts[speaker] = FakeStt(),
        routerOverride: TranslationRouter(primary: translator),
      )..start();
      stts['host']!
        ..say('Thời', 'vi')
        ..say(' hạn', 'vi')
        ..say(' giao', 'vi')
        ..say(' hàng', 'vi')
        ..say(' là', 'vi')
        ..say(' khi', 'vi')
        ..say(' nào?', 'vi')
        ..end();
      await settle(100);
      expect(translator.lastMessage, contains('thời hạn giao hàng → 납기'));
      await p.stop();
    });
  });
}
