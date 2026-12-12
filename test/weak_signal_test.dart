// SÓNG DI ĐỘNG YẾU (xuống hầm, thang máy, tầng hầm gửi xe…): mạng gửi lên chậm hơn lượng âm thanh app gửi
// (2 micro × 256 kbps). Bản cũ: âm thanh dồn lại, chữ trễ dần, cứ ~10 giây kết nối bị coi là chết và đóng (mất vài
// giây tiếng nói), không báo gì. Giờ: đo độ trễ thật (total_audio_proc_ms của Soniox), quá 3 giây thì chuyển sang
// âm thanh nén 8 kHz mu-law (nhẹ hơn 4 lần) mà không ngắt, sau một lúc thử lại chất lượng thường.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:kovi_talk/stt/soniox.dart';
import 'package:flutter_test/flutter_test.dart';

import 'soniox_resilience_test.dart' show FakeSoniox;

/// Proxy giới hạn băng thông chiều gửi lên (app → máy chủ), thêm độ trễ cố định hai chiều.
class ThrottleProxy {
  final int targetPort;

  /// Băng thông gửi lên CHUNG cho mọi kết nối (như một điện thoại: hai micro dùng chung một đường 4G)
  int upBytesPerSec;
  Duration delay;
  late final ServerSocket _server;
  final List<Socket> _sockets = [];
  final List<_Flow> _flows = [];
  Timer? _ticker;
  int _rr = 0;
  ThrottleProxy(this.targetPort, {required this.upBytesPerSec, this.delay = Duration.zero});

  /// Chuyển sau [delay], giữ đúng thứ tự với gói trước cùng chiều (mạng thật không đảo thứ tự byte trong một kết nối,
  /// kể cả khi độ trễ vừa đổi). Trả về lúc tới của gói này.
  int _ordered(int last, void Function() f) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final at = max(now + delay.inMilliseconds, last);
    if (at <= now) {
      f();
    } else {
      Timer(Duration(milliseconds: at - now), f);
    }
    return at;
  }

  Future<void> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    const tick = Duration(milliseconds: 50);
    // Mỗi 50 ms chia băng thông lần lượt cho các kết nối đang có dữ liệu chờ
    _ticker = Timer.periodic(tick, (_) {
      _flows.removeWhere((f) => f.closed && f.queue.isEmpty);
      if (_flows.isEmpty) return;
      var budget = (upBytesPerSec * tick.inMilliseconds / 1000).round();
      for (var k = 0; k < _flows.length && budget > 0; k++) {
        final f = _flows[(_rr + k) % _flows.length];
        if (f.queue.isEmpty) continue;
        final n = min(budget, f.queue.length);
        final part = Uint8List.fromList(f.queue.sublist(0, n));
        f.queue.removeRange(0, n);
        budget -= n;
        f.upAt = _ordered(f.upAt, () {
          try {
            f.up.add(part);
          } catch (_) {}
        });
        if (f.sub.isPaused && f.queue.length < 32 * 1024) f.sub.resume();
        if (f.closed && f.queue.isEmpty) f.upAt = _ordered(f.upAt, f.up.destroy);
      }
      _rr++;
    });
    _server.listen((client) async {
      final Socket up;
      try {
        up = await Socket.connect(InternetAddress.loopbackIPv4, targetPort);
      } catch (_) {
        client.destroy();
        return;
      }
      _sockets
        ..add(client)
        ..add(up);
      unawaited(client.done.catchError((Object _) {}));
      unawaited(up.done.catchError((Object _) {}));
      final f = _Flow(up);
      _flows.add(f);
      f.sub = client.listen((d) {
        f.queue.addAll(d);
        if (f.queue.length > 64 * 1024) f.sub.pause(); // nghẽn thật: dữ liệu dồn lại phía điện thoại
      }, onDone: () => f.closed = true, onError: (_) => f.closed = true);
      up.listen(
          (d) => f.downAt = _ordered(f.downAt, () {
                try {
                  client.add(d);
                } catch (_) {}
              }),
          onError: (_) {},
          // Đóng SAU khi các gói còn đang trên đường đã tới
          onDone: () => f.downAt = _ordered(f.downAt + 50, client.destroy));
    });
  }

  int get port => _server.port;

  Future<void> close() async {
    _ticker?.cancel();
    for (final s in _sockets) {
      s.destroy();
    }
    await _server.close();
  }
}

