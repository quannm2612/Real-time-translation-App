// Bản 5.10: tự nghỉ khi im lặng lâu, cảnh báo pin / nóng máy, đổi mạng Wi-Fi ↔ 4G trên máy chủ.
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:kovi_talk/link/device_health.dart';
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/pipeline/host_pipeline.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:test/test.dart';

import 'chaos_kit.dart' show waitFor;
import 'link_session_sim_test.dart' show FakeNative, wifiEvent, localSettings;
import 'pause_test.dart' show CountingStt, EchoTranslator;
import 'soniox_resilience_test.dart' show FakeSoniox;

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

/// 100 ms PCM: [amp] = biên độ (0 = im lặng). 0.3 * 32767 ≈ -10 dBFS (tiếng nói gần micro).
Uint8List pcm(double amp) {
  final b = ByteData(3200);
  for (var i = 0; i < 1600; i++) {
    b.setInt16(i * 2, (sin(i * 2 * pi * 300 / 16000) * amp * 32767).round(), Endian.little);
  }
  return b.buffer.asUint8List();
}

void hostMic(double amp, [int chunks = 1]) {
  for (var i = 0; i < chunks; i++) {
    FakePlatform.emit('kovi/mic', pcm(amp));
  }
}

void networkEvent(String id, String transport) =>
    FakePlatform.emit('kovi/wifi_events', {'type': 'network', 'id': id, 'transport': transport});

