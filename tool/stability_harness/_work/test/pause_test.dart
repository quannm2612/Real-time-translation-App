// Nút "Tạm dừng" trên máy chủ: tắt micro hai máy, đóng Soniox, không dịch; tiếp tục thì chạy lại ngay.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/stt/stt_source.dart';
import 'package:kovi_talk/translation/model_translators.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:test/test.dart';
import 'package:translator_core/translator_core.dart';

import 'chaos_kit.dart' show waitFor;
import 'link_session_sim_test.dart' show FakeNative, wifiEvent, localSettings;

class CountingStt implements SttSource {
  final String speaker;
  final StreamController<SttToken> _tokens = StreamController<SttToken>.broadcast();
  final StreamController<String> _status = StreamController<String>.broadcast();
  int audio = 0;
  bool started = false;
  bool stopped = false;
  CountingStt(this.speaker);

  @override
  Stream<SttToken> get tokens => _tokens.stream;
  @override
  Stream<String> get status => _status.stream;
  @override
  void start() {
    started = true;
    _status.add('connected');
  }

  @override
  void sendAudio(Uint8List pcm) => audio++;
  @override
  void finalize() {}
  @override
  Future<void> stop() async => stopped = true;

  void say(String text, String lang) => _tokens.add(SttToken(text: text, isFinal: true, language: lang));
}

class EchoTranslator implements ModelTranslator {
  @override
  String get provider => 'anthropic';
  @override
  String get model => 'echo';
  @override
  String get displayName => 'Echo';
  @override
  TranslationCall start(String userMessage, {void Function(String text)? onPartial}) {
    onPartial?.call('DỊCH');
    return TranslationCall(Future.value(), Future.value(const TranslationOutput(text: 'DỊCH', latencyMs: 1)), () {});
  }

  @override
  Future<List<ModelInfo>> listModels() async => const [];
  @override
  void close() {}
}

late FakeNative native;
late Directory tmp;
final List<CountingStt> stts = [];

CountingStt? sttOf(String speaker) => stts.lastWhere((s) => s.speaker == speaker && !s.stopped,
    orElse: () => CountingStt('none')..stopped = true);

Future<(LinkSession, LinkSession)> pair() async {
  final host = LinkSession.host(localSettings());
  await host.start();
  final guest = LinkSession.guest(host.pairing!);
  await guest.start();
  wifiEvent('available', gateway: '127.0.0.1');
  await waitFor(() => host.connected && guest.connected);
  return (host, guest);
}

void mic() => FakePlatform.emit('kovi/mic', Uint8List(3200));

