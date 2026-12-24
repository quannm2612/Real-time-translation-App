// Bộ đồ nghề "phá app" dùng chung: test trên máy tính (chaos_test.dart) và test trên máy Android ảo
// (tool/emulator_crash_test). Không phụ thuộc package:test.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:kovi_talk/link/protocol.dart';
import 'package:kovi_talk/link/tcp_link.dart';
import 'package:kovi_talk/stt/stt_source.dart';
import 'package:kovi_talk/translation/model_translators.dart';
import 'package:translator_core/translator_core.dart';

Future<void> waitFor(bool Function() condition, {Duration timeout = const Duration(seconds: 8)}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) throw TimeoutException('Hết thời gian chờ');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

int nowMs() => DateTime.now().millisecondsSinceEpoch;

// ============================================================================ "máy kia" điều khiển bằng tay

/// Kết nối TCP thô tới máy chủ (đóng vai máy khách hư).
class RawPeer {
  final Socket socket;
  final FrameDecoder _dec = FrameDecoder();
  final List<Packet> received = [];
  bool closed = false;
  bool authed = false;
  bool autoPong = true;
  Packet? _authOk;

  RawPeer._(this.socket) {
    socket.listen(
      (data) {
        try {
          for (final f in _dec.add(data)) {
            final p = Packet.decode(f);
            if (p == null) continue;
            if (p.type == PacketType.authOk) _authOk = p;
            received.add(p);
            if (autoPong && p.type == PacketType.ping) send(Packet(PacketType.pong, p.seq, p.timeMs, Uint8List(0)));
          }
        } catch (_) {}
      },
      onError: (Object _) => closed = true,
      onDone: () => closed = true,
      cancelOnError: true,
    );
    unawaited(socket.done.then((_) {}, onError: (Object _) {}));
  }

  static Future<RawPeer> connect(int port) async => RawPeer._(await Socket.connect(InternetAddress.loopbackIPv4, port));

  void raw(List<int> bytes) {
    if (closed) return;
    try {
      socket.add(bytes);
    } catch (_) {
      closed = true;
    }
  }

  void frame(List<int> payload) => raw(encodeFrame(Uint8List.fromList(payload)));
  void send(Packet p) => frame(p.encode());
  void sendJson(PacketType t, Object? body) => frame(rawPacket(t.code, utf8.encode(jsonEncode(body))));

  /// Bắt tay hai chiều như máy khách thật (5.33). true = máy chủ chứng minh đúng khóa và không đóng kết nối sau khi
  /// nhận bằng chứng của mình.
  Future<bool> auth(String secret) async {
    final guestNonce = LinkAuth.nonce();
    send(Packet(PacketType.auth, 0, nowMs(), LinkAuth.body({'v': 2, 'n': guestNonce})));
    try {
      await waitFor(() => _authOk != null || closed, timeout: const Duration(seconds: 4));
    } catch (_) {}
    final ok = _authOk;
    if (ok == null || closed) return false;
    final m = LinkAuth.parse(ok.body);
    final hostNonce = m?['n'];
    if (hostNonce is! String || m?['p'] != LinkAuth.hostProof(secret, guestNonce, hostNonce)) return false;
    send(Packet(PacketType.authProof, 0, nowMs(), LinkAuth.body({'p': LinkAuth.guestProof(secret, guestNonce, hostNonce)})));
    await Future<void>.delayed(const Duration(milliseconds: 150));
    authed = !closed;
    return authed;
  }

  Future<void> close() async {
    closed = true;
    socket.destroy();
  }
}

/// Máy chủ thô (đóng vai máy chủ hư) cho máy khách thật nối vào.
class RawServer {
  final ServerSocket server;
  final List<RawPeer> peers = [];

  /// Gọi mỗi khi có máy khách nối vào; trả về true = trả lời authOk.
  bool Function(int index) acceptAuth = (_) => true;

  /// Khóa ghép đôi máy chủ giả dùng để chứng minh với máy khách (các test đều dùng khóa này).
  String secret = '0123456789abcdef';

