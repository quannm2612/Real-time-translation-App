// Mô phỏng HAI MÁY (máy chủ + máy khách) bằng LinkSession thật, nối với nhau qua TCP thật trên máy tính.
// Phần Android (micro, điểm phát, Wi-Fi, đọc, chạy nền) được giả lập bằng FakePlatform (stub của
// package:flutter/services.dart trong harness) – test phát các sự kiện "mất Wi-Fi", "điểm phát bị tắt"...
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:kovi_talk/link/guest_recovery.dart';
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/link/protocol.dart';
import 'package:kovi_talk/link/tcp_link.dart';
import 'package:kovi_talk/pipeline/caption.dart';
import 'package:kovi_talk/settings/app_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:test/test.dart';

Future<void> waitFor(bool Function() condition, {Duration timeout = const Duration(seconds: 8)}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) throw TimeoutException('Hết thời gian chờ');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// Phần Android giả: ghi lại mọi lệnh, có thể làm chậm / làm lỗi từng lệnh.
class FakeNative {
  final List<String> log = [];
  final List<Map<Object?, Object?>> joins = [];
  final List<String> spoken = [];
  final List<double> spokenRates = [];
  final Map<String, Duration> delays = {};
  final Map<String, int> failTimes = {};
  int hotspotCount = 0;
  bool headset = true;

  /// Kênh đàm thoại (bộ đọc) ở tai nghe; null = như [headset]
  bool? ttsHeadset;

  /// Micro đang thu: headset | device | chosen; null = bản Android chưa báo
  String? micKind;
  List<Map<String, Object?>> devices = const [];

  /// IP của Điểm phát di động (null = đang tắt)
  String? tetherIp;
  String wifiSaveResult = 'saved';
  bool audioRunning = false;

  /// Pin / nhiệt độ trả về cho deviceHealth
  Map<String, Object?> health = {'level': 80, 'charging': false, 'temp_c': 30.0, 'thermal': 0};
  final String dir;

  FakeNative(this.dir) {
    currentGateway = null;
  }

  int count(String m) => log.where((e) => e == m).length;

  /// Tham số của các lần gọi keepScreenOn (để kiểm tra máy khách dùng Cài đặt của chính nó)
  final List<Object?> keepScreenOnArgs = [];

  /// Tham số lần gọi gần nhất của mỗi lệnh; trả lời của wifiInfo (null = không có số đo)
  final Map<String, Object?> lastArgs = {};
  Map<String, Object?>? wifi;

  /// Wi-Fi máy khách đang nối (cổng mạng): theo dõi lại (wifiWatch) thì Android báo "available" lại ngay như máy thật.
  static String? currentGateway;

  Future<Object?> handle(String method, Object? args) async {
    final d = delays[method];
    if (d != null) await Future<void>.delayed(d);
    log.add(method);
    lastArgs[method] = args;
    if (method == 'keepScreenOn') keepScreenOnArgs.add(args);
    final f = failTimes[method] ?? 0;
    if (f > 0) {
      failTimes[method] = f - 1;
      throw PlatformException(code: 'err', message: '$method lỗi giả');
    }
    switch (method) {
      case 'sdkInt':
        return 34;
      case 'logDir':
      case 'appDir':
        return dir;
      case 'audioStart':
        audioRunning = true;
        return route();
      case 'audioStop':
        audioRunning = false;
        return null;
      case 'audioRoute':
      case 'audioSelect':
      case 'audioReselect':
        return route();
      case 'hotspotStart':
        hotspotCount++;
        return {'ssid': 'DIRECT-kovi$hotspotCount', 'passphrase': 'pass$hotspotCount', 'security': 'wpa2', 'ip': '127.0.0.1'};
      case 'wifiJoin':
        joins.add(args as Map<Object?, Object?>);
        return null;
      case 'wifiCheck':
        return {'other_wifi_with_internet': false};
      case 'ttsPrepare':
        return 'ok';
      case 'ttsSpeak':
        spoken.add('${(args as Map)['text']}');
        spokenRates.add(((args)['rate'] as num?)?.toDouble() ?? 0);
        return null;
      case 'ttsSetVoice':
        return true;
      case 'wifiWatch':
        final g = currentGateway;
        if (g != null) scheduleMicrotask(() => FakePlatform.emit('kovi/wifi_events', {'type': 'wifi', 'state': 'available', 'gateway': g}));
        return null;
      case 'serviceStart':
        return true;
      case 'serviceMode':
        return 'microphone';
      case 'tetherIp':
        return tetherIp;
      case 'wifiSave':
        return wifiSaveResult;
      case 'wifiInfo':
        return wifi;
      case 'deviceHealth':
        return health;
      default:
        return null;
    }
  }

