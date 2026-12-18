// Chế độ MỘT MÁY, TỰ ĐỘNG: một micro nghe cả hai người, tự nhận ngôn ngữ; đọc ra loa thì không nghe.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:kovi_talk/link/solo_session.dart';
import 'package:kovi_talk/settings/app_settings.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:test/test.dart';
import 'package:translator_core/translator_core.dart';

import 'chaos_kit.dart' show waitFor;
import 'link_session_sim_test.dart' show FakeNative;
import 'solo_test.dart' show TableTranslator, TurnStt;

late FakeNative native;
late Directory tmp;
late TableTranslator translator;
final List<TurnStt> stts = [];
final List<(String, String)> spoken = [];
String? lastSpeakId;
String? voiceLang;
late SoloSession s;

TurnStt get stt => stts.last;
Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

/// Gói micro 100 ms: im lặng hoặc tiếng nói to.
void mic({bool loud = false}) {
  final b = ByteData(3200);
  if (loud) {
    for (var i = 0; i < 1600; i++) {
      b.setInt16(i * 2, i.isEven ? 9000 : -9000, Endian.little);
    }
  }
  FakePlatform.emit('kovi/mic', b.buffer.asUint8List());
}

void tts(String state) => FakePlatform.emit('kovi/tts_events', {'id': lastSpeakId, 'state': state});

/// Nói một câu trọn vẹn, Soniox tự báo hết câu.
void sentence(String text, String lang) {
  stt.say(text, lang);
  stt.finalize();
}

Future<void> open({bool speak = true}) async {
  s = SoloSession(
    AppSettings(),
    auto: true,
    speakEnabled: speak,
    sttFactory: (speaker, _) {
      final x = TurnStt(speaker);
      stts.add(x);
      return x;
    },
    routerOverride: TranslationRouter(primary: translator),
  );
  await s.start();
  await wait(50);
}

