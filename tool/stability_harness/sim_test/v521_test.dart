// BẢN 5.21 – lỗi tìm thấy trong nhật ký dùng thật 29/11 (máy chủ Galaxy S20 FE, máy khách Galaxy Tab S10+):
// 1. Soniox trả token hỏng "�<end>" → câu "�<end>" được chốt kiểu dự phòng và dịch ra "[?]" (12 lần trong ngày).
// 2. Đang tạm dừng: ngắt/nối lại 30 lần trong 40 phút (ngưỡng 5 giây) và bíp + rung dù không ai đang nói.
import 'dart:io';

import 'package:kovi_talk/link/link_session.dart';
import 'package:flutter/services.dart';
import 'package:kovi_talk/link/protocol.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:test/test.dart';

import 'chaos_kit.dart' show RawServer, waitFor;
import 'link_session_sim_test.dart' as sim show FakeNative, native, tmp, wifiEvent;

void main() {
  group('token Soniox hỏng', () {
    test('"�<end>" là dấu hết câu, không phải chữ', () {
      final m = parseSonioxMessage({
        'tokens': [
          {'text': '�<end>', 'is_final': true, 'start_ms': 100},
        ],
      });
      expect(m.finalTokens, hasLength(1));
      expect(m.finalTokens.single.isEndpoint, isTrue);
      expect(m.finalTokens.single.text, isEmpty);
    });

    test('chữ dính dấu hết câu → tách thành chữ + dấu hết câu; ký tự lỗi bị bỏ', () {
      final m = parseSonioxMessage({
        'tokens': [
          {'text': '�, 오빠', 'is_final': true, 'start_ms': 0, 'end_ms': 300, 'language': 'ko'},
          {'text': '요<end>', 'is_final': true, 'start_ms': 300, 'language': 'ko'},
        ],
      });
      expect(m.finalTokens.map((t) => t.text).toList(), [', 오빠', '요', '']);
      expect(m.finalTokens.last.isEndpoint, isTrue);
      expect(m.finalTokens.where((t) => t.text.contains('�')), isEmpty);
    });

    test('token thường và "<end>" chuẩn vẫn như cũ', () {
      final m = parseSonioxMessage({
        'tokens': [
          {'text': '안녕', 'is_final': true, 'start_ms': 0, 'end_ms': 200},
          {'text': '<end>', 'is_final': true, 'start_ms': 200},
          {'text': '하세', 'is_final': false},
          {'text': '�<end>', 'is_final': false},
        ],
      });
      expect(m.finalTokens.map((t) => t.text).toList(), ['안녕', '']);
      expect(m.finalTokens.last.isEndpoint, isTrue);
      expect(m.partialToken?.text, '하세');
    });
  });

  group('đang tạm dừng', () {
    setUp(() {
      sim.tmp = Directory.systemTemp.createTempSync('kovi_v521');
      sim.native = sim.FakeNative(sim.tmp.path);
      FakePlatform.reset();
      FakePlatform.methodHandlers['kovi/native'] = sim.native.handle;
      LinkSession.stallTimeoutMs = 5000;
      LinkSession.pausedStallTimeoutMs = 10000;
      LinkSession.pausedLinkAlertMs = 30000;
    });
    tearDown(() {
      LinkSession.pausedStallTimeoutMs = 15000;
      try {
        sim.tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('máy chủ im 7 giây lúc tạm dừng → chưa ngắt; quá ngưỡng mới ngắt và không báo lỗi (bíp) ngay', () async {
      final server = await RawServer.start();
      final guest = LinkSession.guest(PairingInfo(
        ssid: 'Galaxy S202',
        passphrase: 'matkhau123',
        security: 'wpa2',
        hostIp: '127.0.0.1',
        port: server.port,
        secret: '0123456789abcdef',
        code: 'ABCDEF',
        mode: 'tether',
      ));
      await guest.start();
      sim.wifiEvent('available', gateway: '127.0.0.1');
      await waitFor(() => guest.connected);
      // Lần nối lại không được trả lời (để quan sát lúc đang mất kết nối; nối lại trên máy tính chỉ mất ~20 ms)
      server.acceptAuth = (i) => i == 0;
      final peer = server.peers.last;
      peer.send(jsonPacket(PacketType.control, DateTime.now().millisecondsSinceEpoch, {'paused': true}));
      await waitFor(() => guest.paused);
      // Máy chủ thôi trả lời (sóng nghẽn một chiều như máy thật)
      peer.autoPong = false;
      await Future<void>.delayed(const Duration(seconds: 7));
      expect(guest.connected, isTrue, reason: 'đang tạm dừng: 7 giây im lặng chưa phải mất kết nối');
      expect(guest.events.any((e) => e.contains('Không nhận được dữ liệu')), isFalse);
      await waitFor(() => guest.events.any((e) => e.contains('Không nhận được dữ liệu')),
          timeout: const Duration(seconds: 8));
      expect(guest.events.any((e) => e.contains('Không nhận được dữ liệu 10 giây (đang tạm dừng)')), isTrue);
      expect(guest.connected, isFalse);
      // Vừa mất kết nối lúc tạm dừng: không có lỗi "mất kết nối" để bíp
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(guest.currentProblems().containsKey('link'), isFalse);
      expect(guest.events.any((e) => e.startsWith('Báo lỗi') && e.contains('Mất kết nối')), isFalse);
      await guest.stop();
      await server.close();
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('không tạm dừng → vẫn ngắt sau 5 giây và báo mất kết nối như cũ', () async {
      final server = await RawServer.start();
      final guest = LinkSession.guest(PairingInfo(
        ssid: 'Galaxy S202',
        passphrase: 'matkhau123',
        security: 'wpa2',
        hostIp: '127.0.0.1',
        port: server.port,
        secret: '0123456789abcdef',
        code: 'ABCDEF',
        mode: 'tether',
      ));
      await guest.start();
      sim.wifiEvent('available', gateway: '127.0.0.1');
      await waitFor(() => guest.connected);
      server.acceptAuth = (i) => i == 0;
      server.peers.last.autoPong = false;
      await waitFor(() => guest.events.any((e) => e.contains('Không nhận được dữ liệu')),
          timeout: const Duration(seconds: 9));
      expect(guest.connected, isFalse);
      expect(guest.events.any((e) => e.contains('Không nhận được dữ liệu 5 giây')), isTrue);
      expect(guest.currentProblems().containsKey('link'), isTrue);
      await guest.stop();
      await server.close();
    }, timeout: const Timeout(Duration(seconds: 60)));
  });
  group('mỗi lúc một phiên', () {
    setUp(() {
      sim.tmp = Directory.systemTemp.createTempSync('kovi_v521b');
      sim.native = sim.FakeNative(sim.tmp.path);
      FakePlatform.reset();
      FakePlatform.methodHandlers['kovi/native'] = sim.native.handle;
    });
    tearDown(() {
      try {
        sim.tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('phiên cũ còn chạy mà bắt đầu phiên mới → phiên cũ được kết thúc trước', () async {
      final server = await RawServer.start();
      PairingInfo info() => PairingInfo(
            ssid: 'Galaxy S202',
            passphrase: 'matkhau123',
            security: 'wpa2',
            hostIp: '127.0.0.1',
            port: server.port,
            secret: '0123456789abcdef',
            code: 'ABCDEF',
            mode: 'tether',
          );
      final first = LinkSession.guest(info());
      await first.start();
      sim.wifiEvent('available', gateway: '127.0.0.1');
      await waitFor(() => first.connected);
      final second = LinkSession.guest(info());
      await second.start();
      expect(first.events.any((e) => e.contains('Một phiên mới được bắt đầu')), isTrue);
      expect(first.events.any((e) => e.contains('Kết thúc phiên')), isTrue);
      expect(second.events.any((e) => e.contains('Phiên trước vẫn đang chạy')), isTrue);
      sim.wifiEvent('available', gateway: '127.0.0.1');
      await waitFor(() => second.connected);
      await second.stop();
      await server.close();
    }, timeout: const Timeout(Duration(seconds: 60)));
  });
}