  Map<String, Object?> route() => {
        'running': audioRunning,
        'input': 'Tai nghe Bluetooth',
        'output': 'Tai nghe Bluetooth',
        'bluetooth': headset,
        'headset': headset,
        'tts_headset': ttsHeadset ?? headset,
        'devices': devices,
        'sdk': 34,
        'mic_kind': micKind,
      };
}

void wifiEvent(String state, {String? gateway}) {
  if (state == 'available') FakeNative.currentGateway = gateway ?? FakeNative.currentGateway;
  if (state == 'lost') FakeNative.currentGateway = null;
  FakePlatform.emit('kovi/wifi_events', {'type': 'wifi', 'state': state, 'gateway': gateway});
}

late FakeNative native;

AppSettings localSettings() => AppSettings(linkMode: 'local');

AppSettings tetherSettings() =>
    AppSettings(linkMode: 'tether', tetherSsid: 'Galaxy S24 Hotspot', tetherPassword: 'matkhau123');
late Directory tmp;

Future<(LinkSession, LinkSession)> connectedPair() async {
  final host = LinkSession.host(localSettings());
  await host.start();
  expect(host.state, 'waiting');
  final guest = LinkSession.guest(host.pairing!);
  await guest.start();
  expect(guest.state, 'joining_wifi');
  wifiEvent('available', gateway: '127.0.0.1');
  await waitFor(() => host.connected && guest.connected);
  return (host, guest);
}

