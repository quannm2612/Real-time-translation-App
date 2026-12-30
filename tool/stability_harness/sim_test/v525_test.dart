// BẢN 5.25 (đợt 2 theo đề xuất sửa lỗi ngày 09/12):
// 1.4 – máy khách dùng Cài đặt của chính nó (bản cũ luôn null).
// 1.6 – model trả chữ nhưng quên thẻ <dich> → không bị hủy oan sau firstTokenTimeout; model "suy nghĩ" lan man
//       hơn 300 ký tự không có thẻ → chuyển model dự phòng ngay.
// 2.1 – hàng chờ Soniox sau khi rớt: rớt ngắn giữ âm thanh + một lệnh "chốt câu" (đặt sau âm thanh); rớt lâu bỏ hết.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/link/protocol.dart';
import 'package:kovi_talk/settings/app_settings.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:kovi_talk/translation/model_translators.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:test/test.dart';

import 'chaos_kit.dart' show RawServer;
import 'link_session_sim_test.dart' as sim show FakeNative, native, tmp, wifiEvent;
import 'soniox_resilience_test.dart' show FakeSoniox, waitFor;

/// Claude giả trên máy: trả lời SSE theo [script] (mỗi phần: chờ rồi gửi chữ).
class FakeClaude {
  late HttpServer server;
  List<(Duration, String)> script = [];
  int requests = 0;

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      requests++;
      await utf8.decoder.bind(req).join();
      req.response.headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8');
      // Gửi từng mẩu ngay (không gom tới cuối) – như máy chủ thật đang "stream"
      req.response.bufferOutput = false;
      try {
        for (final (wait, text) in script) {
          await Future<void>.delayed(wait);
          req.response.write('event: content_block_delta\n'
              'data: ${jsonEncode({'type': 'content_block_delta', 'delta': {'type': 'text_delta', 'text': text}})}\n\n');
          await req.response.flush();
        }
        req.response.write('event: message_stop\ndata: {"type":"message_stop"}\n\n');
        await req.response.close();
      } catch (_) {}
    });
  }

  Uri get url => Uri.parse('http://127.0.0.1:${server.port}/v1/messages');
}

class LocalClaude extends AnthropicTranslator {
  final Uri url;
  final String name;
  LocalClaude(this.url, this.name) : super('k', 'm');
  @override
  Uri get endpoint => url;
  @override
  String get displayName => name;
}

