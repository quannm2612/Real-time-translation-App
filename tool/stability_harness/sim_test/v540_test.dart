// Bản 5.40: luôn nén âm thanh (có thể tắt), máy khách tự nén, đo điện, bớt việc chạy ngầm.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:kovi_talk/diagnostics/power_meter.dart';
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/link/protocol.dart';
import 'package:kovi_talk/pipeline/speaker_stream.dart';
import 'package:kovi_talk/stt/ogg_opus.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:kovi_talk/stt/stt_source.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:test/test.dart';

import 'chaos_kit.dart' show waitFor;
import 'link_session_sim_test.dart' as sim;
import 'pause_test.dart' show EchoTranslator;
import 'soniox_resilience_test.dart' show BlackholeProxy, FakeSoniox;
import 'stt_translation_test.dart' show FakeStt;
import 'v533_test.dart' show FakeOpus, OggSoniox, parseOgg;
import 'weak_signal_test.dart' show ThrottleProxy;

Uint8List numbered(int i) => Uint8List(3200)..buffer.asByteData().setUint32(0, i);
int numberOf(Uint8List b, [int at = 0]) => ByteData.sublistView(b).getUint32(at);

/// Bộ mã hóa giả: gói đầu mang số của mẩu âm thanh; thời gian mã hóa thay đổi để lộ lỗi thứ tự.
class NumberOpus implements OpusEncoder {
  static int open = 0;
  static final List<int> bitrates = [];
  static int failAt = -1;
  int _k = 0;
  NumberOpus(int bitrate) {
    open++;
    bitrates.add(bitrate);
  }
  @override
  Future<List<Uint8List>?> encode(Uint8List pcm) async {
    await Future<void>.delayed(Duration(milliseconds: const [1, 12, 3, 25][_k++ % 4]));
    final i = numberOf(pcm);
    if (i == failAt) return null;
    return [
      Uint8List.fromList([0xF8, ...pcm.sublist(0, 4)]),
      for (var j = 0; j < 4; j++) Uint8List.fromList([0xF8, 1]),
    ];
  }

  @override
  Future<List<Uint8List>> flush() async => const [];
  @override
  void close() => open--;
}

/// Nhận dạng giả nhận cả hai kiểu âm thanh.
class BothStt extends FakeStt implements OpusAudioSink {
  bool opus = true;
  final List<int> got = [];
  int pcm = 0, packed = 0;
  final List<int> finalizedAfter = [];
  @override
  bool get acceptsOpus => opus;
  @override
  void sendAudio(Uint8List b) {
    pcm++;
    got.add(numberOf(b));
  }

  @override
  void sendOpus(OpusChunk c) {
    packed++;
    got.add(numberOf(c.packets.first, 1));
  }

  @override
  void finalize() => finalizedAfter.add(got.isEmpty ? -1 : got.last);
}

