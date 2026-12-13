// BẢN 5.28: ghi đủ dữ liệu Wi-Fi để biết vì sao máy khách rớt mạng (máy thật 29/11: 9 lần, nhật ký không có số đo).
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/link/protocol.dart';
import 'package:kovi_talk/link/wifi_trail.dart';
import 'package:test/test.dart';

import 'link_session_sim_test.dart' as sim show FakeNative, native, tetherSettings, tmp, wifiEvent;
import 'soniox_resilience_test.dart' show waitFor;

WifiSample s(int sec, int rssi, {int freq = 5745, int mbps = 780, bool on = false}) =>
    WifiSample(atMs: sec * 1000, rssi: rssi, freq: freq, mbps: mbps, screenOn: on);

void main() {
  group('WifiTrail', () {
    test('tóm tắt: các lần đo, kênh, tốc độ, màn hình, lần đo cuối', () {
      final t = WifiTrail();
      expect(t.summary(0), isNull);
      t.add(s(0, -46, on: true));
      expect(t.add(s(5, -58)), isNull);
      expect(t.add(s(10, -74, freq: 5500, mbps: 120)), 5745, reason: 'báo kênh cũ khi vừa đổi kênh');
      expect(
          t.summary(13000),
          '-46 -58 -74 dBm · 5745 → 5500 MHz · 780 → 120 Mbps · màn hình sáng → tắt · '
          'đo lần cuối 3 giây trước');
    });

    test('chỉ giữ 60 giây; ghi rõ khi máy ngủ không đo được', () {
      final t = WifiTrail();
      t.add(s(0, -40));
      t.add(s(30, -50));
      t.add(s(70, -60));
      final text = t.summary(72000)!;
      expect(text, startsWith('-50 -60 dBm'));
      expect(text, contains('có lúc 40 giây không đo được'));
      expect(t.summary(200000), isNull);
    });

    test('không ở trong Wi-Fi nào thì không có số đo', () {
      expect(WifiSample.fromInfo(null, 0), isNull);
      expect(WifiSample.fromInfo({'sta_enabled': true, 'screen_on': true}, 0), isNull);
    });
  });

  test('kết quả dò: phân biệt thấy / không thấy / không đọc được', () {
    final found = describeWifiScan({'found': true, 'rssi': -52, 'freq': 5745, 'total': 4, 'on_wifi': false}, 'S202');
    expect(found.text, 'Dò Wi-Fi: THẤY điểm phát "S202" -52 dBm · 5745 MHz nhưng máy chưa tự vào');
    final other = describeWifiScan({'found': true, 'rssi': -52, 'freq': 5745, 'on_wifi': true}, 'S202');
    expect(other.text, contains('đang ở mạng khác'));
    expect(other.kind, isNot(found.kind));
    expect(describeWifiScan({'found': false, 'total': 7}, 'S202').text, contains('KHÔNG thấy điểm phát "S202" (thấy 7'));
    for (final r in ['location_off', 'no_permission', 'empty', 'stale']) {
      expect(describeWifiScan({'reason': r, 'age_s': 95}, 'S202').text, contains('không đọc được kết quả'), reason: r);
    }
  });

  group('phiên Điểm phát di động (Android giả)', () {
    late LinkSession host;
    late LinkSession guest;

    setUp(() async {
      sim.tmp = Directory.systemTemp.createTempSync('kovi_v528');
      sim.native = sim.FakeNative(sim.tmp.path)..tetherIp = '127.0.0.1';
      FakePlatform.reset();
      FakePlatform.methodHandlers['kovi/native'] = sim.native.handle;
      LinkSession.wifiSampleSeconds = 1;
      sim.native.wifi = {'sta_enabled': true, 'rssi': -47, 'freq': 5745, 'link_mbps': 780, 'screen_on': false};
      host = LinkSession.host(sim.tetherSettings());
      await host.start();
      guest = LinkSession.guest(PairingInfo.fromQr(host.pairing!.toQr())!);
      await guest.start();
      sim.wifiEvent('available', gateway: '127.0.0.1');
      await waitFor(() => host.connected && guest.connected);
    });
    tearDown(() async {
      await guest.stop();
      await host.stop();
      LinkSession.wifiSampleSeconds = 5;
      try {
        sim.tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    bool has(LinkSession x, String text) => x.events.any((e) => e.contains(text));

    test('rớt Wi-Fi → ghi sóng trước đó, kết quả dò; vào lại thì tự nối', () async {
      expect(sim.native.lastArgs['wifiWatch'], host.pairing!.ssid);
      // Máy khách (bật sau cùng) phải xin quyền dò Wi-Fi lúc tắt màn hình
      expect((sim.native.lastArgs['serviceStart'] as Map)['wifi_scan'], isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      sim.native.wifi = {'sta_enabled': true, 'screen_on': false}; // hết Wi-Fi: không còn gì để đo
      sim.wifiEvent('lost');
      await waitFor(() => !guest.connected);
      final line = guest.events.firstWhere((e) => e.contains('Sóng Wi-Fi trước khi mất'));
      expect(line, contains('-47'));
      expect(line, contains('5745 MHz'));
      expect(line, contains('màn hình tắt'));

      void scan(Map<String, Object?> m) => FakePlatform.emit('kovi/wifi_events', {'type': 'wifi_scan', ...m});
      scan({'found': false, 'total': 3, 'on_wifi': false});
      scan({'found': false, 'total': 4, 'on_wifi': false});
      scan({'found': true, 'rssi': -50, 'freq': 5745, 'total': 4, 'on_wifi': false});
      await waitFor(() => has(guest, 'THẤY điểm phát'));
      expect(guest.events.where((e) => e.contains('Dò Wi-Fi')).length, 2, reason: 'kết quả giống lần trước thì không ghi lại');

      sim.wifiEvent('available', gateway: '127.0.0.1');
      await waitFor(() => guest.connected && host.connected);
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('tên / cổng mạng / kênh đổi khi TCP vẫn chạy → KHÔNG ngắt kết nối', () async {
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      final before = guest.reconnects;
      int drops() => guest.events.where((e) => e.contains('mất – đang chờ nối lại')).length;
      final dropsBefore = drops();
      sim.native.wifi = {'sta_enabled': true, 'rssi': -60, 'freq': 5500, 'link_mbps': 585, 'screen_on': true};
      sim.wifiEvent('available', gateway: '127.0.0.9');
      sim.wifiEvent('available');
      await waitFor(() => has(guest, 'đổi kênh: 5745 → 5500 MHz'));
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(guest.connected && host.connected, isTrue);
      expect(guest.reconnects, before);
      expect(drops(), dropsBefore);
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('Wi-Fi riêng của máy chủ bật → nhắc trên màn hình, không bíp; tắt → hết nhắc', () async {
      await waitFor(() => has(host, 'Wi-Fi riêng của máy chủ: BẬT, nối mạng 5745 MHz'));
      host.localStatus['mic'] = 'lỗi thật';
      expect(host.warnings.last, contains('nên tắt Wi-Fi'), reason: 'lời nhắc không được đứng trên lỗi thật');
      host.localStatus.remove('mic');
      expect(host.currentProblems().keys, isNot(contains('local:host_wifi')));
      expect(guest.warnings.any((w) => w.contains('nên tắt Wi-Fi')), isFalse);
      sim.native.wifi = {'sta_enabled': false, 'screen_on': true};
      await waitFor(() => has(host, 'Wi-Fi riêng của máy chủ: tắt'));
      expect(host.warnings.any((w) => w.contains('nên tắt Wi-Fi')), isFalse);
      expect(host.events.where((e) => e.contains('Wi-Fi riêng của máy chủ')).length, 2);
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('có Wi-Fi mà không thấy máy chủ → tiếp tục dò điểm phát', () async {
      // Máy khách ở trong một Wi-Fi khác: cổng mạng có đó nhưng không có máy chủ
      final info = host.pairing!;
      final spare = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final deadPort = spare.port;
      await spare.close();
      await guest.stop();
      sim.native.lastArgs.remove('wifiSearch');
      final lostGuest = LinkSession.guest(PairingInfo(
          ssid: info.ssid, passphrase: info.passphrase, security: info.security, hostIp: '127.0.0.1',
          port: deadPort, secret: info.secret, code: info.code, mode: info.mode));
      await lostGuest.start();
      sim.wifiEvent('available', gateway: '127.0.0.1');
      await waitFor(() => sim.native.lastArgs['wifiSearch'] == true, timeout: const Duration(seconds: 20));
      expect(has(lostGuest, 'có thể đang nối nhầm mạng'), isTrue);
      FakePlatform.emit('kovi/wifi_events',
          {'type': 'wifi_scan', 'found': true, 'rssi': -50, 'freq': 5745, 'total': 4, 'on_wifi': true});
      await waitFor(() => has(lostGuest, 'đang ở mạng khác'));
      await lostGuest.stop();
    }, timeout: const Timeout(Duration(seconds: 60)));
  });
}
