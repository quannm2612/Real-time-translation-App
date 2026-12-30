// Bản 5.36: máy khách nối lại không cần quét mã (kể cả khi Android nhảy sang Wi-Fi khác), im lặng không bị tưởng là
// mạng chậm, ghi rõ vì sao chưa nối được, máy chủ báo rõ khi bật Wi-Fi làm tắt điểm phát.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/link/protocol.dart';
import 'package:kovi_talk/link/tcp_link.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:test/test.dart';

import 'chaos_kit.dart' show RawServer, waitFor;
import 'link_session_sim_test.dart' as sim;
import 'soniox_resilience_test.dart' show FakeSoniox;

void main() {
  group('máy khách nối lại', () {
    late Directory tmp;
    late RawServer server;
    late LinkSession guest;

    /// Android trả lời yêu cầu chuyển Wi-Fi: 'joined' (vào được điểm phát) | 'unavailable' | 'silent' | 'refuse'
    var joinAnswer = 'joined';
    final joins = <Map<Object?, Object?>>[];
    var watches = 0;
    const hostGateway = '127.0.0.1';

    bool has(String s) => guest.events.any((e) => e.contains(s));
    int count(String s) => guest.events.where((e) => e.contains(s)).length;

    setUp(() async {
      tmp = Directory.systemTemp.createTempSync('kovi_536');
      sim.native = sim.FakeNative(tmp.path);
      joinAnswer = 'joined';
      joins.clear();
      watches = 0;
      FakePlatform.reset();
      SharedPreferences.store.clear();
      FakePlatform.methodHandlers['kovi/native'] = (method, args) async {
        if (method == 'wifiWatch') watches++;
        if (method == 'wifiJoinHost') {
          joins.add(args as Map<Object?, Object?>);
          if (joinAnswer == 'refuse') return false;
          if (joinAnswer != 'silent') {
            Timer(const Duration(milliseconds: 100), () {
              FakePlatform.emit('kovi/wifi_events', {'type': 'host_join', 'state': joinAnswer});
              if (joinAnswer == 'joined') sim.wifiEvent('available', gateway: hostGateway);
            });
          }
          return true;
        }
        return sim.native.handle(method, args);
      };
      LinkSession.wrongWifiMs = 1500;
      LinkSession.autoJoinGapMs = 2000;
      LinkSession.stallTimeoutMs = 5000;
      server = await RawServer.start();
      final info = PairingInfo(
          ssid: 'Galaxy S202',
          passphrase: 'matkhau123',
          security: 'wpa2',
          hostIp: hostGateway,
          port: server.port,
          secret: server.secret,
          code: 'ABCDEF',
          mode: 'tether');
      SharedPreferences.store['savedTetherWifi'] = LinkSession.savedWifiKey(info); // đã lưu từ lần trước
      guest = LinkSession.guest(info);
      await guest.start();
    });
    tearDown(() async {
      await guest.stop();
      await server.close();
      LinkSession.wrongWifiMs = 8000;
      LinkSession.autoJoinGapMs = 20000;
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<void> connect() async {
      sim.wifiEvent('available', gateway: hostGateway);
      await waitFor(() => guest.connected);
    }

    /// Như máy thật 23/12: điểm phát tắt, Android nhảy sang Wi-Fi khác có internet và ở lì đó.
    /// Trên máy tính mọi 127.x đều tới được máy chủ giả, nên "mạng khác" phải là địa chỉ không ai nghe.
    Future<void> hopAway() async {
      server.acceptAuth = (_) => false;
      sim.wifiEvent('lost');
      sim.wifiEvent('available', gateway: '192.0.2.1');
      await waitFor(() => !guest.connected);
    }

    test('nhảy sang Wi-Fi khác → app tự xin về điểm phát của máy chủ, nối lại, không quét mã', () async {
      await connect();
      await hopAway();
      expect(joins, isEmpty, reason: 'chờ một chút rồi mới xin');
      server.acceptAuth = (_) => true;
      await waitFor(() => joins.isNotEmpty && guest.connected, timeout: const Duration(seconds: 12));
      expect(joins.single, {'ssid': 'Galaxy S202', 'passphrase': 'matkhau123', 'security': 'wpa2'});
      expect(guest.hostJoinBusy, isFalse);
      expect(has('gắn lại Wi-Fi'), isFalse, reason: 'vừa vào mạng, chưa có gì phải gắn lại');
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('chưa từng được cho phép + app chạy nền → chỉ hỏi một lần', () async {
      await connect();
      guest.didChangeAppLifecycleState(AppLifecycleState.paused);
      joinAnswer = 'silent';
      await hopAway();
      await waitFor(() => joins.length == 1, timeout: const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(seconds: 4));
      expect(joins.length, 1);
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('bấm Hủy trên hộp thoại → không tự hỏi nữa; bấm "Nối lại" thì hỏi ngay và vào được', () async {
      await connect();
      joinAnswer = 'unavailable';
      await hopAway();
      await waitFor(() => has('Chưa chuyển được sang Wi-Fi'), timeout: const Duration(seconds: 6));
      expect(guest.message, contains('Nối lại'));
      await Future<void>.delayed(const Duration(seconds: 5));
      expect(joins.length, 1);
      joinAnswer = 'joined';
      server.acceptAuth = (_) => true;
      await guest.reconnect();
      expect(joins.length, 2);
      await waitFor(() => guest.connected);
      expect(has('Bấm "Nối lại"'), isTrue);
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('mất Wi-Fi mà không nhảy sang mạng khác → để Android tự vào lại, app không tự hỏi; nút vẫn dùng được', () async {
      await connect();
      sim.wifiEvent('lost');
      await Future<void>.delayed(const Duration(seconds: 5));
      expect(joins, isEmpty);
      expect(guest.message, contains('Nối lại'));
      await guest.reconnect();
      await waitFor(() => guest.connected);
      expect(joins.length, 1);
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('Android không cho xin (Wi-Fi đang tắt) → bấm nút thì mở Cài đặt Wi-Fi', () async {
      joinAnswer = 'refuse';
      await guest.reconnect();
      expect(sim.native.count('openWifiSettings'), 1);
      expect(guest.hostJoinBusy, isFalse);
      expect(guest.message, contains('Cài đặt Wi-Fi'));
    });

    test('đúng điểm phát mà máy chủ không trả lời (máy đứng) → tự gắn lại Wi-Fi, ghi lý do, không xin đổi mạng', () async {
      LinkSession.wrongWifiMs = 4500;
      await connect();
      final before = watches;
      server.acceptAuth = (_) => false;
      await server.peers.last.close();
      await waitFor(() => watches > before, timeout: const Duration(seconds: 10));
      expect(has('gắn lại Wi-Fi (lần 1)'), isTrue);
      server.acceptAuth = (_) => true;
      sim.wifiEvent('available', gateway: hostGateway);
      await waitFor(() => guest.connected, timeout: const Duration(seconds: 8));
      expect(joins, isEmpty);
      expect(has('Chưa nối được tới 127.0.0.1: mở được kết nối nhưng app máy chủ không trả lời'), isTrue);
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('gắn lại mà Android không báo có Wi-Fi → coi như mất Wi-Fi, không kẹt', () async {
      await connect();
      sim.FakeNative.currentGateway = null;
      server.acceptAuth = (_) => false;
      await server.peers.last.close();
      await waitFor(() => guest.state == 'wifi_lost', timeout: const Duration(seconds: 12));
      server.acceptAuth = (_) => true;
      sim.wifiEvent('available', gateway: hostGateway);
      await waitFor(() => guest.connected, timeout: const Duration(seconds: 8));
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('đang nối bình thường: bấm "Nối lại" không làm gì; đổi chế độ tối được ghi lại', () async {
      await connect();
      await guest.reconnect();
      expect(joins, isEmpty);
      expect(guest.connected, isTrue);
      guest.didChangePlatformBrightness();
      expect(count('đổi chế độ sáng / tối'), 1);
    });
  });

  test('lý do nối hỏng: ghi một dòng, không ghi lặp mỗi lần thử', () async {
    final spare = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = spare.port;
    await spare.close();
    final log = <String>[];
    final g = TcpGuestLink(
        secret: 's', port: port, candidates: const ['127.0.0.1'], networkReady: true, retryDelay: const Duration(milliseconds: 50))
      ..onConnectFail = log.add
      ..start();
    await Future<void>.delayed(const Duration(seconds: 6));
    await g.close();
    // Windows trả "từ chối" sau ~2 giây, sát giờ chờ của app: có thể có hai lý do, mỗi lý do chỉ một dòng
    expect(log, isNotEmpty);
    expect(log.length, lessThanOrEqualTo(2));
    expect(log.toSet().length, log.length);
    expect(log.first, startsWith('Chưa nối được tới 127.0.0.1: '));
  });

  test('máy chủ: bật Wi-Fi làm tắt điểm phát → nói rõ phải tắt Wi-Fi; tắt Wi-Fi rồi → chỉ còn nhắc bật điểm phát', () async {
    final tmp = Directory.systemTemp.createTempSync('kovi_536');
    sim.native = sim.FakeNative(tmp.path);
    FakePlatform.reset();
    FakePlatform.methodHandlers['kovi/native'] = sim.native.handle;
    final sample = LinkSession.wifiSampleSeconds;
    LinkSession.wifiSampleSeconds = 1;
    sim.native.tetherIp = '127.0.0.1';
    sim.native.wifi = {'sta_enabled': false};
    final host = LinkSession.host(sim.tetherSettings());
    await host.start();
    await waitFor(() => host.state == 'waiting');
    sim.native
      ..tetherIp = null
      ..wifi = {'sta_enabled': true};
    await waitFor(() => host.state == 'tether_off');
    expect(host.message, contains('Hãy tắt Wi-Fi rồi bật lại'));
    sim.native.wifi = {'sta_enabled': false};
    await waitFor(() => host.message!.startsWith('Bật Điểm phát di động'));
    sim.native.tetherIp = '127.0.0.1';
    await waitFor(() => host.state == 'waiting');
    await host.stop();
    LinkSession.wifiSampleSeconds = sample;
    tmp.deleteSync(recursive: true);
  }, timeout: const Timeout(Duration(seconds: 40)));

  group('Soniox: im lặng không phải mạng chậm', () {
    /// Như Soniox thật (đo 23/12): chỉ xử lý khi nhận thêm âm thanh, lúc im gom ~1,1 giây mới báo một lần.
    Future<(SonioxStream, List<int>)> run(Uint8List Function(int i) chunk, int chunks, {int? limit}) async {
      final server = FakeSoniox();
      final bytes = <int, int>{};
      final next = <int, int>{};
      final got = <int>[];
      server.onMessage = (ws, i, m) {
        if (m is! List<int>) return;
        got.add(m[0]);
        final ms = (bytes[i] = (bytes[i] ?? 0) + m.length) ~/ 32;
        if (ms < (next[i] ?? 1000)) return;
        ws.add('{"tokens":[],"total_audio_proc_ms":${next[i] == null ? 100 : ms - 140}}');
        next[i] = ms + (next[i] == null ? 900 : 1080);
      };
      await server.start();
      final old = (SonioxStream.maxInFlightMs, SonioxStream.maxInFlightQuietMs);
      if (limit != null) SonioxStream.maxInFlightMs = SonioxStream.maxInFlightQuietMs = limit;
      final s = SonioxStream(apiKey: 'k', label: 'host', startRequest: buildSonioxStartRequest(), url: server.url)..start();
      for (var i = 0; i < chunks; i++) {
        s.sendAudio(chunk(i));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      SonioxStream.maxInFlightMs = old.$1;
      SonioxStream.maxInFlightQuietMs = old.$2;
      await s.stop();
      await server.close();
      return (s, got);
    }

    test('im 16 giây: không bỏ âm thanh, không chuyển âm thanh nhẹ, không giữ lại', () async {
      final (s, _) = await run((_) => Uint8List(3200), 160);
      expect(s.droppedMs, 0);
      expect(s.lowBandwidthSwitches, 0);
      expect(s.slowNow, isFalse);
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('phải bỏ bớt âm thanh thì bỏ đoạn im trước, giữ tiếng nói', () async {
      // Chưa nối được Soniox trả lời: giới hạn 0 → mọi gói bị giữ, chỉ nhỏ giọt mỗi 0,5 giây
      Uint8List voice(int i) {
        final d = ByteData(3200);
        for (var k = 0; k < 1600; k++) {
          d.setInt16(k * 2, k.isEven ? 6000 : -6000, Endian.little);
        }
        return d.buffer.asUint8List()..[0] = 200;
      }

      final held = SonioxStream.maxHeldMs;
      SonioxStream.maxHeldMs = 1500;
      addTearDown(() => SonioxStream.maxHeldMs = held);
      // 1 giây im, 1 giây nói, rồi im: phần nói (10 gói) phải tới đủ dù bị giữ
      final (s, got) = await run((i) => i >= 10 && i < 20 ? voice(i) : Uint8List(3200), 90, limit: -100000);
      expect(s.droppedMs, greaterThan(1000));
      expect(got.where((b) => b == 200).length, 10);
    }, timeout: const Timeout(Duration(seconds: 40)));
  });
}
