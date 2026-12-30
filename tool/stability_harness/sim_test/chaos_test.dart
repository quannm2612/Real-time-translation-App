// TEST PHÁ APP: tìm mọi đường làm app crash / treo / kẹt, chạy hoàn toàn trên máy tính (không cần điện thoại).
//
// Dùng LinkSession, TcpLink, HostPipeline THẬT; chỉ phần Android được giả lập (FakeNative) và "máy kia" được thay
// bằng một kết nối TCP thô do test điều khiển – gửi được mọi thứ một máy thật không bao giờ gửi: rác, gói hỏng,
// JSON sai kiểu, gói khổng lồ, dồn dập hàng nghìn gói, nối/ngắt liên tục, nối rồi im lặng...
// Soniox và model dịch được thay bằng nguồn giả "phá phách" (chữ lạ, lỗi, treo, lỗi nặng).
//
// Một test được coi là ĐẠT khi: không có lỗi nào lọt ra ngoài (package:test tự đánh trượt test nếu có lỗi
// bất đồng bộ chưa bắt), không treo (quá giờ), và sau khi bị phá phiên vẫn hoạt động (nối lại được, dừng được).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/link/protocol.dart';
import 'package:kovi_talk/link/tcp_link.dart';
import 'package:kovi_talk/settings/app_settings.dart';
import 'package:kovi_talk/stt/stt_source.dart';
import 'package:kovi_talk/translation/model_translators.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:test/test.dart';
import 'package:translator_core/translator_core.dart';

import 'chaos_kit.dart';
import 'link_session_sim_test.dart' show FakeNative, wifiEvent, localSettings, tetherSettings;

// ============================================================================ khung test

late FakeNative native;
late Directory tmp;
final List<LinkSession> _sessions = [];

LinkSession track(LinkSession s) {
  _sessions.add(s);
  return s;
}

Future<LinkSession> startedHost({AppSettings? settings}) async {
  final host = track(LinkSession.host(settings ?? localSettings()));
  await host.start();
  expect(host.state, 'waiting', reason: 'máy chủ phải sẵn sàng chờ máy khách');
  return host;
}

/// Sau khi bị phá: một máy khách tử tế vẫn nối được, nhận được chào hỏi và trả lời ping.
Future<void> expectHostHealthy(LinkSession host) async {
  final good = await RawPeer.connect(host.pairing!.port);
  expect(await good.auth(host.secret), isTrue, reason: 'máy chủ không nhận máy khách tử tế sau khi bị phá');
  await waitFor(() => host.connected && good.received.any((p) => p.type == PacketType.hello));
  final before = host.pongsReceived;
  await waitFor(() => host.pongsReceived > before, timeout: const Duration(seconds: 4));
  await good.close();
}

Future<void> stopInTime(LinkSession s) async {
  await s.stop().timeout(const Duration(seconds: 10), onTimeout: () => fail('Kết thúc phiên bị treo'));
}

