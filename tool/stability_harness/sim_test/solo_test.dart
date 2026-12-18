// Chế độ MỘT MÁY: hai người dùng chung một điện thoại, nói lần lượt, đọc bản dịch ra loa ngoài.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:kovi_talk/diagnostics/session_logs.dart';
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/link/solo_session.dart';
import 'package:kovi_talk/pipeline/caption.dart';
import 'package:kovi_talk/settings/app_settings.dart';
import 'package:kovi_talk/stt/stt_source.dart';
import 'package:kovi_talk/translation/model_translators.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:test/test.dart';
import 'package:translator_core/translator_core.dart';

import 'chaos_kit.dart' show waitFor;
import 'link_session_sim_test.dart' show FakeNative;

/// Soniox giả: buông nút (finalize) thì trả "<fin>" như Soniox thật.
class TurnStt implements SttSource {
  final String speaker;
  final StreamController<SttToken> _tokens = StreamController<SttToken>.broadcast();
  final StreamController<String> _status = StreamController<String>.broadcast();
  int audio = 0;
  bool stopped = false;
  TurnStt(this.speaker);

  @override
  Stream<SttToken> get tokens => _tokens.stream;
  @override
  Stream<String> get status => _status.stream;
  @override
  void start() => _status.add('connected');
  @override
  void sendAudio(Uint8List pcm) => audio++;
  @override
  void finalize() => _tokens.add(const SttToken(text: '', isFinal: true, isEndpoint: true));
  @override
  Future<void> stop() async => stopped = true;

  void say(String text, String lang) => _tokens.add(SttToken(text: text, isFinal: true, language: lang));
}

/// Dịch theo bảng; [delay] = thời gian dịch.
class TableTranslator implements ModelTranslator {
  static const Map<String, String> table = {
    'Xin chào': '안녕하세요',
    'Bạn khỏe không': '잘 지내세요',
    '안녕하세요': 'Xin chào bạn',
    '네 잘 지내요': 'Vâng tôi khỏe',
    'Có 2 người': '20명이에요', // con số sai (5.33)
  };
  Duration delay = Duration.zero;

  @override
  String get provider => 'anthropic';
  @override
  String get model => 'bang';
  @override
  String get displayName => 'Bảng';
  @override
  TranslationCall start(String userMessage, {void Function(String text)? onPartial}) {
    final src = RegExp(r'<text>\s*([\s\S]*?)\s*</text>').firstMatch(userMessage)?.group(1) ?? '';
    final text = table[src] ?? '?? $src';
    return TranslationCall(
        Future.value(), Future.delayed(delay, () => TranslationOutput(text: text, latencyMs: 1)), () {});
  }

  @override
  Future<List<ModelInfo>> listModels() async => const [];
  @override
  void close() {}
}

late FakeNative native;
late Directory tmp;
late TableTranslator translator;
final List<TurnStt> stts = [];
final List<(String, String)> spoken = []; // (ngôn ngữ bộ đọc lúc đó, chữ)
String? lastSpeakId;
String? voiceLang;
late SoloSession s;

TurnStt stt(String speaker) => stts.lastWhere((x) => x.speaker == speaker && !x.stopped);
Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
void mic() => FakePlatform.emit('kovi/mic', Uint8List(3200));
void tts(String state) => FakePlatform.emit('kovi/tts_events', {'id': lastSpeakId, 'state': state});

Future<void> turn(String speaker, String text) async {
  s.startTurn(speaker);
  stt(speaker).say(text, speaker == 'host' ? 'vi' : 'ko');
  await wait(20);
  s.endTurn();
}

