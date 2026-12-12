// BÁO LỖI BẰNG TIẾNG BÍP TRONG TAI NGHE + RUNG: có lỗi thật thì cả hai máy báo (mỗi lỗi một lần), lỗi chớp
// nhoáng / tạm dừng / tự nghỉ / chính máy đang gọi điện thì không báo; đang gọi điện thì chỉ rung, không bíp.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:kovi_talk/link/error_alert.dart';
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:test/test.dart';

import 'chaos_kit.dart' show waitFor;
import 'link_session_sim_test.dart' show FakeNative, wifiEvent, localSettings;
import 'pause_test.dart' show CountingStt, EchoTranslator;

late FakeNative native;
late Directory tmp;

/// Các lần app gọi xuống Android để báo lỗi (tham số 'tone')
final List<bool> alertCalls = [];

Future<(LinkSession, LinkSession)> pair() async {
  final host = LinkSession.host(localSettings());
  await host.start();
  final guest = LinkSession.guest(host.pairing!);
  await guest.start();
  wifiEvent('available', gateway: '127.0.0.1');
  await waitFor(() => host.connected && guest.connected);
  return (host, guest);
}

Future<void> idle(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  group('quy tắc báo lỗi', () {
    late List<Map<String, String>> fired;
    late ErrorAlerter a;
    setUp(() {
      ErrorAlerter.confirmMs = 2000;
      ErrorAlerter.minGapMs = 20000;
      ErrorAlerter.repeatSameMs = 120000;
      fired = [];
      a = ErrorAlerter(fired.add);
    });

    test('lỗi phải kéo dài 2 giây mới báo; báo một lần dù kéo dài mãi', () {
      a.update({'link': 'Mất kết nối'}, 0);
      a.update({'link': 'Mất kết nối'}, 1000);
      expect(fired, isEmpty);
      a.update({'link': 'Mất kết nối'}, 2000);
      expect(fired, [
        {'link': 'Mất kết nối'}
      ]);
      for (var t = 3000; t < 300000; t += 1000) {
        a.update({'link': 'Mất kết nối – đang nối lại (lần ${t ~/ 1000})'}, t);
      }
      expect(fired, hasLength(1), reason: 'chữ đổi nhưng vẫn là lỗi cũ');
    });

    test('lỗi chớp nhoáng (dưới 2 giây) không báo', () {
      a.update({'link': 'x'}, 0);
      a.update({'link': 'x'}, 1000);
      a.update({}, 1900);
      a.update({}, 5000);
      expect(fired, isEmpty);
    });

    test('lỗi mới trong 20 giây sau lần báo trước: gộp vào lần báo sau (nếu còn), lỗi đã hết thì thôi', () {
      a.update({'a': 'A'}, 0);
      a.update({'a': 'A'}, 2000);
      expect(fired, hasLength(1));
      a.update({'a': 'A', 'b': 'B', 'c': 'C'}, 3000);
      a.update({'a': 'A', 'b': 'B', 'c': 'C'}, 10000);
      expect(fired, hasLength(1), reason: 'chưa đủ 20 giây');
      a.update({'a': 'A', 'b': 'B'}, 15000); // c đã hết
      a.update({'a': 'A', 'b': 'B'}, 22000);
      expect(fired, hasLength(2));
      expect(fired[1], {'b': 'B'});
    });

    test('lỗi chập chờn (hết rồi quay lại trong 2 phút) không báo lại; quá 2 phút thì báo lại', () {
      a.update({'n': 'N'}, 0);
      a.update({'n': 'N'}, 2000);
      var t = 2000;
      for (var i = 0; i < 6; i++) {
        a.update({}, t += 5000);
        a.update({'n': 'N'}, t += 5000);
        a.update({'n': 'N'}, t += 5000);
      }
      expect(fired, hasLength(1));
      a.update({}, t += 1000);
      a.update({}, t += 130000);
      a.update({'n': 'N'}, t += 1000);
      a.update({'n': 'N'}, t += 2000);
      expect(fired, hasLength(2));
    });
  });

  group('phiên hai máy', () {
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('kovi_alert');
      native = FakeNative(tmp.path);
      FakePlatform.reset();
      alertCalls.clear();
      SharedPreferences.store.remove('errorAlert'); // test "tắt bíp + rung" lưu lại – không để lan sang test sau
      FakePlatform.methodHandlers['kovi/native'] = (m, args) {
        if (m == 'alertError') alertCalls.add((args as Map)['tone'] != false);
        return native.handle(m, args);
      };
      LinkSession.firstRejoinDelay = const Duration(milliseconds: 100);
      LinkSession.rejoinInterval = const Duration(milliseconds: 300);
      LinkSession.maxRejoinAttempts = 1000;
      LinkSession.stallTimeoutMs = 3000;
      ErrorAlerter.confirmMs = 2000;
      ErrorAlerter.minGapMs = 20000;
      ErrorAlerter.repeatSameMs = 120000;
      // Nhận dạng / dịch giả: phiên đủ cài đặt (không có cảnh báo "chưa nhập API key")
      LinkSession.debugSttFactory = (speaker, _) => CountingStt(speaker);
      LinkSession.debugRouterFactory = () => TranslationRouter(primary: EchoTranslator());
    });
    tearDown(() {
      LinkSession.debugSttFactory = null;
      LinkSession.debugRouterFactory = null;
      LinkSession.maxRejoinAttempts = 8;
      LinkSession.stallTimeoutMs = 5000;
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('mất kết nối thật → cả hai máy bíp + rung một lần; nối lại rồi không báo thêm', () async {
      final (host, guest) = await pair();
      await idle(3000);
      expect(alertCalls, isEmpty, reason: 'đang bình thường thì không báo');
      wifiEvent('lost');
      await waitFor(() => guest.errorAlerter.alerts == 1 && host.errorAlerter.alerts == 1,
          timeout: const Duration(seconds: 15));
      expect(alertCalls.every((t) => t), isTrue, reason: 'không có cuộc gọi → có bíp');
      expect(guest.events.any((e) => e.contains('Báo lỗi (bíp tai nghe + rung)')), isTrue);
      wifiEvent('available', gateway: '127.0.0.1');
      await waitFor(() => host.connected && guest.connected, timeout: const Duration(seconds: 10));
      await idle(4000);
      expect(alertCalls, hasLength(2));
      await guest.stop();
      await host.stop();
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('mất Wi-Fi chớp nhoáng (nối lại ngay) → không báo', () async {
      final (host, guest) = await pair();
      wifiEvent('lost');
      await idle(300);
      wifiEvent('available', gateway: '127.0.0.1');
      await waitFor(() => host.connected && guest.connected);
      await idle(4000);
      expect(alertCalls, isEmpty);
      await guest.stop();
      await host.stop();
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('máy chủ bấm tạm dừng → không báo lỗi', () async {
      final (host, guest) = await pair();
      await host.setPaused(true);
      await waitFor(() => guest.notices.containsKey('paused'));
      await idle(4000);
      expect(alertCalls, isEmpty);
      await host.setPaused(false);
      await guest.stop();
      await host.stop();
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('micro bị app khác chiếm → báo; có cuộc gọi điện → chỉ rung (không bíp), không báo vì chính cuộc gọi',
        () async {
      final (host, guest) = await pair();
      FakePlatform.emit('kovi/audio_events', 'mic_silenced');
      await waitFor(() => alertCalls.length == 2, timeout: const Duration(seconds: 6));
      expect(alertCalls, [true, true]);
      FakePlatform.emit('kovi/audio_events', 'mic_ok');
      ErrorAlerter.minGapMs = 0;
      // Cả hai máy (cùng một Android giả) có cuộc gọi: mỗi máy thấy máy kia "đang gọi" → báo, nhưng chỉ rung
      FakePlatform.emit('kovi/audio_events', 'phone_call');
      await waitFor(() => alertCalls.length == 4, timeout: const Duration(seconds: 6));
      expect(alertCalls.sublist(2), [false, false], reason: 'đang gọi điện thì không bíp vào cuộc gọi');
      expect(host.currentProblems().keys, isNot(contains('local:call')));
      FakePlatform.emit('kovi/audio_events', 'resumed');
      await guest.stop();
      await host.stop();
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('tắt "bíp + rung" trên một máy → máy đó không báo, máy kia vẫn báo', () async {
      final (host, guest) = await pair();
      await guest.setErrorAlertEnabled(false);
      FakePlatform.emit('kovi/audio_events', 'mic_silenced');
      await waitFor(() => host.errorAlerter.alerts == 1, timeout: const Duration(seconds: 6));
      await idle(2500);
      expect(guest.errorAlerter.alerts, 0);
      expect(alertCalls, hasLength(1));
      FakePlatform.emit('kovi/audio_events', 'mic_ok');
      await guest.stop();
      await host.stop();
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('máy chủ bấm Kết thúc → máy khách kết thúc theo ngay, không bíp báo mất kết nối', () async {
      final (host, guest) = await pair();
      await host.stop();
      await waitFor(() => guest.endedByPeer, timeout: const Duration(seconds: 3));
      await guest.stop(); // màn hình gọi lại khi đóng – không được gửi gì / lỗi gì thêm
      expect(guest.events.any((e) => e.contains('Kết thúc phiên (máy kia đã kết thúc)')), isTrue);
      expect(host.endedByPeer, isFalse);
      await idle(3500);
      expect(alertCalls, isEmpty);
      expect(guest.errorAlerter.alerts + host.errorAlerter.alerts, 0);
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('máy khách bấm Kết thúc → máy chủ kết thúc theo, không bíp', () async {
      final (host, guest) = await pair();
      await guest.stop();
      await waitFor(() => host.endedByPeer, timeout: const Duration(seconds: 3));
      expect(host.events.any((e) => e.contains('Máy kia đã bấm Kết thúc')), isTrue);
      await idle(3500);
      expect(alertCalls, isEmpty);
      await host.stop();
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('máy kia tắt đột ngột (không kịp báo kết thúc) → vẫn bíp báo mất kết nối, không tự kết thúc', () async {
      final (host, guest) = await pair();
      // Máy khách "chết": không gửi gì nữa, máy chủ chỉ thấy kết nối kẹt rồi mất
      wifiEvent('lost');
      await waitFor(() => host.errorAlerter.alerts == 1, timeout: const Duration(seconds: 15));
      expect(host.endedByPeer, isFalse);
      expect(guest.endedByPeer, isFalse);
      await guest.stop();
      await host.stop();
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('máy chủ chưa nhập API key → máy chủ báo một lần (lỗi cài đặt thật)', () async {
      LinkSession.debugSttFactory = null;
      LinkSession.debugRouterFactory = null;
      final (host, guest) = await pair();
      await waitFor(() => host.errorAlerter.alerts == 1, timeout: const Duration(seconds: 6));
      await idle(3000);
      expect(host.errorAlerter.alerts, 1);
      await guest.stop();
      await host.stop();
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('máy chủ chưa có máy khách (đang chờ quét mã) → không coi là lỗi', () async {
      final host = LinkSession.host(localSettings());
      await host.start();
      await idle(3500);
      expect(host.state, 'waiting');
      expect(alertCalls, isEmpty);
      FakePlatform.emit('kovi/mic', Uint8List(3200));
      await host.stop();
    }, timeout: const Timeout(Duration(seconds: 20)));
  });
}
