// BẢN 5.44: micro có tiếng nói mà Soniox không ra chữ → mở phiên mới, không gửi lại đoạn cũ.
import 'dart:async';
import 'dart:typed_data';

import 'package:kovi_talk/stt/soniox.dart';
import 'package:test/test.dart';

import 'soniox_resilience_test.dart' show FakeSoniox, waitFor;

/// 100 ms âm thanh; mẫu đầu tiên là số thứ tự để biết phiên nào nhận đoạn nào.
Uint8List chunk(int n, {required bool loud}) {
  final d = ByteData(3200);
  for (var i = 0; i < 1600; i++) {
    d.setInt16(i * 2, (loud ? 6000 : 60) * (i.isEven ? 1 : -1), Endian.little);
  }
  d.setInt16(0, n, Endian.little);
  return d.buffer.asUint8List();
}

int indexOf(List<int> bytes) => bytes[0] | (bytes[1] << 8);

void main() {
  group('SilentGuard', () {
    /// Trả về các mốc (giây) mà guard đòi mở lại.
    List<double> run(int seconds, double Function(int i) level, {Set<int> words = const {}, SilentGuard? guard}) {
      final g = guard ?? SilentGuard();
      final out = <double>[];
      for (var i = 0; i < seconds * 10; i++) {
        if (words.contains(i)) g.words();
        if (g.add(100, level(i))) {
          out.add(i / 10);
          g.restarted();
        }
      }
      return out;
    }

    double talk(int i) => i % 10 < 5 ? 0.6 : 0.2;

    test('nói mà không ra chữ: mở lại sau ~10 giây, rồi thưa dần, không quá một lần mỗi phút', () {
      final t = run(300, talk);
      expect(t.first, inInclusiveRange(9, 11));
      final gaps = [for (var i = 1; i < t.length; i++) t[i] - t[i - 1]];
      expect(gaps.take(3), [closeTo(20, 1), closeTo(40, 1), closeTo(60, 1)]);
      expect(gaps.skip(2), everyElement(closeTo(60, 1)));
    });

    test('nói nhỏ (-45 dBFS) vẫn tính', () => expect(run(15, (i) => i % 10 < 5 ? 0.27 : 0.08), isNotEmpty));

    test('im lặng, tiếng ồn đều, tiếng động lẻ tẻ: không mở lại', () {
      expect(run(300, (_) => 0.05), isEmpty);
      expect(run(300, (i) => 0.4 + (i % 3) * 0.02), isEmpty);
      expect(run(300, (i) => i % 50 == 0 ? 0.7 : 0.1), isEmpty);
    });

    test('gió to liên tục (không tách được tiếng nói): mở lại sau 20 giây, rồi thưa dần', () {
      final t = run(200, (i) => 0.6 + (i % 3) * 0.02);
      expect(t.first, inInclusiveRange(19, 21));
      expect(t[1] - t[0], closeTo(20, 1));
      expect(t[2] - t[1], closeTo(40, 1));
    });

    test('vẫn ra chữ đều: không mở lại; ra chữ rồi kẹt tiếp thì lại tính từ 10 giây', () {
      expect(run(120, talk, words: {for (var i = 0; i < 1200; i += 60) i}), isEmpty);
      final t = run(60, talk, words: {300});
      expect(t.where((x) => x > 30).first, closeTo(40, 1));
    });
  });

  group('SonioxStream', () {
    late FakeSoniox server;
    late List<String> events, heard;
    late Map<int, List<int>> got;
    final keep = (SilentGuard.firstWaitMs, SilentGuard.voiceNeedMs);

    setUp(() async {
      SilentGuard.firstWaitMs = 3000;
      SilentGuard.voiceNeedMs = 1000;
      server = FakeSoniox();
      events = [];
      heard = [];
      got = {};
      await server.start();
    });
    tearDown(() async {
      SilentGuard.firstWaitMs = keep.$1;
      SilentGuard.voiceNeedMs = keep.$2;
      await server.close();
    });

    /// [reply]: chữ máy chủ giả trả khi phiên [session] nhận mẩu thứ [n] (null = chỉ báo tiến độ).
    void serve(String? Function(int session, int n) reply, {bool progress = true, String? lateWord}) {
      server.onMessage = (ws, i, m) {
        if (m is! List<int>) {
          if (m == '') {
            if (i == 0 && lateWord != null) {
              ws.add('{"tokens":[{"text":"$lateWord","is_final":true,"language":"vi","start_ms":1,"end_ms":2}]}');
            }
            ws.add('{"tokens":[],"finished":true}');
            ws.close();
          }
          return;
        }
        final list = got.putIfAbsent(i, () => [])..add(indexOf(m));
        final w = reply(i, list.length);
        final tok = w == null
            ? ''
            : '{"text":"$w","is_final":true,"language":"vi","start_ms":100,"end_ms":200},{"text":"<end>","is_final":true}';
        ws.add('{"tokens":[$tok]${progress ? ',"total_audio_proc_ms":${list.length * 100}' : ''}}');
      };
    }

    Future<SonioxStream> talkFor(int chunks, {bool Function(int i)? loud, Future<void> Function()? until}) async {
      final s = SonioxStream(
          apiKey: 'k', label: 'guest', startRequest: buildSonioxStartRequest(), url: server.url, onEvent: events.add);
      s.tokens.listen((t) {
        if (t.isFinal && !t.isEndpoint) heard.add(t.text);
      });
      s.start();
      await waitFor(() => s.connected);
      for (var i = 0; i < chunks; i++) {
        s.sendAudio(chunk(i, loud: loud?.call(i) ?? i % 10 < 5));
        await Future<void>.delayed(const Duration(milliseconds: 15));
      }
      return s;
    }

    test('kẹt im → phiên mới nhận tiếp âm thanh, không sót không lặp; chữ trễ của phiên cũ vẫn lấy', () async {
      serve((i, n) => i == 1 && n == 5 ? 'Đi đâu đấy?' : null, lateWord: 'chữ trễ');
      final s = await talkFor(55);
      await waitFor(() => heard.contains('Đi đâu đấy?'));
      expect(s.silentRestarts, 1);
      expect(server.connections, 2);
      expect([...got[0]!, ...got[1]!], [for (var i = 0; i < 55; i++) i], reason: 'liền mạch, không sót không lặp');
      expect(heard, ['chữ trễ', 'Đi đâu đấy?']);
      expect(s.droppedMs, 0);
      expect(events.where((e) => e.contains('không ra chữ')).length, 1);
      expect(events.firstWhere((e) => e.contains('không ra chữ')), contains('micro Đối tác'));
      await s.stop();
    });

    test('vẫn ra chữ, đang im lặng, hoặc Soniox không báo tiến độ (mạng chậm): không mở lại', () async {
      serve((i, n) => n % 15 == 0 ? 'câu $n' : null);
      final a = await talkFor(80);
      await a.stop();
      serve((i, n) => null);
      final b = await talkFor(80, loud: (_) => false);
      await b.stop();
      serve((i, n) => null, progress: false);
      final c = await talkFor(80);
      await c.stop();
      expect([a.silentRestarts, b.silentRestarts, c.silentRestarts], [0, 0, 0]);
      expect(server.connections, 3);
    });

    test('không mở được phiên mới: giữ phiên cũ, vẫn nhận chữ của nó', () async {
      serve((i, n) => n == 60 ? 'Nghe rồi.' : null);
      server.rejectUpgrade = (attempt) => attempt > 0;
      final s = await talkFor(80);
      await waitFor(() => heard.contains('Nghe rồi.'));
      expect(s.connected, isTrue);
      expect(server.connections, 1);
      await s.stop();
    });
  });
}
