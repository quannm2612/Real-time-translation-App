// Soniox khi mạng di động của máy chủ chập chờn: kết nối "chết lặng", báo lỗi, dừng giữa lúc đang nối,
// tin nhắn hỏng; và câu đang nói dở khi Soniox rớt. Dùng máy chủ WebSocket giả trên chính máy (127.0.0.1).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kovi_talk/pipeline/speaker_stream.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:kovi_talk/stt/stt_source.dart';
import 'package:translator_core/translator_core.dart';

Future<void> waitFor(bool Function() condition, {Duration timeout = const Duration(seconds: 6)}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) throw TimeoutException('Hết thời gian chờ');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// Máy chủ Soniox giả. [onSocket] quyết định cách cư xử của từng kết nối.
class FakeSoniox {
  late final HttpServer _server;
  int connections = 0;
  int openNow = 0;
  final List<WebSocket> sockets = [];
  Duration upgradeDelay = Duration.zero;

  /// Số lần app thử nối (kể cả lần bị từ chối)
  int attempts = 0;

  /// Trả về true → từ chối lần nối này (HTTP 503, giống mạng mới chưa dùng được / máy chủ quá tải)
  bool Function(int attempt)? rejectUpgrade;

  /// Gọi khi có kết nối mới (gửi gì cho app thì gửi ở đây)
  void Function(WebSocket ws, int index)? onSocket;

  /// Gọi khi nhận được tin nhắn từ app
  void Function(WebSocket ws, int index, Object? message)? onMessage;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((req) async {
      await Future<void>.delayed(upgradeDelay);
      final attempt = attempts++;
      if (rejectUpgrade?.call(attempt) ?? false) {
        req.response.statusCode = 503;
        await req.response.close();
        return;
      }
      final WebSocket ws;
      try {
        ws = await WebSocketTransformer.upgrade(req);
      } catch (_) {
        // App đóng kết nối đúng lúc đang bắt tay (đổi phiên Soniox): máy chủ thật chỉ thấy một kết nối bị ngắt
        return;
      }
      final index = connections++;
      openNow++;
      sockets.add(ws);
      ws.listen((m) => onMessage?.call(ws, index, m), onDone: () => openNow--, onError: (_) {});
      onSocket?.call(ws, index);
    });
  }

  int get port => _server.port;
  String get url => 'ws://127.0.0.1:$port';

  Future<void> close() async {
    for (final ws in List.of(sockets)) {
      await ws.close();
    }
    await _server.close(force: true);
  }
}

/// Proxy TCP đứng giữa app và máy chủ giả, có thể "nuốt" dữ liệu mà không đóng kết nối
/// (giống mạng di động rớt mà điện thoại không biết – kết nối nửa sống nửa chết).
class BlackholeProxy {
  final int targetPort;
  late final ServerSocket _server;
  bool blackhole = false;
  final List<Socket> _sockets = [];

  BlackholeProxy(this.targetPort);

  Future<void> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((client) async {
      final upstream = await Socket.connect(InternetAddress.loopbackIPv4, targetPort);
      _sockets
        ..add(client)
        ..add(upstream);
      // Kết nối mở ra khi đang "nuốt" thì cũng nuốt; kết nối mới sau khi hết "nuốt" thì chạy bình thường
      final dead = blackhole;
      client.listen((d) {
        if (!dead && !blackhole) upstream.add(d);
      }, onError: (_) {}, onDone: () => upstream.destroy());
      upstream.listen((d) {
        if (!dead && !blackhole) client.add(d);
      }, onError: (_) {}, onDone: () => client.destroy());
    });
  }

  int get port => _server.port;

  Future<void> close() async {
    for (final s in _sockets) {
      s.destroy();
    }
    await _server.close();
  }
}

Map<String, Object?> tokenMsg(String text, {bool isFinal = true, String lang = 'vi'}) => {
      'tokens': [
        {'text': text, 'is_final': isFinal, 'language': lang, 'start_ms': 0, 'end_ms': 100},
      ],
    };