void main() {
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kovi_pause');
    native = FakeNative(tmp.path);
    FakePlatform.reset();
    FakePlatform.methodHandlers['kovi/native'] = native.handle;
    stts.clear();
    LinkSession.debugSttFactory = (speaker, _) {
      final s = CountingStt(speaker);
      stts.add(s);
      return s;
    };
    LinkSession.debugRouterFactory = () => TranslationRouter(primary: EchoTranslator());
  });

  tearDown(() {
    LinkSession.debugSttFactory = null;
    LinkSession.debugRouterFactory = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('tạm dừng: đóng nhận dạng, tắt micro HAI máy, máy khách thấy thông báo; tiếp tục: chạy lại', () async {
    final (host, guest) = await pair();
    expect(stts.where((s) => s.started).length, 2);
    final stopsBefore = native.count('audioStop');

    await host.setPaused(true);
    await waitFor(() => guest.paused);
    expect(host.paused, isTrue);
    expect(stts.every((s) => s.stopped), isTrue, reason: 'cả hai phiên Soniox phải đóng');
    expect(native.count('audioStop') - stopsBefore, greaterThanOrEqualTo(2), reason: 'tắt micro cả máy chủ và máy khách');
    expect(native.log, contains('keepScreenOn'));
    expect(guest.notices['paused'], isNotNull);
    expect(guest.warnings.any((w) => w.contains('멈췄어요')), isFalse, reason: 'đã có dải riêng, không lặp trong cảnh báo');

    // Đang dừng: âm thanh (nếu có) không đi vào nhận dạng
    final created = stts.length;
    for (var i = 0; i < 10; i++) {
      mic();
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(stts.length, created);
    expect(host.connected && guest.connected, isTrue, reason: 'hai máy vẫn nối trong lúc tạm dừng');

    final startsBefore = native.count('audioStart');
    await host.setPaused(false);
    await waitFor(() => !guest.paused);
    expect(stts.length, created + 2, reason: 'mở lại hai phiên Soniox mới');
    expect(sttOf('host')!.started && sttOf('guest')!.started, isTrue);
    expect(native.count('audioStart') - startsBefore, greaterThanOrEqualTo(2), reason: 'mở lại micro hai máy');
    expect(guest.notices['paused'], isNull);
    mic();
    await waitFor(() => sttOf('host')!.audio > 0);

    await guest.stop();
    await host.stop();
  });

  test('câu đang nói dở lúc bấm tạm dừng vẫn được dịch nốt', () async {
    final (host, guest) = await pair();
    sttOf('host')!.say('Xin chào anh', 'vi');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await host.setPaused(true);
    await waitFor(() => host.captions.any((c) => c.sourceText.contains('Xin chào') && c.translatedText == 'DỊCH'));
    await waitFor(() => guest.captions.isNotEmpty);
    await guest.stop();
    await host.stop();
  });

  test('máy khách rớt rồi nối lại trong lúc tạm dừng / sau khi đã tiếp tục → luôn đúng trạng thái', () async {
    LinkSession.stallTimeoutMs = 5000;
    final (host, guest) = await pair();
    await host.setPaused(true);
    await waitFor(() => guest.paused);

    // Máy chủ tiếp tục trong lúc máy khách mất Wi-Fi
    wifiEvent('lost');
    await waitFor(() => !host.connected);
    await host.setPaused(false);
    wifiEvent('available', gateway: '127.0.0.1');
    await waitFor(() => host.connected && guest.connected);
    await waitFor(() => !guest.paused, timeout: const Duration(seconds: 4));

    // Tạm dừng trong lúc mất Wi-Fi → nối lại thì máy khách cũng dừng
    wifiEvent('lost');
    await waitFor(() => !host.connected);
    await host.setPaused(true);
    wifiEvent('available', gateway: '127.0.0.1');
    await waitFor(() => host.connected && guest.connected);
    await waitFor(() => guest.paused, timeout: const Duration(seconds: 4));
    await guest.stop();
    await host.stop();
  });

  test('"Giữ để nói" đổi trong lúc tạm dừng vẫn được áp dụng khi tiếp tục', () async {
    final (host, guest) = await pair();
    await host.setPaused(true);
    host.setPushToTalk(true);
    guest.setPushToTalk(true);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await host.setPaused(false);
    expect(host.pipeline!.streamOf('host')!.pushToTalk, isTrue);
    await waitFor(() => host.pipeline!.streamOf('guest')!.pushToTalk);
    await guest.stop();
    await host.stop();
  });

  test('bấm tạm dừng / tiếp tục dồn dập 40 lần, kết thúc khi đang tạm dừng, đổi kiểu micro khi tạm dừng', () async {
    final (host, guest) = await pair();
    for (var i = 0; i < 40; i++) {
      unawaited(host.setPaused(i.isEven));
      if (i % 5 == 0) await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await host.setPaused(true);
    await waitFor(() => guest.paused);
    final starts = native.count('audioStart');
    await guest.setAudioSource('recognition');
    await host.setAudioSource('recognition');
    expect(native.count('audioStart'), starts, reason: 'đang tạm dừng thì không mở micro');
    // Đang dừng thì micro tắt là bình thường – không được tự "thử mở lại micro"
    await Future<void>.delayed(const Duration(seconds: 4));
    expect(native.count('audioStart'), starts);
    await guest.stop().timeout(const Duration(seconds: 10));
    await host.stop().timeout(const Duration(seconds: 10));
    expect(native.log, contains('serviceStop'));
  });

  test('bấm dồn dập khi phần Android chậm: luôn dừng đúng theo LẦN BẤM CUỐI', () async {
    final (host, guest) = await pair();
    native.delays['audioStop'] = const Duration(milliseconds: 300);
    native.delays['audioStart'] = const Duration(milliseconds: 300);
    // Bấm Tạm dừng, rồi bấm Tiếp tục khi lệnh tạm dừng chưa xong → cuối cùng phải đang CHẠY
    unawaited(host.setPaused(true));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await host.setPaused(false);
    expect(host.paused, isFalse);
    await waitFor(() => !guest.paused);
    // Ngược lại: Tiếp tục → Tạm dừng khi chưa xong → cuối cùng phải đang DỪNG
    await host.setPaused(true);
    unawaited(host.setPaused(false));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await host.setPaused(true);
    expect(host.paused, isTrue);
    await waitFor(() => guest.paused);
    await host.setPaused(false);
    expect(host.pipeline!.streamOf('host'), isNotNull, reason: 'nhận dạng phải đang chạy');
    native.delays.clear();
    await guest.stop();
    await host.stop();
  });

  test('máy chủ chưa đủ cài đặt (không có Soniox) bấm tạm dừng / tiếp tục không lỗi', () async {
    LinkSession.debugSttFactory = null;
    LinkSession.debugRouterFactory = null;
    final (host, guest) = await pair();
    await host.setPaused(true);
    await host.setPaused(false);
    await guest.stop();
    await host.stop();
  });
}