void main() {
  group('1.4 máy khách dùng Cài đặt của chính nó', () {
    setUp(() {
      sim.tmp = Directory.systemTemp.createTempSync('kovi_v525');
      sim.native = sim.FakeNative(sim.tmp.path);
      FakePlatform.reset();
      FakePlatform.methodHandlers['kovi/native'] = sim.native.handle;
    });
    tearDown(() {
      try {
        sim.tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('tắt "Giữ màn hình sáng" trên máy khách → phiên khách không giữ màn hình sáng', () async {
      final server = await RawServer.start();
      final guest = LinkSession.guest(
        PairingInfo(
          ssid: 'Galaxy S202',
          passphrase: 'matkhau123',
          security: 'wpa2',
          hostIp: '127.0.0.1',
          port: server.port,
          secret: '0123456789abcdef',
          code: 'ABCDEF',
          mode: 'tether',
        ),
        AppSettings()..keepScreenOn = false,
      );
      await guest.start();
      sim.wifiEvent('available', gateway: '127.0.0.1');
      await waitFor(() => guest.connected);
      expect(sim.native.keepScreenOnArgs.first, false);
      expect(guest.settings?.keepScreenOn, false);
      await guest.stop();
      await server.close();
    }, timeout: const Timeout(Duration(seconds: 30)));
  });

  group('1.6 thẻ <dich>', () {
    late FakeClaude primary;
    late FakeClaude backup;
    setUp(() async {
      primary = FakeClaude();
      backup = FakeClaude()..script = [(Duration.zero, '<dich>Bản dự phòng</dich>')];
      await primary.start();
      await backup.start();
    });
    tearDown(() async {
      await primary.server.close(force: true);
      await backup.server.close(force: true);
    });

    TranslationRouter router() => TranslationRouter(
          primary: LocalClaude(primary.url, 'chính'),
          fallback: LocalClaude(backup.url, 'dự phòng'),
          firstTokenTimeout: const Duration(seconds: 1),
          totalTimeout: const Duration(seconds: 8),
        );

    test('model quên thẻ <dich>, dịch xong sau 2,5 giây (quá firstTokenTimeout 1 giây) → vẫn dùng model chính', () async {
      primary.script = [
        (const Duration(milliseconds: 200), 'Anh muốn '),
        (const Duration(milliseconds: 1200), 'ăn gì '),
        (const Duration(milliseconds: 1100), 'tối nay?'),
      ];
      final r = await router().translate('dịch câu này');
      expect(r.text, 'Anh muốn ăn gì tối nay?');
      expect(r.modelName, 'chính');
      expect(r.usedFallback, isFalse);
      expect(backup.requests, 0);
    });

    test('model "suy nghĩ" lan man hơn 300 ký tự không có thẻ → chuyển model dự phòng ngay, không chờ hết giờ', () async {
      final ramble = "I'll think about the best translation here. Maybe the literal translation would be odd, "
          'so alternatively I could keep it casual. ';
      primary.script = [
        for (var i = 0; i < 6; i++) (const Duration(milliseconds: 100), ramble),
        (const Duration(seconds: 6), '<dich>muộn</dich>'),
      ];
      final watch = Stopwatch()..start();
      final r = await router().translate('dịch câu này');
      expect(r.text, 'Bản dự phòng');
      expect(r.usedFallback, isTrue);
      expect(watch.elapsedMilliseconds, lessThan(3000), reason: 'không chờ tới totalTimeout 8 giây');
    });

    test('câu dài dịch thẳng không thẻ (không có lời "suy nghĩ") → không bị coi là lan man', () async {
      final long = 'Hôm nay trời đẹp quá, mình đi dạo bờ sông rồi ăn tối ở quán quen nhé. ' * 6;
      primary.script = [(const Duration(milliseconds: 100), long)];
      final r = await router().translate('dịch câu này');
      expect(r.modelName, 'chính');
      expect(r.text, long.trim());
    });
  });

  group('2.1 hàng chờ Soniox sau khi rớt', () {
    /// Âm thanh từng phiên Soniox nhận được (byte) và lệnh văn bản (theo thứ tự).
    Future<(FakeSoniox, Map<int, List<Object>>)> server({bool Function(int attempt)? reject}) async {
      final got = <int, List<Object>>{};
      final s = FakeSoniox()
        ..rejectUpgrade = reject
        ..onMessage = (ws, i, m) {
          final list = got.putIfAbsent(i, () => []);
          if (m is List<int>) {
            list.add(m.length);
          } else if (m is String && m.contains('"type"')) {
            list.add(m);
          }
        };
      await s.start();
      return (s, got);
    }

    /// Đẩy 3 giây âm thanh thật nhanh: Soniox giả không báo "đã xử lý tới đâu" nên app chỉ gửi ~1,5 giây, phần còn
    /// lại giữ trong hàng chờ; rồi "chốt câu" (đi sau âm thanh đang giữ).
    Future<void> fill(SonioxStream stt) async {
      for (var k = 0; k < 30; k++) {
        stt.sendAudio(Uint8List(3200)..fillRange(0, 3200, 0x20)); // 100 ms có tiếng (im lặng được gửi trước nhiều hơn, 5.36)
      }
      stt.finalize();
    }

    test('rớt ngắn → phiên mới nhận tiếp âm thanh còn giữ, rồi MỘT lệnh chốt câu ở cuối', () async {
      final (s, got) = await server();
      final stt = SonioxStream(apiKey: 'k', label: 'host', startRequest: const {}, url: s.url);
      stt.start();
      await waitFor(() => stt.connected);
      await fill(stt);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final sentFirst = (got[0] ?? []).whereType<int>().fold<int>(0, (a, b) => a + b);
      expect(sentFirst, lessThan(30 * 3200), reason: 'phải còn âm thanh đang giữ');
      await s.sockets.first.close();
      await waitFor(() => s.connections >= 2 && (got[1] ?? []).any((x) => x is String && x.contains('finalize')),
          timeout: const Duration(seconds: 8));
      final second = got[1]!;
      final audio2 = second.whereType<int>().fold<int>(0, (a, b) => a + b);
      expect(audio2, greaterThan(0), reason: 'âm thanh còn giữ được gửi tiếp');
      expect(second.where((x) => x is String && x.contains('finalize')).length, 1);
      expect(second.last, isA<String>(), reason: 'chốt câu đi SAU âm thanh');
      await stt.stop();
      await s.close();
    });

    test('rớt lâu (Soniox không nối được > 5 giây) → bỏ âm thanh cũ và lệnh chốt câu cũ', () async {
      SonioxStream.staleHeldMs = 1500;
      addTearDown(() => SonioxStream.staleHeldMs = 5000);
      var blocking = false;
      final (s, got) = await server(reject: (_) => blocking);
      final stt = SonioxStream(apiKey: 'k', label: 'host', startRequest: const {}, url: s.url);
      stt.start();
      await waitFor(() => stt.connected);
      await fill(stt);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      blocking = true;
      await s.sockets.first.close();
      await waitFor(() => !stt.connected);
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      blocking = false;
      await waitFor(() => s.connections >= 2, timeout: const Duration(seconds: 12));
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final second = got[1] ?? [];
      expect(second.whereType<int>(), isEmpty, reason: 'âm thanh cũ không được gửi lên phiên mới');
      expect(second.where((x) => x is String && x.contains('finalize')), isEmpty);
      expect(stt.droppedMs, greaterThan(0));
      await stt.stop();
      await s.close();
    }, timeout: const Timeout(Duration(seconds: 40)));
  });
}