void main() {
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kovi_510');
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
    HostPipeline.debugAutoSleepAfter = null;
    HostPipeline.sleepCheckEvery = const Duration(milliseconds: 100);
    LinkSession.healthEverySeconds = 20;
  });

  tearDown(() {
    LinkSession.debugSttFactory = null;
    LinkSession.debugRouterFactory = null;
    HostPipeline.debugAutoSleepAfter = null;
    HostPipeline.sleepCheckEvery = const Duration(seconds: 1);
    LinkSession.healthEverySeconds = 20;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Tự nghỉ khi im lặng', () {
    test('im lặng → nghỉ (đóng Soniox, micro vẫn mở, máy khách được báo); nói → tự chạy lại, không mất chữ đầu',
        () async {
      HostPipeline.debugAutoSleepAfter = const Duration(milliseconds: 800);
      final (host, guest) = await pair();
      final p = host.pipeline!;
      await waitFor(() => p.sleeping, timeout: const Duration(seconds: 4));
      expect(stts.every((s) => s.stopped), isTrue, reason: 'hai phiên Soniox phải đóng');
      expect(native.audioRunning, isTrue, reason: 'micro vẫn nghe để biết khi nào có người nói');
      expect(host.paused, isFalse, reason: 'tự nghỉ khác Tạm dừng');
      await waitFor(() => guest.notices['sleep'] != null);
      expect(host.warnings.any((w) => w.contains('tạm nghỉ')), isTrue);

      // Tiếng ồn nhỏ và tiếng "cạch" ngắn không đánh thức
      final created = stts.length;
      hostMic(0.001, 20);
      hostMic(0.4, 2);
      hostMic(0.001, 5);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(p.sleeping, isTrue);
      expect(stts.length, created);

      // Nói thật → chạy lại, âm thanh vừa nói được gửi bù
      hostMic(0.3, 4);
      await waitFor(() => !p.sleeping);
      expect(stts.length, created + 2);
      await waitFor(() => sttOf('host')!.audio >= 4, timeout: const Duration(seconds: 2));
      await waitFor(() => guest.notices['sleep'] == null);
      expect(p.wakes, 1);
      await guest.stop();
      await host.stop();
    });

    test('máy khách nói cũng đánh thức', () async {
      HostPipeline.debugAutoSleepAfter = const Duration(milliseconds: 600);
      final (host, guest) = await pair();
      final p = host.pipeline!;
      await waitFor(() => p.sleeping, timeout: const Duration(seconds: 4));
      for (var i = 0; i < 4; i++) {
        FakePlatform.emit('kovi/mic', pcm(0.3)); // micro của cả hai máy đều là kênh giả này
      }
      await waitFor(() => !p.sleeping);
      await guest.stop();
      await host.stop();
    });

    test('đang nói thì không nghỉ; câu dịch đang chạy thì không nghỉ', () async {
      HostPipeline.debugAutoSleepAfter = const Duration(milliseconds: 700);
      final (host, guest) = await pair();
      final p = host.pipeline!;
      for (var i = 0; i < 12; i++) {
        sttOf('host')!.say('câu $i', 'vi');
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      expect(p.sleeping, isFalse);
      expect(p.sleeps, 0);
      await waitFor(() => p.sleeping, timeout: const Duration(seconds: 4));
      await guest.stop();
      await host.stop();
    });

    test('bấm Tạm dừng khi đang tự nghỉ → thành tạm dừng thật, tiếng nói không làm chạy lại; Tiếp tục thì chạy', () async {
      HostPipeline.debugAutoSleepAfter = const Duration(milliseconds: 600);
      final (host, guest) = await pair();
      final p = host.pipeline!;
      await waitFor(() => p.sleeping, timeout: const Duration(seconds: 4));
      await host.setPaused(true);
      expect(p.sleeping, isFalse);
      expect(p.paused, isTrue);
      await waitFor(() => guest.notices['sleep'] == null);
      final created = stts.length;
      for (var i = 0; i < 5; i++) {
        p.addHostAudio(pcm(0.3));
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(stts.length, created);
      await host.setPaused(false);
      expect(p.paused, isFalse);
      expect(stts.length, created + 2);
      await guest.stop();
      await host.stop();
    });

    test('"Giữ để nói" bật thì không tự nghỉ; bật "Giữ để nói" khi đang nghỉ → chạy lại', () async {
      HostPipeline.debugAutoSleepAfter = const Duration(milliseconds: 500);
      final (host, guest) = await pair();
      final p = host.pipeline!;
      await waitFor(() => p.sleeping, timeout: const Duration(seconds: 4));
      host.setPushToTalk(true);
      await waitFor(() => !p.sleeping);
      expect(p.streamOf('host')!.pushToTalk, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(p.sleeping, isFalse);
      await guest.stop();
      await host.stop();
    });

    test('máy khách rớt rồi nối lại khi đang nghỉ → vẫn thấy thông báo đang nghỉ', () async {
      LinkSession.stallTimeoutMs = 5000;
      HostPipeline.debugAutoSleepAfter = const Duration(milliseconds: 500);
      final (host, guest) = await pair();
      await waitFor(() => host.pipeline!.sleeping, timeout: const Duration(seconds: 4));
      await waitFor(() => guest.notices['sleep'] != null);
      wifiEvent('lost');
      await waitFor(() => !host.connected);
      guest.notices.clear();
      wifiEvent('available', gateway: '127.0.0.1');
      await waitFor(() => host.connected && guest.connected);
      await waitFor(() => guest.notices['sleep'] != null, timeout: const Duration(seconds: 4));
      await guest.stop();
      await host.stop();
    });

    test('nghỉ / thức dồn dập 30 lần xen bấm Tạm dừng → không lỗi, kết thúc gọn', () async {
      HostPipeline.debugAutoSleepAfter = const Duration(milliseconds: 200);
      final (host, guest) = await pair();
      final p = host.pipeline!;
      final rnd = Random(5);
      for (var i = 0; i < 30; i++) {
        await Future<void>.delayed(Duration(milliseconds: 150 + rnd.nextInt(200)));
        hostMic(0.3, 3);
        if (i % 7 == 3) unawaited(host.setPaused(true));
        if (i % 7 == 5) unawaited(host.setPaused(false));
      }
      await host.setPaused(false);
      expect(p.sleeps, greaterThan(2));
      await guest.stop().timeout(const Duration(seconds: 10));
      await host.stop().timeout(const Duration(seconds: 10));
    });
  });

  group('Pin / nóng máy', () {
    test('ngưỡng có vùng đệm, nhiệt độ vô lý bị bỏ qua', () {
      final h = DeviceHealth();
      expect(h.update({'level': 21, 'charging': false, 'temp_c': 35.0, 'thermal': 0}), isFalse);
      expect(h.update({'level': 20, 'charging': false}), isTrue);
      expect(h.lowBattery, isTrue);
      h.update({'level': 22, 'charging': false});
      expect(h.lowBattery, isTrue, reason: 'chưa đủ 25% thì vẫn cảnh báo');
      h.update({'level': 22, 'charging': true});
      expect(h.lowBattery, isFalse, reason: 'cắm sạc thì thôi');
      h.update({'level': 22, 'charging': false, 'temp_c': 41.5, 'thermal': 1});
      expect(h.lowBattery, isFalse, reason: '22% > 20%: không bật lại');
      expect(h.hot, isFalse);
      h.update({'level': 50, 'temp_c': 42.0, 'thermal': 1});
      expect(h.hot, isTrue);
      h.update({'level': 50, 'temp_c': 41.0, 'thermal': 0});
      expect(h.hot, isTrue, reason: 'chưa nguội dưới 40°C');
      h.update({'level': 50, 'temp_c': 39.0, 'thermal': 0});
      expect(h.hot, isFalse);
      h.update({'level': 50, 'temp_c': 0.0, 'thermal': 3});
      expect(h.hot, isTrue, reason: 'Android báo nóng nặng');
      expect(h.tempC, isNull);
      expect(h.ownOnHost(), isNull, reason: 'từ 5.22 nóng máy chỉ ghi nhật ký, không cảnh báo');
      h.update({'level': null, 'temp_c': 'x', 'thermal': null});
      expect(h.hot, isFalse);
      expect(h.level, 50, reason: 'thiếu số liệu thì giữ số cũ');
    });

    test('máy chủ pin yếu / nóng → hiện trên máy chủ và báo máy khách; cắm sạc, nguội → hết', () async {
      LinkSession.healthEverySeconds = 1;
      final (host, guest) = await pair();
      native.health = {'level': 15, 'charging': false, 'temp_c': 44.0, 'thermal': 2};
      await waitFor(() => host.localStatus['battery'] != null, timeout: const Duration(seconds: 4));
      expect(host.warnings.join(), contains('15%'));
      expect(host.warnings.join(), isNot(contains('nóng')), reason: 'từ 5.22 không cảnh báo nóng máy');
      await waitFor(() => (guest.notices['host_device'] ?? '').contains('15%'));
      native.health = {'level': 16, 'charging': true, 'temp_c': 36.0, 'thermal': 0};
      await waitFor(() => host.localStatus['battery'] == null, timeout: const Duration(seconds: 4));
      await waitFor(() => guest.notices['host_device'] == null);
      await guest.stop();
      await host.stop();
    });

    test('deviceHealth lỗi / treo / trả rác → không ảnh hưởng phiên', () async {
      LinkSession.healthEverySeconds = 1;
      final (host, guest) = await pair();
      native.failTimes['deviceHealth'] = 3;
      await Future<void>.delayed(const Duration(milliseconds: 3500));
      native.health = {'level': 'rác', 'charging': 'x', 'temp_c': double.nan, 'thermal': 'y'};
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      expect(host.connected && guest.connected, isTrue);
      expect(host.localStatus['battery'], isNull);
      await guest.stop();
      await host.stop();
    });
  });

  group('Đổi mạng Wi-Fi ↔ 4G trên máy chủ', () {
    test('sự kiện đổi mạng → chuyển cả hai phiên Soniox sang mạng mới, không ngắt', () async {
      final server = FakeSoniox()
        ..onMessage = (ws, i, m) {
          if (m == '') {
            ws.add('{"tokens": [], "finished": true}');
            ws.close();
          }
        };
      await server.start();
      final socs = <SonioxStream>[];
      LinkSession.debugSttFactory = (speaker, _) {
        final s = SonioxStream(apiKey: 'k', label: speaker, startRequest: const {}, url: server.url);
        socs.add(s);
        return s;
      };
      final (host, guest) = await pair();
      await waitFor(() => socs.length == 2 && socs.every((s) => s.connected));
      networkEvent('100', 'cellular'); // lần đầu: chỉ ghi nhận
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(server.connections, 2);
      networkEvent('101', 'wifi');
      await waitFor(() => host.pipeline!.sonioxHandovers == 2);
      expect(host.networkType, 'wifi');
      expect(host.networkChanges, 1);
      await waitFor(() => server.openNow == 2, timeout: const Duration(seconds: 4));
      networkEvent('101', 'wifi'); // cùng mạng: không làm gì
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(host.networkChanges, 1);
      await guest.stop();
      await host.stop();
      await waitFor(() => server.openNow == 0, timeout: const Duration(seconds: 4));
      await server.close();
    });

    test('đổi mạng khi đang tạm dừng / tự nghỉ / máy khách nhận sự kiện → không lỗi', () async {
      HostPipeline.debugAutoSleepAfter = const Duration(milliseconds: 400);
      final (host, guest) = await pair();
      networkEvent('1', 'cellular');
      await waitFor(() => host.pipeline!.sleeping, timeout: const Duration(seconds: 4));
      networkEvent('2', 'wifi');
      await host.setPaused(true);
      networkEvent('3', 'cellular');
      await host.setPaused(false);
      networkEvent('4', 'wifi');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(host.networkChanges, 3);
      await guest.stop();
      await host.stop();
    });
  });
}
