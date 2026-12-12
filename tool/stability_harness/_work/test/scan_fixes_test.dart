// Lỗi tìm được khi rà soát toàn bộ code (bản 5.12): mỗi test tái hiện đúng một lỗi.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:kovi_talk/diagnostics/log_bundle.dart';
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/link/protocol.dart';
import 'package:kovi_talk/link/tcp_link.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:test/test.dart';

import 'chaos_kit.dart' show waitFor;
import 'link_session_sim_test.dart' show FakeNative, wifiEvent, localSettings, tetherSettings;
import 'pause_test.dart' show CountingStt, EchoTranslator;

late FakeNative native;
late Directory tmp;
final List<CountingStt> stts = [];

int _now() => DateTime.now().millisecondsSinceEpoch;

void main() {
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kovi_scan');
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
  });

  tearDown(() {
    LinkSession.debugSttFactory = null;
    LinkSession.debugRouterFactory = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('máy chủ bấm Tạm dừng rồi Tiếp tục thật nhanh → micro máy khách vẫn mở (không "chết" im lặng)', () async {
    // Máy chủ giả: chỉ là cổng TCP, để gửi lệnh tạm dừng / tiếp tục sát nhau
    final fakeHost = TcpHostLink(secret: '0123456789abcdef');
    await fakeHost.start();
    final info = PairingInfo(
      ssid: 'DIRECT-x',
      passphrase: 'pass12345',
      security: 'wpa2',
      hostIp: '127.0.0.1',
      port: fakeHost.port,
      secret: '0123456789abcdef',
      code: 'ABCDEF',
    );
    final guest = LinkSession.guest(info);
    await guest.start();
    wifiEvent('available', gateway: '127.0.0.1');
    await waitFor(() => guest.connected && fakeHost.connected);
    await waitFor(() => native.audioRunning);

    // Lệnh dừng đọc chậm một chút (máy thật: hàng đợi lệnh của Android đang bận) → hai lệnh chồng nhau
    native.delays['ttsStop'] = const Duration(milliseconds: 80);
    fakeHost.send(jsonPacket(PacketType.control, _now(), {'paused': true}));
    fakeHost.send(jsonPacket(PacketType.control, _now(), {'paused': false}));

    await waitFor(() => !guest.paused);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    native.delays.remove('ttsStop');
    // Chờ đủ lâu để cơ chế tự mở lại micro (nếu có) kịp chạy
    await waitFor(() => native.audioRunning, timeout: const Duration(seconds: 6));
    expect(guest.paused, isFalse);
    expect(native.log.lastIndexOf('keepScreenOn'), greaterThan(native.log.lastIndexOf('audioStop')));

    await guest.stop();
    await fakeHost.close();
  });

  test('bấm Kết thúc ngay lúc máy chủ đang khởi động → không còn phiên nhận dạng nào chạy ngầm (tốn tiền Soniox)',
      () async {
    for (final settings in [localSettings(), tetherSettings()]) {
      stts.clear();
      native.tetherIp = '127.0.0.1';
      // Đọc file từ khóa chậm (máy bận) → bấm Kết thúc rơi đúng vào lúc đang dựng phần dịch
      native.delays['appDir'] = const Duration(milliseconds: 400);
      final host = LinkSession.host(settings);
      final starting = host.start();
      await waitFor(() => native.log.contains('logDir') && native.count('logDir') >= 2,
          timeout: const Duration(seconds: 5));
      await host.stop();
      await starting;
      await Future<void>.delayed(const Duration(milliseconds: 700));
      native.delays.clear();
      expect(stts.where((s) => s.started && !s.stopped), isEmpty,
          reason: '${settings.linkMode}: phiên nhận dạng mở sau khi đã kết thúc');
      expect(host.pipeline == null || !host.pipeline!.ready || stts.every((s) => s.stopped), isTrue);
      native.log.clear();
    }
  });

  test('máy chủ bắt đầu phiên MỚI, máy khách quét mã mới → câu mới hiện ở cuối, không lẫn / không bị xóa vì câu cũ',
      () async {
    // (Tìm ra khi chạy hai máy ảo: câu của phiên mới đánh số lại từ 1 → bị xếp lên đầu danh sách, đầy 200 câu
    // thì chính câu mới bị xóa.)
    PairingInfo infoOf(TcpHostLink h, String secret, String code) => PairingInfo(
        ssid: 'KoviTest', passphrase: 'matkhau123', security: 'wpa2', hostIp: '127.0.0.1',
        port: h.port, secret: secret, code: code, mode: 'tether');
    Map<String, Object?> cap(String id, int order) => {
          'id': id, 'order': order, 'speaker': 'host', 'src_lang': 'vi', 'tgt_lang': 'ko', 'src': 'xin chào',
          'tr': '안녕하세요', 'final': true, 'speech_end_ms': _now(), 'speech_age_ms': 0,
        };
    final a = TcpHostLink(secret: '0123456789abcdef');
    await a.start();
    final guest = LinkSession.guest(infoOf(a, '0123456789abcdef', 'AAAAAA'));
    await guest.start();
    wifiEvent('available', gateway: '127.0.0.1');
    await waitFor(() => guest.connected && a.connected);
    for (var i = 1; i <= 210; i++) {
      a.send(jsonPacket(PacketType.caption, _now(), cap('a$i', 140 + i)));
    }
    await waitFor(() => guest.captions.length == 200);
    // Máy chủ kết thúc phiên, bắt đầu phiên mới (mã mới, khóa mới)
    await a.close();
    final b = TcpHostLink(secret: 'fedcba9876543210');
    await b.start();
    await guest.rejoin(infoOf(b, 'fedcba9876543210', 'BBBBBB'));
    wifiEvent('available', gateway: '127.0.0.1');
    await waitFor(() => guest.connected && b.connected);
    b.send(jsonPacket(PacketType.caption, _now(), cap('b1', 1)));
    b.send(jsonPacket(PacketType.caption, _now(), cap('b2', 2)));
    await waitFor(() => guest.captions.any((c) => c.id == 'b2'));
    expect(guest.captions.last.id, 'b2', reason: 'câu mới nhất phải ở cuối màn hình');
    expect(guest.captions.any((c) => c.id.startsWith('a')), isFalse, reason: 'không lẫn hội thoại của phiên cũ');
    await guest.stop();
    await b.close();
  });

  test('nhật ký máy khách không lộ mật khẩu Wi-Fi của máy chủ (có trong dòng hướng dẫn trên màn hình)', () async {
    final f = await buildLogBundle(LogBundleOptions(
      logDir: tmp.path,
      outDir: '${tmp.path}/share',
      sessionSnapshot: 'Vai trò: máy khách · trạng thái: joining_wifi (Mở Cài đặt Wi-Fi, chọn "Galaxy" và nhập '
          'mật khẩu "matkhauHost77" (chỉ một lần).)',
      extraSecrets: const ['matkhauHost77'],
    ));
    expect(f.readAsStringSync(), isNot(contains('matkhauHost77')));
  });

  test('mở file nhật ký sự kiện chậm hơn bấm Kết thúc → file vẫn được đóng, không ghi tiếp sau khi kết thúc',
      () async {
    native.delays['logDir'] = const Duration(milliseconds: 300);
    final host = LinkSession.host(localSettings());
    final starting = host.start();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await host.stop();
    await starting;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final files = tmp.listSync().whereType<File>().where((f) => f.path.contains('su_kien_')).toList();
    for (final f in files) {
      // Windows: file còn mở thì không xóa được
      expect(() => f.deleteSync(), returnsNormally, reason: 'file nhật ký sự kiện vẫn đang mở');
    }
    native.delays.clear();
  });
}