  RawServer._(this.server) {
    server.listen((s) {
      final p = RawPeer._(s)..autoPong = true;
      final index = peers.length;
      peers.add(p);
      // Đợi gói auth rồi trả lời (hoặc không)
      Timer.periodic(const Duration(milliseconds: 10), (t) {
        if (p.closed) {
          t.cancel();
          return;
        }
        final auth = p.received.where((x) => x.type == PacketType.auth).firstOrNull;
        if (auth != null) {
          t.cancel();
          if (acceptAuth(index)) {
            final guestNonce = '${LinkAuth.parse(auth.body)?['n']}';
            final hostNonce = LinkAuth.nonce();
            p.send(Packet(PacketType.authOk, 0, nowMs(),
                LinkAuth.body({'v': 2, 'n': hostNonce, 'p': LinkAuth.hostProof(secret, guestNonce, hostNonce)})));
            // Như máy chủ thật: chỉ chào sau khi máy khách đã chứng minh khóa
            Timer.periodic(const Duration(milliseconds: 5), (h) {
              if (!p.closed && !p.received.any((x) => x.type == PacketType.authProof)) return;
              h.cancel();
              if (!p.closed) p.send(Packet.hello('host', nowMs()));
            });
          }
        }
      });
    });
  }

  static Future<RawServer> start() async => RawServer._(await ServerSocket.bind(InternetAddress.loopbackIPv4, 0));

  int get port => server.port;

  Future<void> close() async {
    for (final p in peers) {
      await p.close();
    }
    await server.close();
  }
}

/// Gói tự đóng tay (đầu gói tùy ý: phiên bản, loại gói lạ...).
Uint8List rawPacket(int type, List<int> body, {int version = 1, int seq = 0, int? time}) {
  final out = Uint8List(headerBytes + body.length);
  final h = ByteData.sublistView(out, 0, headerBytes);
  h.setUint8(0, version);
  h.setUint8(1, type);
  h.setUint32(2, seq & 0xFFFFFFFF);
  h.setInt64(6, time ?? nowMs());
  out.setRange(headerBytes, out.length, body);
  return out;
}

// ============================================================================ dữ liệu "bẩn"

final List<String> nastyTexts = [
  '',
  ' ',
  'Xin chào',
  '안녕하세요',
  'hello',
  '1.000.000 won, 3,5% và 12시 30분',
  '😀👍🏽🇻🇳',
  '\u0000',
  '\uD800', // nửa ký tự (surrogate lẻ)
  '‮đảo chiều',
  'مرحبا بالعالم',
  '<end>',
  '<fin>',
  '\n\t\r',
  'a' * 5000,
  '0' * 300,
  '한' * 2000,
];