void main() {
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kovi_auto');
    native = FakeNative(tmp.path);
    translator = TableTranslator();
    FakePlatform.reset();
    FakePlatform.methodHandlers['kovi/native'] = (method, args) {
      if (method == 'ttsPrepare') voiceLang = '$args';
      if (method == 'ttsSpeak') {
        spoken.add((voiceLang!, '${(args as Map)['text']}'));
        lastSpeakId = '${args['id']}';
      }
      return native.handle(method, args);
    };
    stts.clear();
    spoken.clear();
    SoloSession.quietBeforeSpeech = const Duration(milliseconds: 400);
    SoloSession.listenAfterSpeech = const Duration(milliseconds: 200);
  });

  tearDown(() async {
    await s.stop().timeout(const Duration(seconds: 10));
    SoloSession.quietBeforeSpeech = const Duration(milliseconds: 1000);
    SoloSession.listenAfterSpeech = const Duration(milliseconds: 500);
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('một luồng nhận dạng duy nhất, gợi ý cả hai thứ tiếng; micro được nghe ngay, không cần bấm', () async {
    await open();
    expect(stts.length, 1);
    mic();
    expect(stt.audio, 1);
    final r = buildSonioxStartRequest(languageHints: ['vi', 'ko', 'en']);
    expect(r['enable_language_identification'], isTrue);
  });

  test('tự xếp câu theo ngôn ngữ, đọc sang tiếng kia; chữ đang nghe hiện đúng phía', () async {
    await open();
    stt.say('Xin chào', 'vi');
    await wait(20);
    expect([s.liveOf('host'), s.liveOf('guest')], ['Xin chào', '']);
    stt.finalize();
    await waitFor(() => spoken.length == 1);
    expect(spoken.single, ('ko', '안녕하세요'));
    tts('start');
    tts('done');
    await waitFor(() => !s.reading);
    stt.say('안녕하세요', 'ko'); // đáp lại giống hệt câu máy vừa đọc: vẫn phải dịch
    await wait(20);
    expect([s.liveOf('host'), s.liveOf('guest')], ['', '안녕하세요']);
    stt.finalize();
    await waitFor(() => spoken.length == 2);
    expect(spoken.last, ('vi', 'Xin chào bạn'));
    expect([for (final c in s.captions) c.speaker], ['host', 'guest']);
  });

  test('hai người nói liền nhau: đổi ngôn ngữ giữa chừng thì tách thành hai câu của hai người', () async {
    await open(speak: false);
    stt.say('Xin chào', 'vi');
    stt.say('안녕하세요', 'ko');
    stt.finalize();
    await waitFor(() => s.captions.length == 2 && s.captions.every((c) => c.isFinal));
    expect([for (final c in s.captions) (c.speaker, c.translatedText)],
        [('host', '안녕하세요'), ('guest', 'Xin chào bạn')]);
  });

  test('lúc đọc thì không nghe (không dịch lại tiếng loa), đọc xong mới nghe tiếp', () async {
    await open();
    sentence('Xin chào', 'vi');
    await waitFor(() => spoken.length == 1);
    expect(s.reading, isTrue);
    tts('start');
    final before = stt.audio;
    mic(loud: true);
    await wait(400);
    mic(loud: true);
    expect(stt.audio, before, reason: 'đang đọc: không gửi micro đi');
    tts('done');
    mic(loud: true);
    expect(stt.audio, before, reason: 'vừa đọc xong: chờ hết tiếng vang');
    await waitFor(() => !s.reading);
    mic();
    expect(stt.audio, before + 1);
  });

  test('còn người đang nói thì chưa đọc; ngừng nói mới đọc, đọc lần lượt các câu', () async {
    await open();
    sentence('Xin chào', 'vi');
    for (var i = 0; i < 4; i++) {
      await wait(250);
      stt.say(i == 0 ? 'Bạn' : (i == 1 ? ' khỏe' : (i == 2 ? ' không' : ' ')), 'vi');
    }
    expect(spoken, isEmpty);
    stt.finalize();
    await waitFor(() => spoken.length == 1);
    tts('start');
    tts('done');
    await waitFor(() => spoken.length == 2);
    expect([for (final x in spoken) x.$2], ['안녕하세요', '잘 지내세요']);
    expect(s.reading, isTrue, reason: 'giữa hai câu không mở micro');
  });

  test('có tiếng nói (chưa ra chữ) thì chờ; chỉ là tiếng ồn kéo dài thì vẫn đọc', () async {
    await open();
    for (var i = 0; i < 12; i++) {
      mic(); // đo tiếng ồn nền
      await wait(10);
    }
    sentence('Xin chào', 'vi');
    final t = Stopwatch()..start();
    while (t.elapsedMilliseconds < 1200) {
      mic(loud: true);
      await wait(50);
    }
    expect(spoken, isEmpty, reason: 'đang có tiếng nói');
    while (spoken.isEmpty && t.elapsedMilliseconds < 6000) {
      mic(loud: true);
      await wait(50);
    }
    expect(spoken, isNotEmpty);
  });

  test('chạm để dừng đọc: bỏ các câu chờ, nghe lại ngay', () async {
    await open();
    sentence('Xin chào', 'vi');
    sentence('Bạn khỏe không', 'vi');
    await waitFor(() => spoken.length == 1);
    tts('start');
    s.stopReading();
    await waitFor(() => !s.reading);
    await wait(500);
    expect(spoken.length, 1);
    mic();
    expect(stt.audio, greaterThan(0));
  });

  test('chỉ hiện chữ: không đọc, nghe liên tục; bật đọc lại thì chỉ đọc câu mới', () async {
    await open(speak: false);
    sentence('Xin chào', 'vi');
    await waitFor(() => s.captions.isNotEmpty && s.captions.first.isFinal);
    await wait(700);
    expect(spoken, isEmpty);
    expect(s.reading, isFalse);
    s.setSpeakEnabled(true);
    await wait(700);
    expect(spoken, isEmpty);
    sentence('안녕하세요', 'ko');
    await waitFor(() => spoken.length == 1);
    tts('start');
    s.setSpeakEnabled(false); // đang đọc mà đổi sang chỉ hiện chữ: im ngay, nghe tiếp
    await waitFor(() => !s.reading);
    expect(native.count('ttsStop'), greaterThan(0));
  });

  test('câu hoàn toàn tiếng Anh: không dịch; từ tiếng Anh chen giữa câu: thuộc câu đó', () async {
    await open(speak: false);
    sentence('I have no idea', 'en');
    stt.say('Xin', 'vi');
    stt.say(' chào', 'en');
    stt.finalize();
    await waitFor(() => s.captions.isNotEmpty && s.captions.last.isFinal);
    expect(s.captions.single.sourceText, 'Xin chào');
    stt.say('안녕', 'ko');
    stt.say('하세요', 'en');
    stt.finalize();
    await waitFor(() => s.captions.length == 2);
    expect((s.captions.last.speaker, s.captions.last.sourceText), ('guest', '안녕하세요'));
  });

  test('tạm dừng: tắt micro + nhận dạng, mở lại app không tự chạy; Tiếp tục thì chạy', () async {
    await open();
    s.setPaused(true);
    await wait(50);
    expect(native.audioRunning, isFalse);
    expect(stts.every((x) => x.stopped), isTrue);
    s.didChangeAppLifecycleState(AppLifecycleState.paused);
    s.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await wait(50);
    expect(native.audioRunning, isFalse);
    s.setPaused(false);
    await wait(50);
    expect(native.audioRunning, isTrue);
    sentence('Xin chào', 'vi');
    await waitFor(() => spoken.length == 1);
  });

  test('xuống nền lúc đang đọc rồi mở lại: im, micro tắt; mở lại nghe bình thường', () async {
    await open();
    sentence('Xin chào', 'vi');
    await waitFor(() => spoken.length == 1);
    tts('start');
    s.didChangeAppLifecycleState(AppLifecycleState.paused);
    await wait(50);
    expect([s.reading, native.audioRunning, s.speakingId], [false, false, null]);
    s.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await wait(50);
    expect(native.audioRunning, isTrue);
    mic();
    expect(stt.audio, 1);
  });

  test('micro lỗi: báo và tự thử lại; cuộc gọi đến: ngừng đọc', () async {
    native.failTimes['audioStart'] = 1;
    await open();
    expect(s.problems.first, contains('micro'));
    await waitFor(() => native.audioRunning, timeout: const Duration(seconds: 6));
    await waitFor(() => s.problems.isEmpty);
    sentence('Xin chào', 'vi');
    await waitFor(() => spoken.length == 1);
    FakePlatform.emit('kovi/audio_events', 'phone_call');
    await wait(50);
    expect(s.reading, isFalse);
    expect(s.problems.first, contains('cuộc gọi'));
    FakePlatform.emit('kovi/audio_events', 'resumed');
    sentence('안녕하세요', 'ko');
    await waitFor(() => spoken.length == 2);
  });
}