class _Flow {
  final Socket up;
  final List<int> queue = [];
  int upAt = 0;
  int downAt = 0;
  late StreamSubscription<Uint8List> sub;
  bool closed = false;
  _Flow(this.up);
}

/// Soniox giả giống thật ở chỗ cần: mỗi gói âm thanh trả tin nhắn có total_audio_proc_ms (tính theo định dạng
/// trong gói cấu hình), kèm số thứ tự gói để đo độ trễ. Từ chối âm thanh nén nếu [rejectMulaw].
class ProcSoniox {
  final FakeSoniox server = FakeSoniox();
  final Map<int, Map<String, dynamic>> configs = {};
  final Map<int, int> bytes = {};
  bool rejectMulaw = false;

  /// Không gửi total_audio_proc_ms (phòng khi Soniox thật không gửi)
  bool noProc = false;

  /// Thứ tự tin nhắn nhận được theo phiên: 'a' = gói âm thanh, còn lại = khung văn bản
  final Map<int, List<String>> order = {};

  /// Từ chối âm thanh nén bằng cách đóng thẳng kết nối, không gửi lời báo lỗi
  bool silentReject = false;

  Future<void> start() async {
    server.onMessage = (ws, i, m) {
      (order[i] ??= []).add(m is List<int> ? 'a' : '$m');
      if (m is String && m.isNotEmpty) {
        final c = jsonDecode(m);
        if (c is Map<String, dynamic> && c.containsKey('audio_format')) {
          configs[i] = c;
          if (rejectMulaw && c['audio_format'] == 'mulaw') {
            if (!silentReject) {
              _send(ws, {'error_code': 400, 'error_type': 'invalid_request', 'error_message': 'bad audio_format'});
            }
            ws.close();
          }
        }
        return;
      }
      if (m is! List<int>) return;
      final c = configs[i] ?? const {};
      final mulaw = c['audio_format'] == 'mulaw';
      final b = bytes[i] = (bytes[i] ?? 0) + m.length;
      final procMs = mulaw ? b ~/ 8 : b ~/ 32;
      _send(ws, {
        if (noProc) 'tokens': [{'text': 'x', 'is_final': true, 'language': 'vi'}],
        if (!noProc) 'tokens': [
          {'text': 't$procMs ', 'is_final': true, 'language': 'vi', 'start_ms': 0, 'end_ms': 100},
        ],
        if (!noProc) 'total_audio_proc_ms': procMs,
      });
    };
    await server.start();
  }

  static void _send(WebSocket ws, Object msg) {
    try {
      ws.add(jsonEncode(msg));
    } catch (_) {}
  }

  bool isLow(int session) => configs[session]?['audio_format'] == 'mulaw';
}

