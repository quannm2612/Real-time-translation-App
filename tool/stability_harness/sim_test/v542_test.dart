// Bản 5.42: chờ tai nghe rồi mới dịch, số đo micro trong nhật ký, lưu đoạn vừa nói.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:kovi_talk/diagnostics/session_logs.dart';
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/link/mic_gate.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:test/test.dart';

import 'chaos_kit.dart' show waitFor;
import 'link_session_sim_test.dart' as sim;
import 'pause_test.dart' show EchoTranslator;
import 'stt_translation_test.dart' show FakeStt;

/// Ghi lại gói nào có tiếng, gói nào là im lặng.
class ListenStt extends FakeStt {
  int loud = 0, silent = 0;
  @override
  void sendAudio(Uint8List pcm) => pcm.any((b) => b != 0) ? loud++ : silent++;
}

void main() {
  late Directory tmp;
  late LinkSession host, guest;
  late Map<String, ListenStt> stt;
  Timer? mic;
  final voice = Uint8List(3200);
  for (var i = 0; i < 1600; i++) {
    ByteData.sublistView(voice).setInt16(i * 2, i % 40 < 20 ? 3000 : -3000, Endian.little);
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kovi_542');
    sim.native = sim.FakeNative(tmp.path);
    FakePlatform.reset();
    FakePlatform.methodHandlers['kovi/native'] = sim.native.handle;
    stt = {};
    LinkSession.debugSttFactory = (speaker, own) => stt[speaker] = ListenStt();
    LinkSession.debugRouterFactory = () => TranslationRouter(primary: EchoTranslator());
    LinkSession.micWaitNoticeMs = 400;
    MicGate.steadyMs = 500;
    MicGate.flakySteadyMs = 1500;
  });
  tearDown(() {
    mic?.cancel();
    LinkSession.debugSttFactory = null;
    LinkSession.debugRouterFactory = null;
    LinkSession.micWaitNoticeMs = 5000;
    MicGate.steadyMs = 2000;
    MicGate.flakySteadyMs = 5000;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  void route(String kind) {
    sim.native.micKind = kind;
    FakePlatform.emit('kovi/audio_events', 'mic_route:$kind');
  }

  Future<void> connect(String kind) async {
    sim.native.micKind = kind;
    (host, guest) = await sim.connectedPair();
    await waitFor(() => stt.length == 2);
    mic = Timer.periodic(const Duration(milliseconds: 50), (_) => FakePlatform.emit('kovi/mic', Uint8List.fromList(voice)));
  }

  Future<void> end() async {
    mic?.cancel();
    await guest.stop();
    await host.stop();
  }

  test('chưa có tai nghe: hai micro chỉ gửi im lặng, hai máy cùng báo; tai nghe vào thì tự chạy', () async {
    await connect('device');
    await waitFor(() => host.waitingForHeadset && guest.waitingForHeadset);
    await waitFor(() => host.notices.containsKey('peer_mic') && guest.notices.containsKey('peer_mic'));
    for (final s in stt.values) {
      expect(s.loud, 0);
      expect(s.silent, greaterThan(3), reason: 'luồng âm thanh vẫn liền');
    }
    expect(host.currentProblems().keys, containsAll(['local:mic_wait', 'peer:peer_mic']));
    expect(host.warnings.any((w) => w.contains('Chưa nghe giọng của bạn')), isFalse, reason: 'có dải riêng kèm nút');
    route('headset');
    await waitFor(() => stt.values.every((s) => s.loud > 3));
    expect(host.waitingForHeadset || guest.waitingForHeadset, isFalse);
    await waitFor(() => !host.notices.containsKey('peer_mic') && !guest.notices.containsKey('peer_mic'));
    expect(host.events.any((e) => e.contains('Bắt đầu dịch bằng micro tai nghe')), isTrue);
    await end();
  });

  test('tai nghe rớt giữa phiên: ngừng ngay; bấm "Dùng micro máy này" thì chỉ máy đó dịch tiếp', () async {
    await connect('headset');
    await waitFor(() => stt.values.every((s) => s.loud > 3));
    route('device');
    await Future<void>.delayed(const Duration(milliseconds: 300)); // gói còn trên đường
    final h = stt['host']!.loud, g = stt['guest']!.loud;
    await waitFor(() => host.waitingForHeadset);
    expect([stt['host']!.loud, stt['guest']!.loud], [h, g]);
    host.useDeviceMic();
    await waitFor(() => stt['host']!.loud > h + 3);
    expect(host.waitingForHeadset, isFalse);
    expect(stt['guest']!.loud, g);
    await end();
  });

  test('tạm dừng lúc đang chờ tai nghe: hết báo chờ; tiếp tục thì chờ lại', () async {
    await connect('device');
    await waitFor(() => host.waitingForHeadset);
    mic!.cancel();
    await host.setPaused(true);
    expect(host.waitingForHeadset, isFalse);
    await waitFor(() => guest.paused && !guest.waitingForHeadset);
    await host.setPaused(false);
    mic = Timer.periodic(const Duration(milliseconds: 50), (_) => FakePlatform.emit('kovi/mic', Uint8List.fromList(voice)));
    await waitFor(() => host.waitingForHeadset);
    await end();
  });

  test('lưu đoạn vừa nói: đủ tiếng hai người và phần chữ; đếm đúng số lần lưu', () async {
    await connect('headset');
    await waitFor(() => stt.values.every((s) => s.loud > 3));
    stt['host']!
      ..say('Em ăn cơm chưa?', 'vi')
      ..end();
    await waitFor(() => host.captions.any((c) => c.isFinal && c.translatedText.isNotEmpty));
    final saved = await host.saveRecentAudio();
    final names = [for (final p in saved) File(p).uri.pathSegments.last];
    expect(names.map((n) => n.split('_2').first), ['mau_toi', 'mau_doi_tac', 'mau_chu']);
    for (final p in saved) {
      expect(File(p).lengthSync(), greaterThan(100));
    }
    final text = File(saved.last).readAsStringSync();
    expect(text, contains('Em ăn cơm chưa?'));
    expect(text, contains('độ chắc 1.00'));
    expect(savedClips(tmp.path).length, 3);
    expect(clipCount(saved), 1);
    await end();
    expect(host.events.any((e) => e.contains('Đo micro Tôi: ') && e.contains('1 câu')), isTrue);
    expect(host.events.any((e) => e.contains('Đo micro Đối tác: ')), isTrue);
    expect(guest.events.any((e) => e.contains('Đo micro máy khách: ')), isTrue);
  });

  test('câu bị bỏ có ghi lý do trong nhật ký, không kèm nội dung', () async {
    await connect('headset');
    await waitFor(() => stt.values.every((s) => s.loud > 3));
    stt['host']!
      ..say('오늘 날씨가 정말 좋네요', 'ko')
      ..end();
    await waitFor(() => host.events.any((e) => e.contains('Bỏ một câu ở micro Tôi')));
    final line = host.events.firstWhere((e) => e.contains('Bỏ một câu'));
    expect(line, contains('other_language (ko'));
    expect(line, isNot(contains('날씨')));
    await end();
  });
}
