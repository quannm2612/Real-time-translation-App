// BẢN 5.26 (đợt 3 theo đề xuất sửa lỗi ngày 09/12):
// 2.5 – hủy (abort) khi model đang trả lời dở → kết nối HTTP phải đóng ngay, không treo tới khi máy chủ đóng.
// Mục 3 – máy chủ từ chối kết nối thứ N+1 chưa xác thực; Wi-Fi đã lưu ở máy khách giữ dạng băm.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/link/protocol.dart';
import 'package:kovi_talk/link/tcp_link.dart';
import 'package:kovi_talk/link/wifi_key_hash.dart';
import 'package:kovi_talk/translation/model_translators.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:test/test.dart';
import 'package:translator_core/translator_core.dart' show TranslationError;

class LocalClaude extends AnthropicTranslator {
  final Uri url;
  LocalClaude(this.url) : super('k', 'm');
  @override
  Uri get endpoint => url;
  @override
  String get displayName => 'thử';
}

PairingInfo pairing(String pass) => PairingInfo(
      ssid: 'Galaxy S202',
      passphrase: pass,
      security: 'wpa2',
      hostIp: '127.0.0.1',
      port: 1,
      secret: '0123456789abcdef',
      code: 'ABCDEF',
      mode: 'tether',
    );

void main() {
  group('2.5 hủy khi đang nhận bản dịch', () {
    test('abort sau chữ đầu tiên → máy chủ thấy kết nối đóng trong vòng 1 giây', () async {
      // Máy chủ "treo": gửi một mẩu chữ rồi im lặng, không bao giờ đóng
      final ss = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final closed = Completer<void>();
      final sw = Stopwatch();
      var closedAtMs = -1;
      void markClosed() {
        if (closed.isCompleted) return;
        closedAtMs = sw.elapsedMilliseconds;
        closed.complete();
      }

      final sockets = <Socket>[];
      ss.listen((s) {
        sockets.add(s);
        var sent = false;
        s.listen((_) {
          if (sent) return;
          sent = true;
          final data = jsonEncode({
            'type': 'content_block_delta',
            'delta': {'type': 'text_delta', 'text': '<dich>Xin'},
          });
          s.add(utf8.encode('HTTP/1.1 200 OK\r\n'
              'Content-Type: text/event-stream; charset=utf-8\r\n'
              'Connection: close\r\n\r\n'
              'event: content_block_delta\ndata: $data\n\n'));
        }, onDone: markClosed, onError: (Object _) => markClosed());
      });
      final call = LocalClaude(Uri.parse('http://127.0.0.1:${ss.port}/v1/messages')).start('xin chào');
      unawaited(call.result.then((_) {}, onError: (Object _) {}));
      await call.firstToken.timeout(const Duration(seconds: 5));
      sw.start();
      call.abort();
      await closed.future.timeout(const Duration(seconds: 5), onTimeout: () {});
      final ms = closedAtMs;
      for (final s in sockets) {
        s.destroy();
      }
      await ss.close();
      expect(ms, greaterThanOrEqualTo(0), reason: 'kết nối HTTP vẫn mở 5 giây sau khi hủy');
      expect(ms, lessThan(1000));
      await expectLater(call.result, throwsA(isA<Object>()));
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('sự kiện SSE error sau HTTP 200 → trả đúng TranslationError (giữ cờ fatal), không thoát thành lỗi Zone',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        req.response.statusCode = 200;
        req.response.headers.set('Content-Type', 'text/event-stream; charset=utf-8');
        final err = jsonEncode({
          'type': 'error',
          'error': {'type': 'authentication_error', 'message': 'invalid x-api-key'},
        });
        req.response.write('event: error\ndata: $err\n\n');
        await req.response.close();
      });
      final uncaught = <Object>[];
      Object? caught;
      await runZonedGuarded(() async {
        final t = LocalClaude(Uri.parse('http://127.0.0.1:${server.port}/v1/messages'));
        try {
          await t.start('xin chào').result.timeout(const Duration(seconds: 5));
        } catch (e) {
          caught = e;
        } finally {
          t.close();
        }
      }, (e, _) => uncaught.add(e));
      await server.close(force: true);
      expect(uncaught, isEmpty, reason: 'ngoại lệ trong onData không được thoát thành lỗi chưa bắt');
      expect(caught, isA<TranslationError>());
      expect((caught as TranslationError).fatal, isTrue);
      expect((caught as TranslationError).message, contains('invalid x-api-key'));
    }, timeout: const Timeout(Duration(seconds: 15)));
  });

  group('mục 3 – giới hạn kết nối chưa xác thực', () {
    test('quá 2 kết nối chưa xác thực → đóng kết nối chờ cũ nhất, máy khách thật vẫn vào được ngay', () async {
      final old = TcpHostLink.maxPendingAuth;
      TcpHostLink.maxPendingAuth = 2;
      final host = TcpHostLink(secret: '0123456789abcdef', authTimeout: const Duration(seconds: 10));
      try {
        await host.start(address: InternetAddress.loopbackIPv4);
        final done = <Completer<void>>[];
        final socks = <Socket>[];
        for (var i = 0; i < 3; i++) {
          final s = await Socket.connect(InternetAddress.loopbackIPv4, host.port);
          final c = Completer<void>();
          done.add(c);
          s.listen((_) {}, onDone: () => c.isCompleted ? null : c.complete(), onError: (Object _) {});
          socks.add(s);
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        await done[0].future.timeout(const Duration(seconds: 3));
        expect(host.evictedPending, 1);
        expect(done[1].isCompleted, false);
        expect(done[2].isCompleted, false);
        // Máy khách thật nối tới khi hàng chờ đang đầy → vẫn xác thực được
        final guest = TcpGuestLink(
            secret: '0123456789abcdef', port: host.port, candidates: ['127.0.0.1'], networkReady: true);
        guest.start();
        final deadline = DateTime.now().add(const Duration(seconds: 3));
        while (!host.connected && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(host.connected, true);
        await guest.close();
        for (final s in socks) {
          s.destroy();
        }
      } finally {
        TcpHostLink.maxPendingAuth = old;
        await host.close();
      }
    });
  });

  group('mục 3 – Wi-Fi đã lưu ở máy khách', () {
    setUp(() => SharedPreferences.store.clear());

    test('SHA-256 đúng chuẩn (chuỗi rỗng, "abc", chuỗi 2 khối)', () {
      expect(sha256Hex(''), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
      expect(sha256Hex('abc'), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
      expect(sha256Hex('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq'),
          '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1');
    });

    test('chuỗi lưu không chứa mật khẩu; đổi mật khẩu thì khác', () {
      final k = LinkSession.savedWifiKey(pairing('matkhau123'));
      expect(k, startsWith('sha256:'));
      expect(k.contains('matkhau123'), false);
      expect(k.contains('Galaxy'), false);
      expect(LinkSession.savedWifiKey(pairing('matkhau999')), isNot(k));
    });

    test('bản cũ lưu chữ thường → vẫn coi là đã lưu, đổi sang bản băm', () async {
      final prefs = await SharedPreferences.getInstance();
      SharedPreferences.store['savedTetherWifi'] = 'Galaxy S202\nmatkhau123\nwpa2';
      expect(await LinkSession.wifiAlreadySaved(prefs, pairing('matkhau123')), true);
      expect(SharedPreferences.store['savedTetherWifi'], LinkSession.savedWifiKey(pairing('matkhau123')));
    });

    test('bản cũ chữ thường của mạng khác → chưa lưu, xóa mật khẩu cũ', () async {
      final prefs = await SharedPreferences.getInstance();
      SharedPreferences.store['savedTetherWifi'] = 'Galaxy S202\nmatkhaucu\nwpa2';
      expect(await LinkSession.wifiAlreadySaved(prefs, pairing('matkhau123')), false);
      expect(SharedPreferences.store.containsKey('savedTetherWifi'), false);
    });
  });
}
