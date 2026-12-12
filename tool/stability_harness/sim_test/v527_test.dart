// BẢN 5.27: tai nghe Bluetooth vẫn nối nhưng âm thanh chưa sang (máy thật 29/11 18:54, ngay sau cuộc gọi).
// - App đang tự chuyển / mở lại âm thanh: câu đang chờ được giữ tới 10 giây, có tai nghe thì đọc.
// - Kẹt hẳn: chỉ một câu chờ lâu, các câu sau bỏ sau 2 giây và nhật ký ghi rõ đường phát lúc bỏ.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/link/speech_queue.dart';
import 'package:kovi_talk/pipeline/caption.dart';
import 'package:kovi_talk/version.dart';
import 'package:test/test.dart';

import 'link_session_sim_test.dart' as sim show FakeNative, connectedPair, native, tmp;
import 'soniox_resilience_test.dart' show waitFor;

void main() {
  group('hàng đợi đọc khi đường phát đang khôi phục', () {
    late List<String> spoken;
    late List<String> dropped;
    late bool ready;
    late bool recovering;
    late SpeechQueue q;

    SpeechItem item(String id) {
      final now = DateTime.now().millisecondsSinceEpoch;
      return SpeechItem(id: id, text: 'câu $id', rate: 1, speechEndMs: now, deadlineMs: now + 30000);
    }

    setUp(() {
      spoken = [];
      dropped = [];
      ready = false;
      recovering = true;
      q = SpeechQueue(
        speak: (i, _) => spoken.add(i.id),
        onDrop: (i, reason) => dropped.add('${i.id}:$reason'),
        routeReady: () async => ready,
        routeRecovering: () => recovering,
        routeTimeout: const Duration(milliseconds: 200),
        routeRecoveryTimeout: const Duration(milliseconds: 1500),
      );
    });
    tearDown(() => q.clear());

    test('đang khôi phục: giữ câu quá mức chờ thường, tai nghe về thì đọc đúng một lần, đúng thứ tự', () async {
      q.add(item('a'));
      q.add(item('b'));
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(dropped, isEmpty);
      ready = true;
      await waitFor(() => spoken.isNotEmpty);
      expect(spoken, ['a']);
      q.onFinished('a');
      await waitFor(() => spoken.length == 2);
      expect(spoken, ['a', 'b']);
      expect(dropped, isEmpty);
    });

    test('không có tai nghe: bỏ sau mức chờ thường', () async {
      recovering = false;
      q.add(item('a'));
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(dropped, ['a:route_timeout']);
    });

    test('kẹt hẳn: chỉ câu đầu chờ lâu; tai nghe chạy lại rồi kẹt lần nữa thì lại được chờ lâu', () async {
      q.add(item('a'));
      q.add(item('b'));
      q.add(item('c'));
      await Future<void>.delayed(const Duration(milliseconds: 1000));
      expect(dropped, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 1300)); // 1,5 giây + 0,2 + 0,2
      expect(dropped, ['a:route_timeout', 'b:route_timeout', 'c:route_timeout']);
      expect(q.busy, isFalse);
      ready = true;
      q.add(item('d'));
      await waitFor(() => spoken.contains('d'));
      q.onFinished('d');
      ready = false;
      q.add(item('e'));
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(dropped.length, 3, reason: 'lần kẹt mới: câu e được chờ lâu');
    });

    test('người nghe trả lời / bỏ hết trong lúc chờ lâu → không đọc lại khi tai nghe về', () async {
      q.add(item('a'));
      await Future<void>.delayed(const Duration(milliseconds: 500));
      q.listenerReplied(DateTime.now().millisecondsSinceEpoch);
      expect(dropped, ['a:replied']);
      q.add(item('b'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      q.clear();
      ready = true;
      await Future<void>.delayed(const Duration(milliseconds: 2000));
      expect(spoken, isEmpty);
      expect(dropped, ['a:replied']);
    });
  });

  group('phiên thật (Android giả)', () {
    setUp(() {
      sim.tmp = Directory.systemTemp.createTempSync('kovi_v527');
      sim.native = sim.FakeNative(sim.tmp.path);
      FakePlatform.reset();
      FakePlatform.methodHandlers['kovi/native'] = sim.native.handle;
    });
    tearDown(() {
      try {
        sim.tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    void say(LinkSession host, String id, String text) {
      final now = DateTime.now().millisecondsSinceEpoch;
      host.pipeline!.onCaption(Caption(
          id: id, order: 1, speaker: 'host', sourceLang: 'vi', sourceText: 'Chào $id', speechEndMs: now,
          targetLang: 'ko', translatedText: text, isFinal: true, translatedMs: now));
    }

    test('loa của app đã ở tai nghe nhưng kênh đàm thoại chưa sang: chờ quá 2 giây rồi đọc khi sang xong', () async {
      final (host, guest) = await sim.connectedPair();
      expect(guest.events.any((e) => e.contains('KoVi Talk $appVersion')), isTrue);
      sim.native
        ..ttsHeadset = false
        ..devices = const [
          {'id': 1, 'name': 'Tai nghe Bluetooth', 'bluetooth': true, 'selected': false},
        ];
      say(host, 'x', '안녕');
      await Future<void>.delayed(const Duration(milliseconds: 3500));
      expect(sim.native.spoken, isEmpty);
      expect(guest.events.where((e) => e.contains('TTS drop')), isEmpty);
      sim.native.ttsHeadset = true;
      await waitFor(() => sim.native.spoken.isNotEmpty);
      expect(sim.native.spoken, ['안녕']);
      await guest.stop();
      await host.stop();
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('không có tai nghe: bỏ câu và nhật ký ghi lý do + đường phát', () async {
      final (host, guest) = await sim.connectedPair();
      sim.native.headset = false;
      say(host, 'y', '안녕');
      await waitFor(() => guest.events.any((e) => e.contains('TTS drop')), );
      final line = guest.events.firstWhere((e) => e.contains('TTS drop'));
      expect(line, contains('id=y'));
      expect(line, contains('reason=route_timeout'));
      expect(line, contains('không có tai nghe'));
      expect(sim.native.spoken, isEmpty);
      await guest.stop();
      await host.stop();
    }, timeout: const Timeout(Duration(seconds: 30)));
  });
}
