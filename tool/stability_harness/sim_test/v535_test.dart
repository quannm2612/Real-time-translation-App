// Bản 5.35: máy khách giữ âm thanh gần nhất và gửi bù sau khi rớt kết nối – không mất, không trùng, đúng thứ tự.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:kovi_talk/link/audio_resend.dart';
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/link/protocol.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:test/test.dart';

import 'chaos_kit.dart' show RawServer, waitFor;
import 'link_session_sim_test.dart' as sim;
import 'pause_test.dart' show EchoTranslator;
import 'soniox_resilience_test.dart' show BlackholeProxy, FakeSoniox;
import 'stt_translation_test.dart' show FakeStt;

/// Gói micro mang số của nó ở 4 byte đầu.
Uint8List numbered(int i) => Uint8List(3200)..buffer.asByteData().setUint32(0, i);

/// Nhận dạng giả: ghi lại số của từng gói âm thanh nhận được và lúc chốt câu.
class NumberStt extends FakeStt {
  final List<int> got = [];
  final List<int> finalizedAfter = [];
  @override
  void sendAudio(Uint8List pcm) => got.add(ByteData.sublistView(pcm).getUint32(0));
  @override
  void finalize() => finalizedAfter.add(got.isEmpty ? -1 : got.last);
}

SentAudio item(int seq, {int time = 0, bool? pressed}) => SentAudio(seq, time, numbered(seq), pressed);