final List<List<int>> badJsonBodies = [
  [],
  [0xff, 0xfe, 0xfd],
  utf8.encode('null'),
  utf8.encode('[]'),
  utf8.encode('123'),
  utf8.encode('"x"'),
  utf8.encode('{}'),
  utf8.encode('{'),
  utf8.encode('${'[' * 20000}${']' * 20000}'),
  utf8.encode('{"a":${'[' * 20000}'),
  utf8.encode(jsonEncode({'ptt': 'yes', 'pressed': [1], 'speaker': 5, 'text': {'a': 1}, 'key': null, 'role': 7})),
  utf8.encode(jsonEncode({'ptt': true, 'pressed': true, 'speaker': null, 'text': 12, 'key': 12})),
  utf8.encode(jsonEncode({'text': 'x' * 1000000, 'key': 'k' * 10000})),
  utf8.encode(jsonEncode({'text': '\u0000\uD800😀‮', 'speaker': '\u0000', 'key': ''})),
];

List<Map<String, Object?>> badCaptions(int i) => [
      {},
      {'id': null},
      {'id': i, 'order': 'x'},
      {'id': 'a$i', 'order': 1e308},
      {'id': 'b$i', 'final': 'true', 'tgt_lang': 5},
      {'id': 'c$i', 'flags': 'abc'},
      {'id': 'd$i', 'flags': [null, 1, {}]},
      {'id': 'e$i', 'src_hl': [[1]], 'tgt_hl': [[1, 'a']]},
      {'id': 'f$i', 'src_hl': 'x', 'tgt_hl': [null]},
      {'id': 'g$i', 'src': 5, 'tr': []},
      {'id': 'h$i', 'speaker': 'host', 'final': true, 'tgt_lang': 'ko', 'src': 'a', 'tr': 'b' * 200000, 'speech_age_ms': -5},
      {'id': 'i$i', 'speaker': 'host', 'final': true, 'tgt_lang': 'ko', 'src': '\uD800', 'tr': '\u0000😀', 'speech_age_ms': 'x'},
      {'id': 'j$i', 'order': -9223372036854775807, 'speech_end_ms': 9e18, 'translated_ms': -1, 'first_token_ms': 'z'},
      {'id': 'k$i', 'speaker': 'host', 'final': true, 'tgt_lang': 'ko', 'src': 'xin chào', 'tr': '안녕', 'age_ms': 1e300},
      {'id': 'l$i', 'speaker': 'host', 'final': true, 'tgt_lang': 'ko', 'src': 'ok', 'tr': '좋아요', 'flags': ['translation_error']},
    ];

// ============================================================================ Soniox / model dịch "phá phách"

class ChaosStt implements SttSource {
  final Random rnd;
  final StreamController<SttToken> _tokens = StreamController<SttToken>.broadcast();
  final StreamController<String> _status = StreamController<String>.broadcast();
  Timer? _timer;
  bool _stopped = false;
  bool _fatalSent = false;

  ChaosStt(this.rnd);

  @override
  Stream<SttToken> get tokens => _tokens.stream;
  @override
  Stream<String> get status => _status.stream;

  String _text() => nastyTexts[rnd.nextInt(nastyTexts.length)];
  String? _lang() => const ['vi', 'ko', 'en', 'ja', null, ''][rnd.nextInt(6)];

  @override
  void start() {
    _status.add('connected');
    _timer = Timer.periodic(const Duration(milliseconds: 7), (_) => _emit());
  }

  void _emit() {
    if (_stopped) return;
    final r = rnd.nextInt(100);
    if (r < 45) {
      _tokens.add(SttToken(text: _text(), isFinal: true, language: _lang(), startMs: rnd.nextInt(100000) - 50000));
    } else if (r < 70) {
      _tokens.add(SttToken(text: _text(), isFinal: false, language: _lang()));
    } else if (r < 90) {
      _tokens.add(const SttToken(text: '', isFinal: true, isEndpoint: true));
    } else if (r < 97) {
      _status.add(const ['reconnecting', 'connected', 'error: mất mạng giả', 'connecting'][rnd.nextInt(4)]);
    } else if (!_fatalSent && rnd.nextInt(20) == 0) {
      _fatalSent = true;
      _status.add('fatal: lỗi nặng giả');
    }
  }

  @override
  void sendAudio(Uint8List pcm) {}

  @override
  void finalize() {
    if (!_stopped) _tokens.add(const SttToken(text: '', isFinal: true, isEndpoint: true));
  }

  @override
  Future<void> stop() async {
    _stopped = true;
    _timer?.cancel();
  }
}

class ChaosTranslator implements ModelTranslator {
  final Random rnd;
  @override
  final String model;
  ChaosTranslator(this.rnd, this.model);

  @override
  String get provider => 'anthropic';
  @override
  String get displayName => 'Chaos · $model';

  @override
  TranslationCall start(String userMessage, {void Function(String text)? onPartial}) {
    final first = Completer<void>();
    final done = Completer<TranslationOutput>();
    var aborted = false;
    final mode = rnd.nextInt(100);
    void fail(TranslationError e) {
      if (!first.isCompleted) first.completeError(e);
      if (!done.isCompleted) done.completeError(e);
    }

    Future<void>.delayed(Duration(milliseconds: rnd.nextInt(40)), () {
      if (aborted) return;
      if (mode < 55) {
        final text = nastyTexts[rnd.nextInt(nastyTexts.length)];
        first.complete();
        onPartial?.call(text.substring(0, text.length ~/ 2));
        onPartial?.call(text);
        done.complete(TranslationOutput(text: text, latencyMs: 1, truncated: rnd.nextInt(10) == 0));
      } else if (mode < 75) {
        fail(TranslationError('mất mạng giả'));
      } else if (mode < 78) {
        fail(TranslationError('sai key giả', fatal: true));
      } else if (mode < 90) {
        // Không bao giờ có chữ đầu tiên (treo) – chỉ hết khi bị hủy
      } else {
        first.complete();
        onPartial?.call('nửa chừng');
        fail(TranslationError('đứt giữa chừng'));
      }
    });
    unawaited(first.future.catchError((Object _) {}));
    unawaited(done.future.then((_) {}, onError: (Object _) {}));
    return TranslationCall(first.future, done.future, () {
      aborted = true;
      fail(TranslationError('Đã hủy'));
    });
  }

  @override
  Future<List<ModelInfo>> listModels() async => const [];
  @override
  void close() {}
}