void main() {
  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('kovi_solo');
    native = FakeNative(tmp.path);
    translator = TableTranslator();
    FakePlatform.reset();
    FakePlatform.methodHandlers['kovi/native'] = (method, args) {
      if (method == 'ttsPrepare') voiceLang = '$args';
      if (method == 'ttsSpeak') {
        spoken.add((voiceLang!, '${(args as Map)['text']}'));
        lastSpeakId = '${args['id']}';
        expect(args['allowSpeaker'], isTrue);
      }
      return native.handle(method, args);
    };
    stts.clear();
    spoken.clear();
    s = SoloSession(
      AppSettings(),
      sttFactory: (speaker, _) {
        final x = TurnStt(speaker);
        stts.add(x);
        return x;
      },
      routerOverride: TranslationRouter(primary: translator),
    );
    await s.start();
    await wait(50);
  });

  tearDown(() async {
    await s.stop().timeout(const Duration(seconds: 10));
    SoloSession.silentTurnLimit = const Duration(seconds: 10);
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('mở loa ngoài, không bật điểm phát / dịch vụ nền; chỉ người bấm nút mới được nghe', () async {
    expect((native.lastArgs['audioStart'] as Map)['speaker'], isTrue);
    expect(native.count('hotspotStart') + native.count('serviceStart'), 0);
    mic();
    expect([stt('host').audio, stt('guest').audio], [0, 0]);
    s.startTurn('guest');
    mic();
    expect([stt('host').audio, stt('guest').audio], [0, 1]);
    s.startTurn('host'); // bấm sang nút kia: lượt cũ kết thúc
    expect(s.active, 'host');
    await wait(400);
    mic();
    expect([stt('host').audio, stt('guest').audio], [1, 1]);
  });

  test('hai chiều: đọc đúng ngôn ngữ; câu chào đáp lại giống bản dịch vừa đọc KHÔNG bị coi là tiếng vọng', () async {
    await turn('host', 'Xin chào');
    await waitFor(() => spoken.length == 1);
    tts('start');
    expect(s.speakingId, isNotNull);
    tts('done');
    await turn('guest', '안녕하세요');
    await waitFor(() => spoken.length == 2);
    expect(spoken, [('ko', '안녕하세요'), ('vi', 'Xin chào bạn')]);
    expect(s.captions.length, 2);
  });

  test('con số vẫn lệch sau khi dịch lại → hiện chữ, chỉ đọc câu báo (5.33)', () async {
    await turn('host', 'Có 2 người');
    await waitFor(() => spoken.length == 1);
    expect(spoken, [('ko', doubtNotice['ko'])]);
    expect(s.captions.single.translatedText, '20명이에요');
    expect(s.captions.single.flags, contains('number_mismatch'));
  });

  test('câu dịch xong giữa lượt nói được giữ lại, buông nút mới đọc', () async {
    s.startTurn('host');
    stt('host').say('Xin chào', 'vi');
    stt('host').finalize(); // Soniox tự ngắt câu trong lúc vẫn giữ nút
    await waitFor(() => s.captions.isNotEmpty && s.captions.first.isFinal);
    await wait(500);
    expect(spoken, isEmpty, reason: 'micro đang mở: không được đọc ra loa');
    s.endTurn();
    await waitFor(() => spoken.length == 1);
  });

  test('người kia bấm trong lúc đang đọc → dừng, bỏ; chính người nói bấm tiếp → đọc lại sau', () async {
    await turn('host', 'Xin chào');
    await waitFor(() => spoken.length == 1);
    tts('start');
    final stops = native.count('ttsStop');
    s.startTurn('host');
    await wait(20);
    expect(native.count('ttsStop'), stops + 1);
    expect(s.speakingId, isNull);
    stt('host').say('Bạn khỏe không', 'vi');
    await wait(20);
    s.endTurn();
    await waitFor(() => spoken.length == 2);
    expect(spoken.last.$2, '안녕하세요', reason: 'câu bị ngắt được đọc lại trước');
    tts('start');
    tts('done');
    await waitFor(() => spoken.length == 3);
    expect(spoken.last.$2, '잘 지내세요');
    tts('start');

    await turn('guest', '네 잘 지내요');
    await waitFor(() => spoken.length == 4);
    expect(spoken.last, ('vi', 'Vâng tôi khỏe'), reason: 'câu đang đọc dở của người kia bị bỏ');
  });

  test('người kia đã nói trước khi câu dịch xong → chỉ hiện chữ, không đọc chen vào', () async {
    translator.delay = const Duration(milliseconds: 900);
    await turn('host', 'Xin chào');
    await wait(450);
    s.startTurn('guest');
    await wait(1000);
    s.endTurn();
    await wait(600);
    expect(spoken, isEmpty);
    expect(s.captions.single.translatedText, '안녕하세요');
  });

  test('bấm nhầm nút: không dịch, có lời nhắc, lượt sau hết nhắc', () async {
    s.startTurn('host');
    stt('host').say('안녕하세요 반갑습니다', 'ko');
    await wait(20);
    s.endTurn();
    await waitFor(() => s.wrongButton == 'host');
    expect(s.captions, isEmpty);
    s.startTurn('guest');
    expect(s.wrongButton, isNull);
  });

  test('quên tắt: im lặng lâu thì lượt tự kết thúc', () async {
    SoloSession.silentTurnLimit = const Duration(milliseconds: 500);
    s.startTurn('host');
    await waitFor(() => s.active == null, timeout: const Duration(seconds: 4));
  });

  test('cuộc gọi đến: kết thúc lượt, không cho nói; hết cuộc gọi thì nói lại được', () async {
    s.startTurn('host');
    FakePlatform.emit('kovi/audio_events', 'phone_call');
    expect(s.active, isNull);
    s.startTurn('host');
    expect(s.active, isNull);
    expect(s.problems, isNotEmpty);
    FakePlatform.emit('kovi/audio_events', 'resumed');
    s.startTurn('host');
    expect(s.active, 'host');
  });

  test('xuống nền: tắt micro + đóng nhận dạng; mở lại: chạy tiếp', () async {
    s.didChangeAppLifecycleState(AppLifecycleState.paused);
    await wait(50);
    expect(native.audioRunning, isFalse);
    expect(stts.every((x) => x.stopped), isTrue);
    s.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await wait(50);
    expect(native.audioRunning, isTrue);
    await turn('guest', '안녕하세요');
    await waitFor(() => spoken.length == 1);
    // Xuống rồi lên thật nhanh: kết thúc ở trạng thái micro MỞ
    s.didChangeAppLifecycleState(AppLifecycleState.paused);
    s.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await wait(50);
    expect(native.audioRunning, isTrue);
  });

  test('không mở được micro: báo lỗi, bấm nút nói thì thử lại', () async {
    s.didChangeAppLifecycleState(AppLifecycleState.paused);
    await wait(50);
    native.failTimes['audioStart'] = 1;
    s.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await wait(50);
    expect(s.problems.first, contains('micro'));
    s.startTurn('host');
    await wait(50);
    expect(native.audioRunning, isTrue);
    expect(s.problems, isEmpty);
  });

  test('kết thúc: tắt micro, nhật ký hiện là "một máy", rồi mở phiên hai máy bình thường', () async {
    await s.stop();
    expect(native.audioRunning, isFalse);
    expect(stts.every((x) => x.stopped), isTrue);
    final log = listSessionLogs(tmp.path).single;
    expect(log.label, contains('một máy'));
    LinkSession.debugSttFactory = (sp, _) => TurnStt(sp);
    LinkSession.debugRouterFactory = () => TranslationRouter(primary: translator);
    final host = LinkSession.host(AppSettings(linkMode: 'local'));
    await host.start();
    expect(host.state, 'waiting');
    expect((native.lastArgs['audioStart'] as Map)['speaker'], isFalse);
    await host.stop();
    LinkSession.debugSttFactory = null;
    LinkSession.debugRouterFactory = null;
  });
}