void main() {
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kovi_chaos');
    native = FakeNative(tmp.path);
    FakePlatform.reset();
    FakePlatform.methodHandlers['kovi/native'] = native.handle;
    LinkSession.firstRejoinDelay = const Duration(milliseconds: 100);
    LinkSession.rejoinInterval = const Duration(milliseconds: 300);
    LinkSession.maxRejoinAttempts = 8;
    LinkSession.stallTimeoutMs = 5000;
    LinkSession.debugSttFactory = null;
    LinkSession.debugRouterFactory = null;
    LinkSession.hotspotTimeout = const Duration(seconds: 5);
  });

  tearDown(() async {
    for (final s in _sessions) {
      try {
        await s.stop().timeout(const Duration(seconds: 10));
      } catch (_) {}
    }
    _sessions.clear();
    LinkSession.debugSttFactory = null;
    LinkSession.debugRouterFactory = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  // -------------------------------------------------------------------------- máy chủ bị máy khách hư phá
  group('Máy chủ nhận dữ liệu bẩn', () {
    test('rác trước khi xác thực, sai khóa, nối rồi im lặng', () async {
      final host = await startedHost();
      final port = host.pairing!.port;
      final rnd = Random(1);
      final peers = <RawPeer>[];
      for (var i = 0; i < 20; i++) {
        final p = await RawPeer.connect(port);
        peers.add(p);
        switch (i % 4) {
          case 0:
            p.raw(List<int>.generate(65536, (_) => rnd.nextInt(256)));
          case 1:
            p.send(Packet(PacketType.auth, 0, nowMs(), Uint8List.fromList(utf8.encode('khoa-sai-$i'))));
          case 2:
            p.send(Packet(PacketType.caption, 0, nowMs(), Uint8List(10))); // gói khác trước khi xác thực
          case 3:
            break; // nối rồi im lặng
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(host.connected, isFalse, reason: 'không được coi máy khách hư là đã nối');
      await expectHostHealthy(host);
      for (final p in peers) {
        await p.close();
      }
      await stopInTime(host);
    });

    test('khung gói hỏng: độ dài khổng lồ, gói rỗng, gói cụt, sai phiên bản, loại gói lạ', () async {
      final host = await startedHost();
      final cases = <List<int>>[
        [0xFF, 0xFF, 0xFF, 0xFF], // khai báo gói 4 GB
        [0x00, 0x20, 0x00, 0x01], // 2 MB + 1 byte
        [for (var i = 0; i < 1000; i++) ...[0, 0, 0, 0]], // 1000 khung rỗng
        encodeFrame(Uint8List(3)), // ngắn hơn đầu gói
        encodeFrame(rawPacket(PacketType.ping.code, [], version: 2)),
        encodeFrame(rawPacket(0, [1, 2, 3])),
        encodeFrame(rawPacket(99, [1, 2, 3])),
        encodeFrame(rawPacket(255, List.filled(5000, 7))),
        encodeFrame(rawPacket(PacketType.auth.code, utf8.encode(host.secret))), // xác thực lại giữa chừng
        encodeFrame(rawPacket(PacketType.authOk.code, [])),
      ];
      for (final c in cases) {
        final p = await RawPeer.connect(host.pairing!.port);
        await p.auth(host.secret);
        p.raw(c);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await p.close();
      }
      await expectHostHealthy(host);
      await stopInTime(host);
    });

    test('JSON hỏng / sai kiểu cho mọi loại gói (điều khiển, thông báo, chào hỏi, phụ đề, chữ đang nghe)', () async {
      final host = await startedHost();
      final p = await RawPeer.connect(host.pairing!.port);
      expect(await p.auth(host.secret), isTrue);
      for (final type in [PacketType.control, PacketType.notice, PacketType.hello, PacketType.caption, PacketType.live]) {
        for (final body in badJsonBodies) {
          p.frame(rawPacket(type.code, body));
        }
        for (final c in badCaptions(type.code)) {
          p.sendJson(type, c);
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 800));
      expect(p.closed, isFalse, reason: 'gói JSON hỏng không được làm đứt kết nối');
      await p.close();
      await expectHostHealthy(host);
      await stopInTime(host);
    });

    test('âm thanh kỳ quặc: rỗng, 1 byte, lẻ byte, 1,5 MB, số thứ tự nhảy lung tung', () async {
      final host = await startedHost();
      final p = await RawPeer.connect(host.pairing!.port);
      expect(await p.auth(host.secret), isTrue);
      final sizes = [0, 1, 3, 3201, 64001, 1500000];
      final seqs = [0, 0xFFFFFFFF, 0, 5, 3, 0x7FFFFFFF, 1];
      var i = 0;
      for (final size in sizes) {
        for (final seq in seqs) {
          p.frame(rawPacket(PacketType.audio.code, List<int>.filled(size, (i++) % 256), seq: seq));
        }
      }
      await Future<void>.delayed(const Duration(seconds: 1));
      await p.close();
      await expectHostHealthy(host);
      await stopInTime(host);
    });

    test('dồn dập: 20.000 ping, 3.000 lần bấm/nhả "giữ để nói", 2.000 gói âm thanh (dịch đang chạy)', () async {
      final rnd = Random(7);
      LinkSession.debugSttFactory = (_, __) => ChaosStt(rnd);
      LinkSession.debugRouterFactory = () => TranslationRouter(
            primary: ChaosTranslator(rnd, 'chinh'),
            fallback: ChaosTranslator(rnd, 'du-phong'),
            firstTokenTimeout: const Duration(milliseconds: 80),
            totalTimeout: const Duration(milliseconds: 300),
            retryDelay: const Duration(milliseconds: 5),
          );
      final host = await startedHost();
      final p = await RawPeer.connect(host.pairing!.port);
      expect(await p.auth(host.secret), isTrue);
      for (var i = 0; i < 20000; i++) {
        p.send(Packet(PacketType.ping, i, nowMs(), Uint8List(0)));
      }
      for (var i = 0; i < 3000; i++) {
        p.sendJson(PacketType.control, {'ptt': i % 7 != 0, 'pressed': i.isEven});
      }
      final pcm = Uint8List(3200);
      for (var i = 0; i < 2000; i++) {
        p.send(Packet(PacketType.audio, i, nowMs(), pcm));
      }
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(p.closed, isFalse);
      expect(host.captions.length, lessThanOrEqualTo(200), reason: 'danh sách phụ đề không được phình mãi');
      await p.close();
      await expectHostHealthy(host);
      await stopInTime(host);
    });

    test('nối / ngắt liên tục 60 lần, hai máy khách giành nhau, máy khách nối rồi im lặng (bị ngắt vì kẹt)', () async {
      LinkSession.stallTimeoutMs = 1500;
      final host = await startedHost();
      final port = host.pairing!.port;
      for (var i = 0; i < 60; i++) {
        final p = await RawPeer.connect(port);
        p.send(Packet(PacketType.auth, 0, nowMs(), Uint8List.fromList(utf8.encode(host.secret))));
        if (i.isEven) await Future<void>.delayed(const Duration(milliseconds: 5));
        await p.close();
      }
      final a = await RawPeer.connect(port);
      final b = await RawPeer.connect(port);
      expect(await a.auth(host.secret), isTrue);
      expect(await b.auth(host.secret), isTrue);
      await waitFor(() => a.closed, timeout: const Duration(seconds: 3)); // máy khách mới thay máy cũ
      await b.close();
      final silent = await RawPeer.connect(port)..autoPong = false;
      expect(await silent.auth(host.secret), isTrue);
      final resets = host.stallResets;
      await waitFor(() => host.stallResets > resets, timeout: const Duration(seconds: 6));
      await silent.close();
      await expectHostHealthy(host);
      await stopInTime(host);
    });
  });

  // -------------------------------------------------------------------------- máy khách bị máy chủ hư phá
  group('Máy khách nhận dữ liệu bẩn', () {
    Future<(LinkSession, RawServer)> guestOn(RawServer server, {bool tether = false}) async {
      final info = PairingInfo(
        ssid: 'X',
        passphrase: 'matkhau123',
        security: 'wpa2',
        hostIp: '127.0.0.1',
        port: server.port,
        secret: '0123456789abcdef',
        code: 'ABCDEF',
        mode: tether ? 'tether' : 'local',
      );
      final guest = track(LinkSession.guest(info));
      await guest.start();
      wifiEvent('available', gateway: '127.0.0.1');
      return (guest, server);
    }

    test('máy chủ đóng ngay / không trả lời xác thực / trả rác thay vì xác thực', () async {
      final server = await RawServer.start();
      server.acceptAuth = (i) => i >= 6; // 6 lần đầu không trả lời
      final (guest, _) = await guestOn(server);
      // Trong lúc chờ: đóng ngay vài kết nối, gửi rác vào vài kết nối
      final rnd = Random(3);
      var handled = 0;
      final t = Timer.periodic(const Duration(milliseconds: 30), (_) {
        for (final p in server.peers.skip(handled).toList()) {
          handled++;
          if (handled < 3) {
            p.close();
          } else if (handled < 6) {
            p.raw(List<int>.generate(5000, (_) => rnd.nextInt(256)));
          }
        }
      });
      await waitFor(() => guest.connected, timeout: const Duration(seconds: 30));
      t.cancel();
      await stopInTime(guest);
      await server.close();
    });

    test('phụ đề / thông báo / chữ đang nghe hỏng, phụ đề khổng lồ, 5.000 phụ đề dồn dập', () async {
      final server = await RawServer.start();
      final (guest, _) = await guestOn(server);
      await waitFor(() => guest.connected);
      final p = server.peers.last;
      for (final type in [PacketType.caption, PacketType.notice, PacketType.live, PacketType.hello, PacketType.control]) {
        for (final body in badJsonBodies) {
          p.frame(rawPacket(type.code, body));
        }
        for (final c in badCaptions(type.code)) {
          p.sendJson(type, c);
        }
      }
      for (var i = 0; i < 5000; i++) {
        p.sendJson(PacketType.caption, {
          'id': 'c$i',
          'order': i,
          'speaker': i.isEven ? 'host' : 'guest',
          'src_lang': 'vi',
          'tgt_lang': 'ko',
          'src': nastyTexts[i % nastyTexts.length],
          'tr': nastyTexts[(i * 7) % nastyTexts.length],
          'final': i % 3 == 0,
          'speech_end_ms': nowMs(),
          'speech_age_ms': i % 50,
        });
        if (i % 500 == 0) p.sendJson(PacketType.notice, {'key': 'k${i % 3}', 'text': i % 1000 == 0 ? null : 'thông báo $i'});
      }
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(guest.connected, isTrue, reason: 'dữ liệu hỏng không được làm đứt kết nối');
      expect(guest.captions.length, lessThanOrEqualTo(200));
      await stopInTime(guest);
      await server.close();
    });

    test('gói âm thanh kỳ quặc khi đang bật "phát tiếng nhận được"', () async {
      final server = await RawServer.start();
      final (guest, _) = await guestOn(server);
      await waitFor(() => guest.connected);
      guest.setPlayIncoming(true);
      final p = server.peers.last;
      for (final size in [0, 1, 3, 3201, 1500000]) {
        for (var i = 0; i < 5; i++) {
          p.frame(rawPacket(PacketType.audio.code, List<int>.filled(size, 9), seq: i * 1000));
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 800));
      expect(guest.connected, isTrue);
      await stopInTime(guest);
      await server.close();
    });

    test('máy chủ ngắt liên tục 30 lần rồi kẹt im lặng → máy khách vẫn tự nối lại', () async {
      LinkSession.stallTimeoutMs = 1500;
      final server = await RawServer.start();
      final (guest, _) = await guestOn(server);
      for (var i = 0; i < 30; i++) {
        await waitFor(() => guest.connected, timeout: const Duration(seconds: 10));
        await server.peers.last.close();
      }
      await waitFor(() => guest.connected, timeout: const Duration(seconds: 10));
      // Kẹt: máy chủ vẫn giữ kết nối nhưng không gửi gì, không trả ping
      final stuck = server.peers.last..autoPong = false;
      final count = server.peers.length;
      await waitFor(() => stuck.closed || server.peers.length > count, timeout: const Duration(seconds: 6));
      await waitFor(() => guest.connected && server.peers.length > count, timeout: const Duration(seconds: 10));
      await stopInTime(guest);
      await server.close();
    });
  });

  // -------------------------------------------------------------------------- vòng đời phiên
  group('Vòng đời phiên', () {
    test('bắt đầu / kết thúc dồn dập 30 lần (kết thúc giữa lúc đang bắt đầu)', () async {
      final rnd = Random(11);
      for (var i = 0; i < 30; i++) {
        final s = track(i.isEven ? LinkSession.host(localSettings()) : LinkSession.host(tetherSettings()));
        final starting = s.start();
        await Future<void>.delayed(Duration(milliseconds: rnd.nextInt(30)));
        final stops = [s.stop(), s.stop()];
        await Future.wait(stops).timeout(const Duration(seconds: 10), onTimeout: () => fail('kết thúc bị treo (lần $i)'));
        await starting.timeout(const Duration(seconds: 10), onTimeout: () => fail('bắt đầu bị treo (lần $i)'));
      }
      // Sau cơn bão, một phiên mới vẫn chạy bình thường và micro / điểm phát đang bật
      final host = await startedHost();
      expect(native.audioRunning, isTrue, reason: 'lệnh tắt của phiên cũ đã tắt nhầm micro của phiên mới');
      await stopInTime(host);
    });

    test('người dùng bấm lung tung 600 lần trên cả hai máy, phần Android lỗi ngẫu nhiên', () async {
      final rnd = Random(5);
      final host = await startedHost();
      final guest = track(LinkSession.guest(host.pairing!));
      await guest.start();
      wifiEvent('available', gateway: '127.0.0.1');
      await waitFor(() => host.connected && guest.connected);
      const failable = [
        'audioStart', 'audioStop', 'audioSelect', 'audioReselect', 'audioRoute', 'ttsStop', 'ttsSpeak', 'ttsVoices',
        'ttsSetVoice', 'ttsPreview', 'logDir', 'hotspotStart', 'hotspotStop', 'wifiJoin', 'wifiSave', 'openTetherSettings',
        'keepScreenOn', 'serviceStart', 'serviceStop', 'tetherIp',
      ];
      final escaped = <String, String>{};
      for (var i = 0; i < 600; i++) {
        if (rnd.nextInt(4) == 0) native.failTimes[failable[rnd.nextInt(failable.length)]] = 1 + rnd.nextInt(3);
        final s = rnd.nextBool() ? host : guest;
        final actions = <String, FutureOr<void> Function()>{
          'setPushToTalk': () => s.setPushToTalk(rnd.nextBool()),
          'pressToTalk': s.pressToTalk,
          'releaseToTalk': s.releaseToTalk,
          'setSpeakEnabled': () => s.setSpeakEnabled(rnd.nextBool()),
          'setShowIgnored': () => s.setShowIgnored(rnd.nextBool()),
          'setAudioSource': () => s.setAudioSource(rnd.nextBool() ? 'recognition' : 'communication'),
          'selectAudioDevice': () => s.selectAudioDevice(const [null, -1, 0, 999999][rnd.nextInt(4)]),
          'reselectAudio': s.reselectAudio,
          'saveRecentAudio': s.saveRecentAudio,
          'voices': s.voices,
          'chooseVoice': () => s.chooseVoice(rnd.nextBool() ? '' : 'giong-khong-co'),
          'previewVoice': s.previewVoice,
          'retryHotspot': s.retryHotspot,
          'openTetherSettings': s.openTetherSettings,
          'saveHostWifi': s.saveHostWifi,
          'setSendMic': () => s.setSendMic(rnd.nextBool()),
          'setPlayIncoming': () => s.setPlayIncoming(rnd.nextBool()),
          'didChangeAppLifecycleState': () =>
              s.didChangeAppLifecycleState(AppLifecycleState.values[rnd.nextInt(AppLifecycleState.values.length)]),
          'secondsSinceLastReceived': () => s.secondsSinceLastReceived,
          'warnings': () => s.warnings,
        };
        final name = actions.keys.elementAt(rnd.nextInt(actions.length));
        try {
          await actions[name]!();
        } catch (e) {
          escaped.putIfAbsent(name, () => '$e');
        }
        if (i % 50 == 0) await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      native.failTimes.clear();
      expect(escaped, isEmpty,
          reason: 'Các nút này ném lỗi ra giao diện (lỗi không bắt) khi phần Android trục trặc: $escaped');
      await stopInTime(guest);
      await stopInTime(host);
    }, timeout: const Timeout(Duration(seconds: 120)));

    for (final method in [
      'serviceStart', 'serviceMode', 'keepScreenOn', 'audioStart', 'audioRoute', 'ttsPrepare', 'ttsSetVoice', 'logDir',
      'appDir', 'internetWatch', 'hotspotStart', 'sdkInt', 'wifiCheck', 'wifiJoin', 'wifiWatch', 'wifiSave', 'tetherIp',
      'ttsStop', 'audioStop', 'hotspotStop', 'wifiLeave', 'serviceStop', 'ttsSpeak',
    ]) {
      test('lệnh Android "$method" luôn lỗi → phiên không crash, không treo, vẫn kết thúc được', () async {
        native.failTimes[method] = 1 << 30;
        for (final tether in [false, true]) {
          final host = track(LinkSession.host(tether ? tetherSettings() : localSettings()));
          await host.start().timeout(const Duration(seconds: 10), onTimeout: () => fail('máy chủ bắt đầu bị treo'));
          if (tether) native.tetherIp = '127.0.0.1';
          final info = host.pairing;
          if (info != null) {
            final guest = track(LinkSession.guest(info));
            await guest.start().timeout(const Duration(seconds: 10), onTimeout: () => fail('máy khách bắt đầu bị treo'));
            wifiEvent('available', gateway: '127.0.0.1');
            await Future<void>.delayed(const Duration(milliseconds: 600));
            await stopInTime(guest);
          }
          await stopInTime(host);
          native.tetherIp = null;
        }
      });
    }

    for (final method in ['hotspotStart', 'ttsPrepare', 'serviceStart', 'audioStart', 'tetherIp', 'wifiSave', 'logDir']) {
      test('lệnh Android "$method" không bao giờ trả lời → phiên không kẹt mãi', () async {
        native.delays[method] = const Duration(hours: 1);
        final host = track(LinkSession.host(localSettings()));
        final started = host.start();
        await Future<void>.delayed(const Duration(seconds: 25));
        expect(host.state, isNot(anyOf('starting', 'starting_hotspot')),
            reason: 'máy chủ kẹt ở "${host.state}" vì "$method" không trả lời');
        unawaited(started.then((_) {}, onError: (Object _) {}));
        native.delays.clear();
      }, timeout: const Timeout(Duration(seconds: 60)));
    }
  });

  // -------------------------------------------------------------------------- sự kiện từ phần Android
  group('Sự kiện lạ từ phần Android', () {
    test('mưa sự kiện Wi-Fi / internet / điểm phát / âm thanh / đọc / micro (kể cả sai kiểu)', () async {
      final rnd = Random(9);
      final host = await startedHost();
      final guest = track(LinkSession.guest(host.pairing!));
      await guest.start();
      wifiEvent('available', gateway: '127.0.0.1');
      await waitFor(() => host.connected && guest.connected);
      const wifiStates = ['available', 'lost', 'unavailable', 'wifi_off', 'stopped', 'failed', 'xyz', null];
      const gateways = ['127.0.0.1', null, '', 'abc', '999.1.1.1', '::1', '10.255.255.1'];
      const audioEvents = [
        'phone_call', 'resumed', 'mic_silenced', 'mic_ok', 'audio_restarted:x', 'audio_failed:y', '', 'zzz', 'mic_route:device', 'mic_route:headset', 'mic_route:',
      ];
      for (var i = 0; i < 3000; i++) {
        switch (rnd.nextInt(6)) {
          case 0:
            FakePlatform.emit('kovi/wifi_events', {
              'type': const ['wifi', 'internet', 'hotspot', 'other', null][rnd.nextInt(5)],
              'state': wifiStates[rnd.nextInt(wifiStates.length)],
              'gateway': gateways[rnd.nextInt(gateways.length)],
              'message': rnd.nextBool() ? null : nastyTexts[rnd.nextInt(nastyTexts.length)],
            });
          case 1:
            FakePlatform.emit('kovi/audio_events', audioEvents[rnd.nextInt(audioEvents.length)]);
          case 2:
            FakePlatform.emit('kovi/tts_events', {
              'id': rnd.nextBool() ? null : 'c${rnd.nextInt(5)}',
              'state': const ['start', 'done', 'error', 'reinit', 'x', null][rnd.nextInt(6)],
              'code': rnd.nextInt(10) - 5,
              'reason': 'r',
            });
          case 3:
            final size = const [0, 1, 3, 3200, 3201, 64000][rnd.nextInt(6)];
            FakePlatform.emit('kovi/mic', Uint8List.fromList(List<int>.generate(size, (_) => rnd.nextInt(256))));
          case 4:
            FakePlatform.emit('kovi/mic', rnd.nextBool() ? 'không phải âm thanh' : null);
          case 5:
            FakePlatform.emit('kovi/wifi_events', rnd.nextBool() ? 'chuỗi lạ' : 42);
        }
        if (i % 100 == 0) await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      wifiEvent('available', gateway: '127.0.0.1');
      await waitFor(() => host.connected && guest.connected, timeout: const Duration(seconds: 15));
      await stopInTime(guest);
      await stopInTime(host);
    });
  });

  // -------------------------------------------------------------------------- dịch chạy dài với nguồn phá phách
  test('hai máy nối nhau, dịch "phá phách" chạy 12 giây, mạng chập chờn, rồi kết thúc', () async {
    final rnd = Random(21);
    LinkSession.debugSttFactory = (_, __) => ChaosStt(rnd);
    LinkSession.debugRouterFactory = () => TranslationRouter(
          primary: ChaosTranslator(rnd, 'chinh'),
          fallback: ChaosTranslator(rnd, 'du-phong'),
          firstTokenTimeout: const Duration(milliseconds: 80),
          totalTimeout: const Duration(milliseconds: 300),
          retryDelay: const Duration(milliseconds: 5),
        );
    final host = await startedHost();
    final guest = track(LinkSession.guest(host.pairing!));
    await guest.start();
    wifiEvent('available', gateway: '127.0.0.1');
    await waitFor(() => host.connected && guest.connected);
    final end = DateTime.now().add(const Duration(seconds: 12));
    while (DateTime.now().isBefore(end)) {
      switch (rnd.nextInt(5)) {
        case 0:
          FakePlatform.emit('kovi/wifi_events', {'type': 'internet', 'state': rnd.nextBool() ? 'available' : 'lost'});
        case 1:
          FakePlatform.emit('kovi/mic', Uint8List(3200));
        case 2:
          host.pipeline?.setInternet(rnd.nextBool());
        default:
          break;
      }
      await Future<void>.delayed(Duration(milliseconds: rnd.nextInt(20)));
    }
    host.pipeline?.setInternet(true);
    expect(guest.captions, isNotEmpty, reason: 'máy khách phải nhận được phụ đề');
    await stopInTime(guest);
    await stopInTime(host);
  }, timeout: const Timeout(Duration(seconds: 60)));
}