void main() {
  group('bộ đệm', () {
    test('giữ 12 giây gần nhất, lấy từ số gói yêu cầu, bỏ gói thu đã lâu', () {
      final b = AudioResendBuffer();
      for (var i = 0; i < 300; i++) {
        b.add(item(i, time: i * 100));
      }
      expect(b.lengthMs, 12000);
      expect(b.from(0, 30000).first.seq, 180);
      expect(b.from(290, 30000).map((a) => a.seq), [for (var i = 290; i < 300; i++) i]);
      expect(b.from(0, 60000), isEmpty, reason: 'micro tắt 30 giây (cuộc gọi): âm thanh cũ không còn ích');
      b.clear();
      expect(b.from(0, 0), isEmpty);
    });

    test('Giữ để nói: chỉ giữ lúc bấm và đuôi 3 gói sau khi buông', () {
      final items = [
        for (var i = 0; i < 5; i++) item(i, pressed: false),
        for (var i = 5; i < 8; i++) item(i, pressed: true),
        for (var i = 8; i < 20; i++) item(i, pressed: false),
      ];
      expect(dropUnpressed(items).map((a) => a.seq), [5, 6, 7, 8, 9, 10]);
      expect(dropUnpressed([for (var i = 0; i < 4; i++) item(i)]).length, 4);
    });

    test('máy chủ bỏ gói trùng; luồng mới đếm lại từ đầu; máy khách bản cũ nhận hết', () {
      final c = AudioReceiveCursor();
      expect([c.accept(0), c.accept(0)], [true, true]);
      c.open('a');
      expect([c.accept(0), c.accept(1), c.accept(1), c.accept(0), c.accept(5)], [true, true, false, false, true]);
      c.open('a');
      expect(c.accept(5), isFalse);
      c.open('b');
      expect(c.accept(0), isTrue);
    });
  });

  group('cả phiên hai máy', () {
    late Directory tmp;
    late NumberStt guestStt;
    late BlackholeProxy proxy;
    late LinkSession host, guest;
    Timer? mic;
    var n = 0;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('kovi_resend');
      sim.native = sim.FakeNative(tmp.path);
      FakePlatform.reset();
      FakePlatform.methodHandlers['kovi/native'] = sim.native.handle;
      LinkSession.stallTimeoutMs = 1500;
      LinkSession.debugSttFactory = (speaker, own) => speaker == 'guest' ? guestStt = NumberStt() : FakeStt();
      LinkSession.debugRouterFactory = () => TranslationRouter(primary: EchoTranslator());
      n = 0;
    });
    tearDown(() async {
      mic?.cancel();
      LinkSession.stallTimeoutMs = 5000;
      LinkSession.debugSttFactory = null;
      LinkSession.debugRouterFactory = null;
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    /// Hai máy nối nhau qua một đường truyền có thể "khựng" (nuốt dữ liệu mà không đóng kết nối).
    Future<void> connect() async {
      host = LinkSession.host(sim.localSettings());
      await host.start();
      final p = host.pairing!;
      proxy = BlackholeProxy(p.port);
      await proxy.start();
      guest = LinkSession.guest(PairingInfo(
          ssid: p.ssid,
          passphrase: p.passphrase,
          security: p.security,
          hostIp: '127.0.0.1',
          port: proxy.port,
          secret: p.secret,
          code: p.code));
      await guest.start();
      sim.wifiEvent('available', gateway: '127.0.0.1');
      await waitFor(() => host.connected && guest.connected);
    }

    void startMic() =>
        mic = Timer.periodic(const Duration(milliseconds: 50), (_) => FakePlatform.emit('kovi/mic', numbered(n++)));

    Future<void> end() async {
      mic?.cancel();
      await proxy.close(); // trước, để máy khách không nối lại lúc máy chủ đã đóng
      await guest.stop();
      await host.stop();
    }

    /// Khựng [forMs] rồi thông lại, chờ nối lại.
    Future<void> stall(int forMs) async {
      final before = guest.reconnects;
      proxy.blackhole = true;
      await Future<void>.delayed(Duration(milliseconds: forMs));
      proxy.blackhole = false;
      await waitFor(() => guest.reconnects > before && host.connected && guest.connected,
          timeout: const Duration(seconds: 15));
    }

    test('khựng vài giây rồi nối lại, hai lần liền: mọi gói tới máy chủ đúng một lần, đúng thứ tự', () async {
      await connect();
      startMic();
      await waitFor(() => guestStt.got.length > 20);
      await stall(2500);
      await waitFor(() => guestStt.got.last > n - 5);
      await stall(2500);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      mic!.cancel();
      await waitFor(() => guestStt.got.last == n - 1);
      final first = guestStt.got.first;
      expect(guestStt.got, [for (var i = first; i < n; i++) i]);
      expect(guest.resentAudioMs, greaterThan(3000));
      expect(host.resentAudioMs, guest.resentAudioMs);
      expect(guest.events.where((e) => e.contains('Gửi bù')).length, 2);
      expect(guest.events.any((e) => e.contains('mất hẳn')), isFalse);
      expect(host.events.where((e) => e.contains('Máy khách gửi bù')).length, 2);
      expect(host.events.any((e) => e.contains('Âm thanh máy khách tới máy chủ chậm')), isFalse,
          reason: 'âm thanh gửi bù không tính là đường truyền chậm');
      await end();
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('rớt lâu hơn bộ đệm: bù phần cuối, báo phần đầu mất hẳn', () async {
      final keep = AudioResendBuffer.keepMs;
      addTearDown(() => AudioResendBuffer.keepMs = keep);
      AudioResendBuffer.keepMs = 3000; // 30 gói = 1,5 giây ở nhịp micro của bài này
      await connect();
      startMic();
      await waitFor(() => guestStt.got.length > 10);
      await stall(4500);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      mic!.cancel();
      await waitFor(() => guestStt.got.last == n - 1);
      final got = guestStt.got;
      final jumps = [for (var i = 1; i < got.length; i++) if (got[i] != got[i - 1] + 1) got[i] - got[i - 1]];
      expect(jumps.length, 1, reason: 'một khoảng mất duy nhất');
      expect(guest.events.any((e) => e.contains('mất hẳn')), isTrue);
      await end();
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('Giữ để nói: câu nói trong lúc rớt được gửi bù và chốt, phần nói lúc không bấm thì không', () async {
      await connect();
      guest.setPushToTalk(true);
      startMic();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(guestStt.got, isEmpty);
      proxy.blackhole = true;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final from = n;
      guest.pressToTalk();
      await Future<void>.delayed(const Duration(milliseconds: 1000));
      guest.releaseToTalk();
      final to = n;
      await stall(1700);
      await waitFor(() => guestStt.finalizedAfter.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      final got = guestStt.got;
      expect(got.toSet().containsAll([for (var i = from; i < to; i++) i]), isTrue, reason: 'đủ câu đã nói: $got');
      expect(got.first, greaterThanOrEqualTo(from));
      expect(got.where((i) => i >= to).length, lessThan(14), reason: 'chỉ thêm đuôi ngắn (~0,3 giây) sau khi buông: $got');
      await end();
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('đang giữ nút lúc nối lại: nói tiếp vẫn được nhận', () async {
      await connect();
      guest.setPushToTalk(true);
      startMic();
      guest.pressToTalk();
      await waitFor(() => guestStt.got.length > 5);
      await stall(2500);
      final at = n;
      await waitFor(() => guestStt.got.last > at + 5);
      expect(guestStt.got, [for (var i = guestStt.got.first; i <= guestStt.got.last; i++) i]);
      await end();
    }, timeout: const Timeout(Duration(seconds: 60)));
  });

  test('máy chủ bản 5.34 (hello không có số gói): gửi trực tiếp ngay, không gửi bù', () async {
    final tmp = Directory.systemTemp.createTempSync('kovi_resend');
    sim.native = sim.FakeNative(tmp.path);
    FakePlatform.reset();
    FakePlatform.methodHandlers['kovi/native'] = sim.native.handle;
    final server = await RawServer.start();
    final guest = LinkSession.guest(PairingInfo(
        ssid: 'S', passphrase: 'matkhau123', security: 'wpa2', hostIp: '127.0.0.1', port: server.port, secret: server.secret, code: 'ABCDEF', mode: 'tether'));
    await guest.start();
    sim.wifiEvent('available', gateway: '127.0.0.1');
    await waitFor(() => guest.connected);
    var n = 0;
    final mic = Timer.periodic(const Duration(milliseconds: 20), (_) => FakePlatform.emit('kovi/mic', numbered(n++)));
    List<int> seqs(int peer) =>
        [for (final p in server.peers[peer].received) if (p.type == PacketType.audio) ByteData.sublistView(p.body).getUint32(0)];
    LinkSession.resumeWait = const Duration(seconds: 20); // phải gửi ngay khi có hello, không nhờ hết giờ chờ
    addTearDown(() => LinkSession.resumeWait = const Duration(seconds: 2));
    await waitFor(() => seqs(0).length > 10, timeout: const Duration(seconds: 6));
    await server.peers[0].close();
    await waitFor(() => server.peers.length > 1 && seqs(1).length > 10, timeout: const Duration(seconds: 6));
    mic.cancel();
    final controls = [
      for (final p in server.peers[1].received) if (p.type == PacketType.control) jsonDecode(utf8.decode(p.body)) as Map
    ];
    expect(controls.any((c) => c.containsKey('resend')), isFalse);
    expect(guest.events.any((e) => e.contains('Gửi bù')), isFalse);
    await guest.stop();
    await server.close();
    tmp.deleteSync(recursive: true);
  });

  group('Soniox: âm thanh gửi bù dồn một lượt', () {
    Future<SonioxStream> run({required bool announce}) async {
      final server = FakeSoniox();
      final bytes = <int, int>{};
      server.onMessage = (ws, i, m) {
        if (m is! List<int>) return;
        final b = bytes[i] = (bytes[i] ?? 0) + m.length;
        // Như Soniox thật: nhận dồn thì một lúc sau mới báo tiến độ
        Timer(const Duration(milliseconds: 600), () {
          try {
            ws.add('{"tokens":[],"total_audio_proc_ms":${b ~/ 32}}');
          } catch (_) {}
        });
      };
      await server.start();
      final s = SonioxStream(apiKey: 'k', label: 'guest', startRequest: buildSonioxStartRequest(), url: server.url);
      s.start();
      final mic = Timer.periodic(const Duration(milliseconds: 100), (_) => s.sendAudio(Uint8List(3200)));
      await waitFor(() => s.hasLag);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (announce) s.expectCatchUp(10000);
      for (var i = 0; i < 100; i++) {
        s.sendAudio(Uint8List(3200));
      }
      await waitFor(() => s.heldMs == 0, timeout: const Duration(seconds: 12));
      await waitFor(() => s.lagMs < 1000, timeout: const Duration(seconds: 5));
      mic.cancel();
      await s.stop();
      await server.close();
      return s;
    }

    test('đã báo trước: không bỏ gói nào, không bị coi là mạng chậm', () async {
      final s = await run(announce: true);
      expect(s.droppedMs, 0);
      expect(s.lowBandwidthSwitches, 0);
    });

    test('không báo trước: vẫn chỉ giữ 3 giây như cũ', () async {
      final s = await run(announce: false);
      expect(s.droppedMs, greaterThan(3000));
    });
  });
}