void main() {
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kovi_sim');
    native = FakeNative(tmp.path);
    FakePlatform.reset();
    FakePlatform.methodHandlers['kovi/native'] = native.handle;
    LinkSession.firstRejoinDelay = const Duration(milliseconds: 100);
    LinkSession.rejoinInterval = const Duration(milliseconds: 300);
    LinkSession.maxRejoinAttempts = 8;
    LinkSession.stallTimeoutMs = 5000;
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('Phiên đã xác thực lưu được, hết hạn và kết thúc đều xóa', () async {
    final (host, guest) = await connectedPair();
    final saved = await GuestRecovery.load();
    expect(saved?.toQr(), host.pairing!.toQr());
    final now = DateTime.utc(2026, 12, 12);
    await GuestRecovery.remember(saved!, now: now);
    expect(await GuestRecovery.load(now: now.add(GuestRecovery.lifetime)), isNull);
    expect(await GuestRecovery.load(now: now), isNull);
    unawaited(GuestRecovery.remember(saved));
    await guest.stop();
    expect(await GuestRecovery.load(), isNull);
    await host.stop();
  });

  test('Bật chạy nền lần đầu thất bại, trở lại app thì thử lại', () async {
    var attempts = 0;
    FakePlatform.methodHandlers['kovi/native'] = (method, args) async {
      if (method == 'serviceStart') return ++attempts > 1;
      if (method == 'serviceMode') return attempts > 1 ? 'microphone' : null;
      return native.handle(method, args);
    };
    final host = LinkSession.host(localSettings());
    await host.start();
    expect(host.localStatus, contains('service'));
    host.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await waitFor(() => !host.localStatus.containsKey('service'));
    expect(attempts, 2);
    await host.stop();
  });

  test('hai máy nối được với nhau, máy khách gửi tiếng micro sang máy chủ', () async {
    final (host, guest) = await connectedPair();
    for (var i = 0; i < 5; i++) {
      FakePlatform.emit('kovi/mic', Uint8List(3200));
    }
    await waitFor(() => host.receivedAudio.received >= 5);
    await guest.stop();
    await host.stop();
  });

  test('máy khách mất Wi-Fi → tự xin vào lại liên tục (không cần sự kiện mới), vào được thì nối lại', () async {
    final (host, guest) = await connectedPair();
    final joinsBefore = native.joins.length;
    wifiEvent('lost');
    expect(guest.state, 'wifi_lost');
    // Nhiều sự kiện dồn dập không tạo nhiều chuỗi thử lại song song
    wifiEvent('unavailable');
    wifiEvent('lost');
    await Future<void>.delayed(const Duration(milliseconds: 800));
    final tries = native.joins.length - joinsBefore;
    // 100 ms + 300 ms + 300 ms… trong 800 ms: khoảng 2–3 lần, không phải 6–9 lần
    expect(tries, inInclusiveRange(2, 3));
    // Android báo vào lại được → dừng thử, nối TCP lại
    wifiEvent('available', gateway: '127.0.0.1');
    final after = native.joins.length;
    await waitFor(() => guest.connected && host.connected);
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(native.joins.length, after, reason: 'đã vào lại Wi-Fi thì không xin vào lại nữa');
    expect(guest.reconnects, greaterThanOrEqualTo(1));
    await guest.stop();
    await host.stop();
  });

  test('máy khách không vào lại được sau số lần tối đa → báo "Quét lại mã"', () async {
    LinkSession.maxRejoinAttempts = 3;
    final (host, guest) = await connectedPair();
    final joinsBefore = native.joins.length;
    wifiEvent('lost');
    await waitFor(() => guest.state == 'wifi_unavailable', timeout: const Duration(seconds: 3));
    expect(native.joins.length - joinsBefore, 3);
    await guest.stop();
    await host.stop();
  });

  test('bấm Kết thúc rồi bắt đầu phiên mới ngay: lệnh tắt của phiên cũ không tắt nhầm phiên mới', () async {
    final first = LinkSession.host(localSettings());
    await first.start();
    expect(first.state, 'waiting');
    // Android tắt điểm phát chậm (thật ra có lúc mất 0,5–1 giây)
    native.delays['hotspotStop'] = const Duration(milliseconds: 500);
    unawaited(first.stop()); // giống màn hình đóng: không chờ
    final second = LinkSession.host(localSettings());
    await second.start();
    expect(second.state, 'waiting');
    // Chờ phiên cũ dọn xong hẳn rồi mới kiểm tra (lệnh tắt muộn của phiên cũ có thể đến sau)
    await Future<void>.delayed(const Duration(seconds: 1));
    final lastStop = native.log.lastIndexOf('hotspotStop');
    final lastServiceStop = native.log.lastIndexOf('serviceStop');
    final secondHotspot = native.log.lastIndexOf('hotspotStart');
    final secondAudio = native.log.lastIndexOf('audioStart');
    final secondService = native.log.lastIndexOf('serviceStart');
    expect(secondHotspot, greaterThan(lastStop), reason: 'điểm phát mới phải bật SAU khi điểm phát cũ tắt');
    expect(secondAudio, greaterThan(native.log.lastIndexOf('audioStop')));
    expect(secondService, greaterThan(lastServiceStop));
    expect(native.audioRunning, isTrue);
    await second.stop();
  });

  test('một lệnh tắt bị lỗi không chặn các lệnh tắt còn lại (micro, điểm phát, chạy nền)', () async {
    final host = LinkSession.host(localSettings());
    await host.start();
    native.failTimes['ttsStop'] = 1;
    native.failTimes['audioStop'] = 1;
    await host.stop();
    expect(native.count('hotspotStop'), 1);
    expect(native.count('serviceStop'), 1);
    expect(native.count('keepScreenOn'), 2); // bật lúc đầu + tắt lúc cuối
    // Gọi stop nhiều lần chỉ chạy một lần
    await host.stop();
    expect(native.count('serviceStop'), 1);
  });

  test('micro không mở được lúc đầu (app khác giữ micro) → tự thử lại và mở được', () async {
    native.failTimes['audioStart'] = 1;
    final host = LinkSession.host(localSettings());
    await host.start();
    expect(host.warnings.any((w) => w.contains('micro')), isTrue);
    await waitFor(() => native.count('audioStart') >= 2, timeout: const Duration(seconds: 6));
    await waitFor(() => !host.warnings.any((w) => w.contains('Không mở được micro')));
    await host.stop();
  });

  test('máy chủ: Android tắt điểm phát → tự bật lại với mã QR mới', () async {
    final host = LinkSession.host(localSettings());
    await host.start();
    final oldSsid = host.pairing!.ssid;
    FakePlatform.emit('kovi/wifi_events', {'type': 'hotspot', 'state': 'stopped', 'message': 'tắt'});
    expect(host.state, 'hotspot_stopped');
    await waitFor(() => host.state == 'waiting' && host.pairing!.ssid != oldSsid, timeout: const Duration(seconds: 4));
    expect(host.hotspotRestarts, 1);
    await host.stop();
  });

  test('máy chủ: bật điểm phát thất bại → nút Thử lại bật được', () async {
    native.failTimes['hotspotStart'] = 1;
    final host = LinkSession.host(localSettings());
    await host.start();
    expect(host.state, 'hotspot_failed');
    await host.retryHotspot();
    expect(host.state, 'waiting');
    expect(host.pairing, isNotNull);
    await host.stop();
  });

  test('máy khách: gói phụ đề hỏng bị bỏ qua, phiên vẫn chạy và đọc câu tiếp theo', () async {
    const secret = '0123456789abcdef';
    final fakeHost = TcpHostLink(secret: secret);
    await fakeHost.start();
    final info = PairingInfo(
        ssid: 'X', passphrase: 'p', security: 'wpa2', hostIp: '127.0.0.1', port: fakeHost.port, secret: secret, code: 'ABCDEF');
    final guest = LinkSession.guest(info);
    await guest.start();
    wifiEvent('available', gateway: '127.0.0.1');
    // Máy khách báo "đã nối" trước máy chủ một nhịp: gửi ngay lúc đó thì gói bị bỏ
    await waitFor(() => guest.connected && fakeHost.connected);
    // 'order' sai kiểu → Caption.fromJson ném lỗi
    fakeHost.send(jsonPacket(PacketType.caption, 0, {'id': 'a', 'order': 'không phải số'}));
    fakeHost.send(Packet(PacketType.caption, 0, 0, Uint8List.fromList(utf8.encode('{hỏng'))));
    final now = DateTime.now().millisecondsSinceEpoch;
    final good = Caption(
      id: 'b',
      order: 2,
      speaker: 'host',
      sourceLang: 'vi',
      sourceText: 'Xin chào',
      speechEndMs: now - 1000,
      targetLang: 'ko',
      translatedText: '안녕하세요',
      isFinal: true,
      translatedMs: now,
    );
    fakeHost.send(jsonPacket(PacketType.caption, 0, {...good.toJson(), 'age_ms': 0, 'speech_age_ms': 1000}));
    await waitFor(() => native.spoken.contains('안녕하세요'));
    expect(guest.connected, isTrue);
    await guest.stop();
    await fakeHost.close();
  });

  test('không đọc bản dịch của câu đã nói quá lâu (dịch chậm / dịch lại sau khi có mạng)', () async {
    final (host, guest) = await connectedPair();
    final now = DateTime.now().millisecondsSinceEpoch;
    Caption cap(String id, String text, int speechAgoMs) => Caption(
          id: id,
          order: id.hashCode,
          speaker: 'host',
          sourceLang: 'vi',
          sourceText: 'câu $id',
          speechEndMs: now - speechAgoMs,
          targetLang: 'ko',
          translatedText: text,
          isFinal: true,
          translatedMs: now,
        );
    host.pipeline!.onCaption(cap('old', '오래된 문장', 40000));
    host.pipeline!.onCaption(cap('new', '새 문장', 1500));
    await waitFor(() => native.spoken.contains('새 문장'));
    expect(native.spoken, isNot(contains('오래된 문장')));
    // Máy chủ cũng không đọc câu cũ của máy khách
    final g = Caption(
        id: 'g', order: 99, speaker: 'guest', sourceLang: 'ko', sourceText: '네', speechEndMs: now - 40000,
        targetLang: 'vi', translatedText: 'Vâng cũ', isFinal: true, translatedMs: now);
    host.pipeline!.onCaption(g);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(native.spoken, isNot(contains('Vâng cũ')));
    await guest.stop();
    await host.stop();
  });

  test('không có tai nghe → không đọc ra loa (mặc định)', () async {
    native.headset = false;
    final (host, guest) = await connectedPair();
    await Future<void>.delayed(const Duration(milliseconds: 1200)); // chờ cập nhật đường âm thanh
    final now = DateTime.now().millisecondsSinceEpoch;
    host.pipeline!.onCaption(Caption(
        id: 'x', order: 1, speaker: 'host', sourceLang: 'vi', sourceText: 'Chào', speechEndMs: now,
        targetLang: 'ko', translatedText: '안녕', isFinal: true, translatedMs: now));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(native.spoken, isEmpty);
    await guest.stop();
    await host.stop();
  });

  // ================================================================ chế độ Điểm phát di động

  group('Điểm phát di động', () {
    setUp(() => SharedPreferences.store.clear());

    test('chưa nhập tên điểm phát → báo cài đặt, không treo', () async {
      final host = LinkSession.host(AppSettings(linkMode: 'tether'));
      await host.start();
      expect(host.state, 'tether_setup');
      await host.stop();
    });

    test('máy chủ: điểm phát chưa bật → nhắc bật, mã QR vẫn có; bật lên → chờ máy khách', () async {
      native.tetherIp = null;
      final host = LinkSession.host(tetherSettings());
      await host.start();
      expect(host.state, 'tether_off');
      expect(native.count('hotspotStart'), 0, reason: 'không dùng điểm phát riêng của app');
      final qr = PairingInfo.fromQr(host.pairing!.toQr())!;
      expect(qr.isTether, isTrue);
      expect(qr.ssid, 'Galaxy S24 Hotspot');
      expect(qr.passphrase, 'matkhau123');
      native.tetherIp = '127.0.0.1';
      await waitFor(() => host.state == 'waiting', timeout: const Duration(seconds: 4));
      expect(host.pairing!.hostIp, '127.0.0.1');
      await host.stop();
    });

    test('nối được; mất Wi-Fi thì KHÔNG xin vào lại / không bắt quét mã, Wi-Fi có lại thì tự nối', () async {
      native.tetherIp = '127.0.0.1';
      final host = LinkSession.host(tetherSettings());
      await host.start();
      final guest = LinkSession.guest(PairingInfo.fromQr(host.pairing!.toQr())!);
      await guest.start();
      expect(native.count('wifiWatch'), 1);
      wifiEvent('available', gateway: '127.0.0.1');
      await waitFor(() => host.connected && guest.connected);
      wifiEvent('lost');
      expect(guest.state, 'wifi_lost');
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(native.joins, isEmpty, reason: 'Android tự nối lại mạng đã lưu, app không xin vào');
      expect(guest.state, 'wifi_lost', reason: 'không bao giờ bắt quét lại mã');
      wifiEvent('available', gateway: '127.0.0.1');
      await waitFor(() => host.connected && guest.connected);
      await guest.stop();
      await host.stop();
    });

    test('máy chủ đang có máy khách thì dò điểm phát trượt cũng không báo tắt', () async {
      native.tetherIp = '127.0.0.1';
      final host = LinkSession.host(tetherSettings());
      await host.start();
      final guest = LinkSession.guest(host.pairing!);
      await guest.start();
      wifiEvent('available', gateway: '127.0.0.1');
      await waitFor(() => host.connected && guest.connected);
      native.tetherIp = null;
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      expect(host.state, 'connected');
      await guest.stop();
      await host.stop();
    });

    test('máy khách: lần đầu hỏi lưu Wi-Fi một lần; phiên sau không hỏi lại', () async {
      final info = PairingInfo(
          ssid: 'Galaxy S24 Hotspot', passphrase: 'matkhau123', security: 'wpa2', hostIp: null, port: 1,
          secret: '0123456789abcdef', code: 'ABCDEF', mode: 'tether');
      final g1 = LinkSession.guest(info);
      await g1.start();
      await waitFor(() => native.count('wifiSave') == 1, timeout: const Duration(seconds: 5));
      await g1.stop();
      final g2 = LinkSession.guest(info);
      await g2.start();
      await Future<void>.delayed(const Duration(seconds: 4));
      expect(native.count('wifiSave'), 1);
      await g2.stop();
    });

    test('máy khách: người dùng không lưu Wi-Fi → hiện nút Lưu Wi-Fi / Cài đặt Wi-Fi', () async {
      native.wifiSaveResult = 'rejected';
      final info = PairingInfo(
          ssid: 'Galaxy S24 Hotspot', passphrase: 'matkhau123', security: 'wpa2', hostIp: null, port: 1,
          secret: '0123456789abcdef', code: 'ABCDEF', mode: 'tether');
      final g = LinkSession.guest(info);
      await g.start();
      await waitFor(() => g.wifiSettingsHint, timeout: const Duration(seconds: 5));
      native.wifiSaveResult = 'saved';
      await g.saveHostWifi();
      expect(g.wifiSettingsHint, isFalse);
      await g.stop();
    });

    test('máy khách nối nhầm Wi-Fi khác (không thấy máy chủ) → gợi ý chọn đúng mạng', () async {
      final info = PairingInfo(
          ssid: 'Galaxy S24 Hotspot', passphrase: 'matkhau123', security: 'wpa2', hostIp: null, port: 1,
          secret: '0123456789abcdef', code: 'ABCDEF', mode: 'tether');
      SharedPreferences.store['savedTetherWifi'] = 'Galaxy S24 Hotspot\nmatkhau123\nwpa2';
      final g = LinkSession.guest(info);
      await g.start();
      wifiEvent('available', gateway: '127.0.0.1'); // cổng 1: không có máy chủ nào
      await waitFor(() => g.wifiSettingsHint, timeout: const Duration(seconds: 16));
      expect(g.message, contains('nhầm mạng'));
      await g.stop();
    });
  });
}