void main() {
  test('gói âm thanh nén: mã hóa / giải mã khớp, gói hỏng trả null', () {
    final c = OpusChunk([Uint8List.fromList([0xF8, 1, 2]), Uint8List.fromList([0xF8])], 0.5);
    final body = c.encode();
    final back = OpusChunk.decode(body)!;
    expect(back.packets, c.packets);
    expect(back.level, closeTo(0.5, 0.001));
    expect(back.ms, 40);
    expect(OpusChunk.decode(const OpusChunk([], 0).encode())!.packets, isEmpty);
    expect(OpusChunk.decode(Uint8List(1)), isNull);
    expect(OpusChunk.decode(Uint8List.sublistView(body, 0, body.length - 1)), isNull);
    expect(OpusChunk.decode(Uint8List.fromList([0, 0, 0, 0])), isNull);
  });

  group('Soniox luôn nén', () {
    late OggSoniox soniox;
    late SonioxStream stt;
    ThrottleProxy? proxy;
    Timer? mic;
    final bitrates = <int>[];
    final events = <String>[];

    setUp(() async {
      bitrates.clear();
      events.clear();
      soniox = OggSoniox();
      await soniox.start();
      SonioxStream.opusFactory = (b) async {
        bitrates.add(b);
        return FakeOpus();
      };
    });
    tearDown(() async {
      mic?.cancel();
      await stt.stop();
      await proxy?.close();
      proxy = null;
      await soniox.server.close();
      SonioxStream.opusFactory = null;
    });

    void open({bool compress = true, int? port, bool talk = true}) {
      stt = SonioxStream(
          apiKey: 'k',
          label: 'guest',
          startRequest: buildSonioxStartRequest(),
          url: 'ws://127.0.0.1:${port ?? soniox.server.port}',
          onEvent: events.add,
          compress: compress);
      stt.start();
      final loud = Uint8List(3200);
      for (var i = 0; i < 1600; i++) {
        ByteData.sublistView(loud).setInt16(i * 2, i % 40 < 20 ? 8000 : -8000, Endian.little);
      }
      if (talk) mic = Timer.periodic(const Duration(milliseconds: 100), (_) => stt.sendAudio(loud));
    }

    test('mạng tốt: ngay phiên đầu là Opus 64 kbps, không tính là âm thanh nhẹ', () async {
      open();
      await waitFor(() => (soniox.audio[0]?.length ?? 0) > 300);
      expect(soniox.configs[0]!['audio_format'], 'auto');
      expect(stt.opusNow && stt.acceptsOpus, isTrue);
      expect(stt.lowBandwidth || stt.lowBandwidthWanted, isFalse);
      expect(bitrates.toSet(), {opusNormalBitrate});
      expect(events.where((e) => e.contains('64 kbps')).length, 1);
    });

    test('tắt nén: gửi âm thanh gốc', () async {
      open(compress: false);
      await waitFor(() => (soniox.audio[0]?.length ?? 0) > 6000);
      expect(soniox.configs[0]!['audio_format'], 'pcm_s16le');
      expect(stt.opusNow || stt.acceptsOpus, isFalse);
    });

    test('mạng yếu: phiên mới hạ xuống 32 kbps', () async {
      proxy = ThrottleProxy(soniox.server.port, upBytesPerSec: 500, delay: const Duration(milliseconds: 100));
      await proxy!.start();
      open(port: proxy!.port);
      await waitFor(() => stt.lowBandwidth, timeout: const Duration(seconds: 25));
      expect(stt.opusNow, isTrue);
      expect(bitrates.last, opusLowBitrate);
      expect(events.any((e) => e.contains('32 kbps')), isTrue);
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('Soniox từ chối Opus (400) → gửi âm thanh gốc, không dừng, không lùi nấc cấu hình', () async {
      soniox.rejectAuto = true;
      open();
      await waitFor(() => soniox.configs.values.any((c) => c['audio_format'] == 'pcm_s16le'));
      await waitFor(() => stt.connected);
      expect(stt.opusDisabled, isTrue);
      expect(stt.acceptsOpus, isFalse);
      expect(stt.tier.level, 0);
      expect(stt.lowBandwidth, isFalse);
    });

    test('Soniox bận (429) không phải lỗi định dạng: vẫn nén khi nối lại', () async {
      final busy = FakeSoniox();
      var n = 0;
      busy.onMessage = (ws, i, m) {
        if (i == 0 && m is String && m.contains('audio_format')) {
          ws.add(jsonEncode({'error_code': 503, 'error_message': 'Service busy'}));
          ws.close();
        } else if (i > 0 && m is String && m.contains('"auto"')) {
          n++;
        }
      };
      await busy.start();
      open(port: busy.port);
      await waitFor(() => n > 0);
      expect(stt.opusDisabled, isFalse);
      await busy.close();
    });

    test('gói nén sẵn đi thẳng, đúng thứ tự, lệnh chốt câu đi sau; không qua bộ mã hóa', () async {
      open(talk: false);
      // Gửi cả lúc chưa nối xong
      for (var i = 0; i < 20; i++) {
        stt.sendOpus(OpusChunk([for (var k = 0; k < 5; k++) Uint8List.fromList([0xF8, i, k])], 0.6));
        if (i == 10) await waitFor(() => stt.connected);
      }
      stt.finalize();
      await waitFor(() => soniox.order[0]?.any((x) => x.contains('finalize')) ?? false);
      final (granule, packets) = parseOgg(soniox.audio[0]!.toBytes());
      expect(packets.skip(2).map((p) => [p[1], p[2]]), [for (var i = 0; i < 20; i++) for (var k = 0; k < 5; k++) [i, k]]);
      expect(granule, 20 * 5 * 960);
      expect(soniox.order[0]!.last, contains('finalize'));
    });

    test('phiên đang gửi âm thanh gốc: gói nén bị bỏ, không làm hỏng luồng', () async {
      open(compress: false, talk: false);
      await waitFor(() => stt.connected);
      stt.sendOpus(OpusChunk([Uint8List.fromList([0xF8, 1])], 0.6));
      stt.sendAudio(Uint8List(3200));
      await waitFor(() => (soniox.audio[0]?.length ?? 0) > 0);
      expect(soniox.audio[0]!.length, 3200);
      expect(stt.droppedMs, 20);
    });
  });

  group('cả phiên hai máy', () {
    late Directory tmp;
    late BothStt stt;
    late BlackholeProxy proxy;
    late LinkSession host, guest;
    Timer? mic;
    var n = 0;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('kovi_540');
      sim.native = sim.FakeNative(tmp.path);
      FakePlatform.reset();
      FakePlatform.methodHandlers['kovi/native'] = sim.native.handle;
      LinkSession.stallTimeoutMs = 1500;
      LinkSession.debugSttFactory = (speaker, own) => speaker == 'guest' ? stt = BothStt() : FakeStt();
      LinkSession.debugRouterFactory = () => TranslationRouter(primary: EchoTranslator());
      SonioxStream.opusFactory = (b) async => NumberOpus(b);
      NumberOpus.open = 0;
      NumberOpus.failAt = -1;
      NumberOpus.bitrates.clear();
      n = 0;
    });
    tearDown(() {
      mic?.cancel();
      LinkSession.stallTimeoutMs = 5000;
      LinkSession.debugSttFactory = null;
      LinkSession.debugRouterFactory = null;
      SonioxStream.opusFactory = null;
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<void> connect() async {
      host = LinkSession.host(sim.localSettings());
      await host.start();
      final p = host.pairing!;
      proxy = BlackholeProxy(p.port);
      await proxy.start();
      guest = LinkSession.guest(PairingInfo(
          ssid: p.ssid, passphrase: p.passphrase, security: p.security, hostIp: '127.0.0.1', port: proxy.port, secret: p.secret, code: p.code));
      await guest.start();
      sim.wifiEvent('available', gateway: '127.0.0.1');
      await waitFor(() => host.connected && guest.connected);
      mic = Timer.periodic(const Duration(milliseconds: 50), (_) => FakePlatform.emit('kovi/mic', numbered(n++)));
    }

    Future<void> stall(int forMs) async {
      final before = guest.reconnects;
      proxy.blackhole = true;
      await Future<void>.delayed(Duration(milliseconds: forMs));
      proxy.blackhole = false;
      await waitFor(() => guest.reconnects > before && host.connected && guest.connected, timeout: const Duration(seconds: 15));
    }

    Future<void> end() async {
      mic?.cancel();
      await proxy.close();
      await guest.stop();
      await host.stop();
      expect(NumberOpus.open, 0, reason: 'mọi bộ mã hóa đã đóng');
    }

    void complete() => expect(stt.got, [for (var i = stt.got.first; i <= stt.got.last; i++) i]);

    test('máy khách tự nén 64 kbps, máy chủ chỉ chuyển tiếp; đủ và đúng thứ tự', () async {
      await connect();
      await waitFor(() => stt.packed > 20);
      mic!.cancel();
      await waitFor(() => stt.got.last == n - 1);
      complete();
      expect(NumberOpus.bitrates, [64000]);
      await end();
    });

    test('khựng rồi nối lại hai lần: mọi gói tới đúng một lần, đúng thứ tự', () async {
      await connect();
      await waitFor(() => stt.packed > 10);
      await stall(2500);
      await waitFor(() => stt.got.last > n - 6);
      await stall(2500);
      mic!.cancel();
      await waitFor(() => stt.got.last == n - 1);
      complete();
      expect(guest.events.where((e) => e.contains('Gửi bù')).length, 2);
      await end();
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('Soniox chuyển sang âm thanh gốc / máy chủ bật nghe trực tiếp → máy khách thôi nén, rồi nén lại', () async {
      await connect();
      await waitFor(() => stt.packed > 5);
      stt.opus = false;
      final pcm = stt.pcm;
      await waitFor(() => stt.pcm > pcm + 5);
      stt.opus = true;
      final packed = stt.packed;
      await waitFor(() => stt.packed > packed + 5);
      host.setPlayIncoming(true);
      final pcm2 = stt.pcm;
      await waitFor(() => stt.pcm > pcm2 + 5);
      mic!.cancel();
      await waitFor(() => stt.got.last == n - 1);
      complete();
      await end();
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('Giữ để nói khi nén: đủ câu, lệnh chốt đi sau tiếng cuối', () async {
      await connect();
      await waitFor(() => stt.packed > 5);
      guest.setPushToTalk(true);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final from = n;
      guest.pressToTalk();
      await Future<void>.delayed(const Duration(milliseconds: 700));
      guest.releaseToTalk();
      final to = n;
      await waitFor(() => stt.finalizedAfter.isNotEmpty);
      expect(stt.got.toSet().containsAll([for (var i = from + 1; i < to; i++) i]), isTrue, reason: '$from–$to: ${stt.got}');
      expect(stt.finalizedAfter.last, greaterThanOrEqualTo(to - 1));
      await end();
    });

    test('bộ mã hóa của máy khách hỏng giữa chừng → gửi âm thanh gốc, không mất gói nào', () async {
      NumberOpus.failAt = 40;
      await connect();
      await waitFor(() => stt.got.isNotEmpty && stt.got.last > 60);
      mic!.cancel();
      await waitFor(() => stt.got.last == n - 1);
      complete();
      expect(stt.packed, greaterThan(0));
      expect(guest.events.any((e) => e.contains('Bộ mã hóa Opus báo lỗi')), isTrue);
      await end();
    });

    test('tạm dừng rồi tiếp tục: vẫn nén', () async {
      await connect();
      await waitFor(() => stt.packed > 5);
      await host.setPaused(true);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await host.setPaused(false);
      final fresh = stt;
      await waitFor(() => fresh.packed > 5);
      await end();
    });

    test('màn hình tắt: không cập nhật giao diện dày, vẫn nhận đủ âm thanh; mở lại là cập nhật ngay', () async {
      await connect();
      await waitFor(() => stt.packed > 5);
      var updates = 0;
      host.addListener(() => updates++);
      host.didChangeAppLifecycleState(AppLifecycleState.paused);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      updates = 0;
      final got = stt.got.length;
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(updates, lessThan(10), reason: 'bản cũ ~18 lần trong 3 giây');
      expect(stt.got.length, greaterThan(got + 30));
      updates = 0;
      host.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(updates, 1);
      await end();
    });

    test('đo điện: ghi tổng kết khi kết thúc', () async {
      final every = LinkSession.healthEverySeconds;
      addTearDown(() => LinkSession.healthEverySeconds = every);
      LinkSession.healthEverySeconds = 1;
      FakePlatform.methodHandlers['kovi/native'] = (method, args) async => method == 'deviceHealth'
          ? {'level': 60, 'charging': false, 'temp_c': 30.0, 'thermal': 0, 'volt_mv': 4000, 'current': -500, 'screen_on': false}
          : await sim.native.handle(method, args);
      await connect();
      await Future<void>.delayed(const Duration(milliseconds: 3500));
      await end();
      expect(host.events.any((e) => e.contains('Điện cả phiên: màn hình tắt') && e.contains('~500 mA (2.0 W')), isTrue,
          reason: host.events.where((e) => e.contains('Điện')).join('\n'));
    });
  });

  test('hẹn giờ chốt câu chỉ chạy khi có câu dở, câu vẫn được chốt sau khi im', () async {
    final stt = FakeStt();
    final done = <String>[];
    var timers = 0;
    late SpeakerStream s;
    await runZoned(() async {
      s = SpeakerStream(
          speaker: 'host', ownLanguage: 'vi', stt: stt, onSentence: (c) => done.add(c.text), onLive: (_) {}, onStatus: (_) {});
      s.start();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(timers, 0, reason: 'chưa ai nói thì không hẹn giờ');
      for (var i = 1; i <= 2; i++) {
        stt.say('Hôm nay trời đẹp quá.', 'vi');
        await waitFor(() => done.length == i, timeout: const Duration(seconds: 6));
        expect(timers, i);
      }
      await s.stop();
    }, zoneSpecification: ZoneSpecification(createPeriodicTimer: (self, parent, zone, d, f) {
      timers++;
      return parent.createPeriodicTimer(zone, d, f);
    }));
  });

  group('đo điện', () {
    test('mA và µA, dấu nào cũng được; giá trị vô lý thì bỏ', () {
      expect(PowerMeter.milliamps(-350), 350);
      expect(PowerMeter.milliamps(612000), 612);
      expect(PowerMeter.milliamps(0), isNull);
      expect(PowerMeter.milliamps(-2147483648), isNull);
      expect(PowerMeter.milliamps(null), isNull);
    });

    test('5 phút ghi một dòng, tách theo tình trạng; đang sạc thì không tính', () {
      final p = PowerMeter();
      final lines = <String>[];
      for (var t = 0; t <= 600; t += 20) {
        final on = t < 100;
        final line = p.add({'current': on ? -900 : -600, 'volt_mv': 4000, 'screen_on': on, 'level': 50}, 'đang dịch', t * 1000);
        if (line != null) lines.add(line);
      }
      expect(lines.length, 2);
      expect(lines[0], contains('màn hình tắt, đang dịch ~600 mA (2.4 W'));
      expect(lines[0], contains('màn hình sáng, đang dịch ~900 mA (3.6 W'));
      expect(lines[1], isNot(contains('màn hình sáng')));
      expect(p.add({'current': 1500, 'charging': true}, 'x', 700000), isNull);
      expect(p.summary(), contains('Điện cả phiên'));
      expect(PowerMeter().summary(), isNull);
    });
  });
}