void main() {
  test('bấm nói một câu ngắn rồi buông khi Soniox CHƯA nối xong: âm thanh được gửi bù, rồi mới tới lệnh chốt câu', () async {
    final server = FakeSoniox()..upgradeDelay = const Duration(milliseconds: 400);
    final got = <String>[];
    server.onMessage = (ws, index, m) => got.add(m is String ? m : 'audio');
    await server.start();
    final stt = SonioxStream(apiKey: 'k', label: 'host', startRequest: const {'model': 'x'}, url: server.url)..start();
    stt
      ..sendAudio(Uint8List(3200))
      ..sendAudio(Uint8List(3200))
      ..finalize();
    await waitFor(() => got.any((m) => m.contains('finalize')));
    expect(got.skip(1).take(3), ['audio', 'audio', contains('finalize')]);
    expect(got.where((m) => m.contains('finalize')).length, 1);
    await stt.stop();
    await server.close();
  });

  group('Soniox chập chờn', () {
    test('mạng chết lặng (không lỗi, không đóng) → tự phát hiện bằng ping và nối lại', () async {
      final server = FakeSoniox();
      await server.start();
      final proxy = BlackholeProxy(server.port);
      await proxy.start();
      final stt = SonioxStream(
        apiKey: 'k',
        label: 'host',
        startRequest: const {},
        url: 'ws://127.0.0.1:${proxy.port}',
        pingEvery: const Duration(milliseconds: 300),
      );
      final statuses = <String>[];
      stt.status.listen(statuses.add);
      stt.start();
      await waitFor(() => stt.connected);
      // Mạng chết lặng
      proxy.blackhole = true;
      await waitFor(() => statuses.any((s) => s.startsWith('reconnecting')), timeout: const Duration(seconds: 5));
      // Mạng có lại → nối lại được
      // (lần thử nối trong lúc mạng chết treo tới hết thời gian chờ 8 giây, rồi thử lại)
      proxy.blackhole = false;
      await waitFor(() => stt.connected && server.connections >= 2, timeout: const Duration(seconds: 15));
      await stt.stop();
      await proxy.close();
      await server.close();
    });

    test('lỗi 401 (sai API key) → dừng hẳn, không nối lại liên tục', () async {
      final server = FakeSoniox()
        ..onSocket = (ws, i) {
          ws.add(jsonEncode({'error_code': 401, 'error_type': 'unauthenticated', 'error_message': 'bad key'}));
          ws.close();
        };
      await server.start();
      final stt = SonioxStream(apiKey: 'k', label: 'host', startRequest: const {}, url: server.url);
      final statuses = <String>[];
      stt.status.listen(statuses.add);
      stt.start();
      await waitFor(() => statuses.any((s) => s.startsWith('fatal:')));
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(server.connections, 1);
      await stt.stop();
      await server.close();
    });

    test('lỗi tạm thời (máy chủ đóng phiên) → tự nối lại, âm thanh lúc mất kết nối được giữ và gửi bù', () async {
      final received = <int>[];
      final server = FakeSoniox()
        ..onMessage = (ws, i, m) {
          if (m is List<int>) received.add(i);
        }
        ..onSocket = (ws, i) {
          if (i == 0) Future<void>.delayed(const Duration(milliseconds: 200), ws.close);
        };
      await server.start();
      final stt = SonioxStream(apiKey: 'k', label: 'host', startRequest: const {}, url: server.url);
      stt.start();
      await waitFor(() => stt.connected);
      await waitFor(() => !stt.connected);
      // Đang mất kết nối: âm thanh vào hàng chờ (tối đa ~3 giây)
      for (var k = 0; k < 5; k++) {
        stt.sendAudio(Uint8List(3200));
      }
      await waitFor(() => server.connections >= 2 && received.where((i) => i == 1).length >= 5,
          timeout: const Duration(seconds: 8));
      await stt.stop();
      await server.close();
    });

    test('bấm dừng trong lúc đang nối → không để phiên Soniox mở (tốn tiền)', () async {
      final server = FakeSoniox()..upgradeDelay = const Duration(milliseconds: 400);
      await server.start();
      final stt = SonioxStream(apiKey: 'k', label: 'host', startRequest: const {}, url: server.url);
      stt.start();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await stt.stop();
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(server.openNow, 0);
      await server.close();
    });

    test('tin nhắn hỏng không làm đứt phiên', () async {
      final server = FakeSoniox()
        ..onSocket = (ws, i) {
          ws.add('{hỏng');
          ws.add(jsonEncode(tokenMsg('xin chào')));
        };
      await server.start();
      final stt = SonioxStream(apiKey: 'k', label: 'host', startRequest: const {}, url: server.url);
      final tokens = <SttToken>[];
      stt.tokens.listen(tokens.add);
      stt.start();
      await waitFor(() => tokens.isNotEmpty);
      expect(tokens.first.text, 'xin chào');
      expect(server.connections, 1);
      await stt.stop();
      await server.close();
    });
  });

  group('Câu đang nói dở khi Soniox rớt', () {
    test('phần đã chốt được đem đi dịch ngay, chữ tạm bị xóa', () async {
      final stt = _StatusStt();
      final sentences = <CompletedSentence>[];
      var live = '';
      final stream = SpeakerStream(
        speaker: 'host',
        ownLanguage: 'vi',
        stt: stt,
        onSentence: sentences.add,
        onLive: (t) => live = t,
        onStatus: (_) {},
      );
      stream.start();
      stt.setStatus('connected');
      stt.token(const SttToken(text: 'Tôi muốn', isFinal: true, language: 'vi'));
      stt.token(const SttToken(text: ' đặt bàn', isFinal: true, language: 'vi'));
      stt.token(const SttToken(text: ' cho hai', isFinal: false, language: 'vi'));
      await Future<void>.delayed(Duration.zero);
      expect(live, contains('cho hai'));
      stt.setStatus('reconnecting: mất mạng');
      await Future<void>.delayed(Duration.zero);
      expect(sentences.length, 1);
      expect(sentences.first.text, contains('đặt bàn'));
      expect(live, isEmpty);
      await stream.stop();
    });
  });
}

class _StatusStt implements SttSource {
  final StreamController<SttToken> _tokens = StreamController<SttToken>.broadcast(sync: true);
  final StreamController<String> _status = StreamController<String>.broadcast(sync: true);

  @override
  Stream<SttToken> get tokens => _tokens.stream;
  @override
  Stream<String> get status => _status.stream;
  @override
  void start() {}
  @override
  void sendAudio(Uint8List pcm) {}
  @override
  void finalize() {}
  @override
  Future<void> stop() async {}

  void token(SttToken t) => _tokens.add(t);
  void setStatus(String s) => _status.add(s);
}