void main() {
  group('mu-law', () {
    test('mã hóa đúng chuẩn G.711 ở các điểm mốc', () {
      expect(linearToMulaw(0), 0xFF);
      expect(linearToMulaw(32767), 0x80);
      expect(linearToMulaw(-32768), 0x00);
      expect(linearToMulaw(-1), 0x7F);
      // Đơn điệu: to hơn → mã nhỏ hơn (phía dương)
      var prev = 0x100;
      for (var x = 0; x <= 32767; x += 97) {
        final c = linearToMulaw(x);
        expect(c, lessThanOrEqualTo(prev));
        prev = c;
      }
    });

    test('16 kHz → 8 kHz: 100 ms âm thanh = 800 byte, liền mạch giữa các gói, giữ được tiếng 1 kHz', () {
      final d = MulawDownsampler();
      final out = BytesBuilder();
      for (var chunk = 0; chunk < 10; chunk++) {
        final pcm = Uint8List(3200);
        final bd = ByteData.sublistView(pcm);
        for (var i = 0; i < 1600; i++) {
          final t = (chunk * 1600 + i) / 16000;
          bd.setInt16(i * 2, (8000 * sin(2 * pi * 1000 * t)).round(), Endian.little);
        }
        final o = d.convert(pcm);
        expect(o.length, 800);
        out.add(o);
      }
      // Giải mã mu-law và đo: còn là sóng 1 kHz biên độ ~8000 (lọc chỉ làm yếu đi một chút)
      int decode(int u) {
        u = ~u & 0xFF;
        final sign = u & 0x80;
        final exp = (u >> 4) & 7;
        final man = u & 0x0F;
        final mag = (((man << 3) + 0x84) << exp) - 0x84;
        return sign != 0 ? -mag : mag;
      }

      final y = out.takeBytes().map(decode).toList();
      final peak = y.skip(100).map((v) => v.abs()).reduce(max);
      expect(peak, inInclusiveRange(5500, 9000));
    });

    test('lọc bỏ tiếng 7 kHz (trên mức 8 kHz giữ được) thay vì dội xuống thành tiếng rè', () {
      final d = MulawDownsampler();
      final pcm = Uint8List(32000);
      final bd = ByteData.sublistView(pcm);
      for (var i = 0; i < 16000; i++) {
        bd.setInt16(i * 2, (8000 * sin(2 * pi * 7000 * i / 16000)).round(), Endian.little);
      }
      final o = d.convert(pcm);
      // mã mu-law gần 0xFF / 0x7F = rất nhỏ
      final loud = o.skip(10).where((u) => (u & 0x7F) < 0x60).length;
      expect(loud, 0);
    });
  });

  group('sóng di động yếu', () {
    late ProcSoniox soniox;
    late ThrottleProxy proxy;
    late SonioxStream stt;
    Timer? mic;
    var micChunks = 0;
    final rnd = Random(7);

    Uint8List speech() {
      final pcm = Uint8List(3200);
      for (var k = 0; k < pcm.length; k++) {
        pcm[k] = rnd.nextInt(256); // không nén được (giống tiếng nói thật hơn số 0)
      }
      return pcm;
    }

    setUp(() async {
      soniox = ProcSoniox();
      await soniox.start();
      SonioxStream.normalRetryAfter = const Duration(minutes: 2);
    });

    tearDown(() async {
      mic?.cancel();
      await stt.stop();
      await proxy.close();
      await soniox.server.close();
      SonioxStream.normalRetryAfter = const Duration(minutes: 2);
    });

    void startStream(int upBytesPerSec) {
      stt = SonioxStream(
        apiKey: 'k',
        label: 'thử',
        startRequest: buildSonioxStartRequest(),
        url: 'ws://127.0.0.1:${proxy.port}',
      );
      stt.start();
      micChunks = 0;
      mic = Timer.periodic(const Duration(milliseconds: 100), (_) {
        micChunks++;
        stt.sendAudio(speech());
      });
    }

    test('mạng gửi lên 12 KB/s (cần 32 KB/s) → tự chuyển sang âm thanh nén không ngắt, hết trễ; sóng khỏe lại → '
        'thử lại chất lượng thường', () async {
      proxy = ThrottleProxy(soniox.server.port, upBytesPerSec: 12000, delay: const Duration(milliseconds: 150));
      await proxy.start();
      SonioxStream.normalRetryAfter = const Duration(seconds: 25);
      startStream(12000);
      await _waitFor(() => stt.lowBandwidth, const Duration(seconds: 15));
      final switchedAt = DateTime.now();
      final lowIdx = soniox.server.connections - 1;
      await _waitFor(() => soniox.isLow(lowIdx), const Duration(seconds: 5));
      // Chữ của phiên mới phải tới nhanh (không chờ phiên cũ – đang tắc – đóng xong).
      // Kiểm tra bytes[lowIdx] + hasLag để không bị qua oan do token sót của phiên cũ + lagMs khởi tạo bằng 0.
      final seen = <String>[];
      final sub = stt.tokens.listen((t) => seen.add(t.text));
      await _waitFor(
          () => (soniox.bytes[lowIdx] ?? 0) >= 800 && stt.hasLag && seen.isNotEmpty, const Duration(seconds: 15));
      await sub.cancel();
      // ignore: avoid_print
      print('chuyển sang âm thanh nén: chữ của phiên mới tới sau ${DateTime.now().difference(switchedAt).inMilliseconds} ms');
      // Ở chế độ nén, mạng theo kịp: độ trễ về dưới 1,5 giây và giữ dưới 2,5 giây, không bị đóng kết nối liên tục
      await _waitFor(() => stt.hasLag && stt.lagMs < 1500, const Duration(seconds: 20));
      final conns = soniox.server.connections;
      for (var i = 0; i < 4; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        expect(stt.lowBandwidth, isTrue);
        expect(stt.lagMs, lessThan(2500));
      }
      expect(soniox.server.connections, conns, reason: 'không được nối lại liên tục khi đã ở chế độ nén');
      // Sóng khỏe lại → sau normalRetryAfter thử lại âm thanh thường và giữ được
      proxy
        ..upBytesPerSec = 1000000
        ..delay = const Duration(milliseconds: 20);
      // (lowBandwidth = false cả lúc đang nối lại → chờ phiên mới nhất là phiên âm thanh thường)
      await _waitFor(
          () =>
              stt.connected &&
              !stt.lowBandwidth &&
              soniox.configs.containsKey(soniox.server.connections - 1) &&
              !soniox.isLow(soniox.server.connections - 1),
          const Duration(seconds: 30));
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(stt.connected && !stt.lowBandwidth, isTrue);
      expect(stt.lagMs, lessThan(1000));
    }, timeout: const Timeout(Duration(seconds: 90)));

    for (final silent in [false, true]) {
      final how = silent ? 'đóng thẳng, không báo lỗi' : 'báo lỗi 400';
      test('Soniox không nhận âm thanh nén ($how) → quay về âm thanh thường, nhận dạng KHÔNG dừng', () async {
        soniox
          ..rejectMulaw = true
          ..silentReject = silent;
        proxy = ThrottleProxy(soniox.server.port, upBytesPerSec: 12000, delay: const Duration(milliseconds: 150));
        await proxy.start();
        final statuses = <String>[];
        startStream(12000);
        stt.status.listen(statuses.add);
        final t0 = DateTime.now();
        await _waitFor(() => stt.lowBandwidthDisabled, const Duration(seconds: 30));
        // ignore: avoid_print
        print('bị từ chối âm thanh nén: biết sau ${DateTime.now().difference(t0).inMilliseconds} ms');
        proxy.upBytesPerSec = 1000000;
        await _waitFor(() => stt.connected && !stt.lowBandwidth && stt.lagMs < 1000, const Duration(seconds: 15));
        expect(statuses.any((s) => s.startsWith('fatal')), isFalse);
        // Không thử lại chế độ nén nữa
        final conns = soniox.server.connections;
        await Future<void>.delayed(const Duration(seconds: 3));
        expect(soniox.server.connections, conns);
      }, timeout: const Timeout(Duration(seconds: 60)));
    }

    test('sát ngưỡng, HAI micro chung một đường 4G (18 KB/s, âm thanh nén cần 16) → kết nối GIỮ ĐƯỢC (không bị coi '
        'là chết rồi nối lại liên tục), không trễ dần', () async {
      proxy = ThrottleProxy(soniox.server.port, upBytesPerSec: 18000, delay: const Duration(milliseconds: 300));
      await proxy.start();
      startStream(18000);
      final other = SonioxStream(
        apiKey: 'k',
        label: 'thử 2',
        startRequest: buildSonioxStartRequest(),
        url: 'ws://127.0.0.1:${proxy.port}',
      )..start();
      final mic2 = Timer.periodic(const Duration(milliseconds: 100), (_) => other.sendAudio(speech()));
      try {
        await _waitFor(() => stt.lowBandwidth && other.lowBandwidth, const Duration(seconds: 30));
        await _waitFor(
            () => stt.hasLag && other.hasLag && stt.lagMs < 2500 && other.lagMs < 2500, const Duration(seconds: 40));
        final conns = soniox.server.connections;
        var maxLag = 0;
        for (var i = 0; i < 25; i++) {
          await Future<void>.delayed(const Duration(seconds: 1));
          expect(stt.connected && stt.lowBandwidth && other.connected && other.lowBandwidth, isTrue, reason: 'giây $i');
          maxLag = max(maxLag, max(stt.lagMs, other.lagMs));
        }
        expect(soniox.server.connections, conns, reason: 'không được đóng rồi nối lại');
        expect(maxLag, lessThan(3000));
        // ignore: avoid_print
        print('sát ngưỡng (2 micro): trễ lớn nhất ${maxLag}ms trong 25 giây');
      } finally {
        mic2.cancel();
        await other.stop();
      }
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('mạng bình thường: không bao giờ chuyển sang âm thanh nén', () async {
      proxy = ThrottleProxy(soniox.server.port, upBytesPerSec: 1000000, delay: const Duration(milliseconds: 80));
      await proxy.start();
      startStream(1000000);
      await Future<void>.delayed(const Duration(seconds: 8));
      expect(stt.connected, isTrue);
      expect(stt.lowBandwidth, isFalse);
      expect(stt.lowBandwidthSwitches, 0);
      expect(soniox.server.connections, 1);
      expect(stt.droppedMs, 0, reason: 'mạng tốt: không bỏ chút âm thanh nào');
      final audio = soniox.order[0]!.where((x) => x == 'a').length;
      expect(audio, greaterThanOrEqualTo(75), reason: 'mạng tốt: âm thanh tới đủ, không bị giữ lại');
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('Soniox KHÔNG báo đã xử lý tới đâu → không giới hạn nhịp, âm thanh vẫn đi đủ (như bản cũ)', () async {
      soniox.noProc = true;
      proxy = ThrottleProxy(soniox.server.port, upBytesPerSec: 1000000, delay: const Duration(milliseconds: 80));
      await proxy.start();
      startStream(1000000);
      await Future<void>.delayed(const Duration(seconds: 8));
      expect(stt.droppedMs, 0);
      expect(stt.lowBandwidth, isFalse);
      final audio = soniox.order[0]!.where((x) => x == 'a').length;
      expect(audio, greaterThanOrEqualTo(70), reason: 'âm thanh không được kẹt lại vì thiếu số liệu');
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('mạng chậm: lệnh "chốt câu" tới SAU phần âm thanh nói trước nó', () async {
      proxy = ThrottleProxy(soniox.server.port, upBytesPerSec: 20000, delay: const Duration(milliseconds: 200));
      await proxy.start();
      SonioxStream.weakLagMs = 100000; // không chuyển âm thanh nhẹ trong test này
      addTearDown(() => SonioxStream.weakLagMs = 3000);
      startStream(20000);
      await Future<void>.delayed(const Duration(seconds: 3));
      mic?.cancel();
      // Âm thanh tới lúc bấm chốt câu: mọi gói đã đưa vào trừ phần đã bỏ (nếu có)
      final expected = micChunks - stt.droppedMs ~/ 100;
      stt.finalize();
      await _waitFor(() => soniox.order[0]!.any((x) => x.contains('finalize')), const Duration(seconds: 15));
      final msgs = soniox.order[0]!;
      final before = msgs.sublist(0, msgs.indexWhere((x) => x.contains('finalize'))).where((x) => x == 'a').length;
      expect(before, expected);
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('đổi mạng (vào Wi-Fi) khi đang ở chế độ nén → thử ngay chất lượng thường', () async {
      proxy = ThrottleProxy(soniox.server.port, upBytesPerSec: 12000, delay: const Duration(milliseconds: 150));
      await proxy.start();
      startStream(12000);
      await _waitFor(() => stt.lowBandwidth, const Duration(seconds: 15));
      proxy.upBytesPerSec = 1000000;
      stt.networkChanged();
      await _waitFor(() => !stt.lowBandwidth && stt.connected, const Duration(seconds: 10));
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(stt.lowBandwidth, isFalse);
    }, timeout: const Timeout(Duration(seconds: 40)));
  });
}

Future<void> _waitFor(bool Function() ok, Duration timeout) async {
  final end = DateTime.now().add(timeout);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) throw TimeoutException('chờ quá lâu', timeout);
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}
