// Bản 5.33: bắt tay hai chiều giữa hai máy, ghép đôi cố định.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:kovi_talk/link/guest_recovery.dart';
import 'package:kovi_talk/link/host_pairing.dart';
import 'package:kovi_talk/link/protocol.dart';
import 'package:kovi_talk/link/tcp_link.dart';
import 'package:kovi_talk/link/wifi_key_hash.dart';
import 'package:kovi_talk/stt/ogg_opus.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:test/test.dart';

import 'soniox_resilience_test.dart' show FakeSoniox;
import 'weak_signal_test.dart' show ThrottleProxy;

const String secret = '0123456789abcdef';

Future<void> waitFor(bool Function() c, {Duration timeout = const Duration(seconds: 5)}) async {
  final end = DateTime.now().add(timeout);
  while (!c()) {
    if (DateTime.now().isAfter(end)) throw TimeoutException('hết giờ');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<TcpHostLink> host() async {
  final h = TcpHostLink(secret: secret, authTimeout: const Duration(milliseconds: 800));
  await h.start(address: InternetAddress.loopbackIPv4);
  return h;
}

TcpGuestLink guest(int port, {String key = secret}) => TcpGuestLink(
      secret: key,
      port: port,
      candidates: ['127.0.0.1'],
      networkReady: true,
      retryDelay: const Duration(milliseconds: 100),
      connectTimeout: const Duration(milliseconds: 500),
      authTimeout: const Duration(milliseconds: 800),
    );

/// Máy chủ giả không biết khóa: ghi lại mọi byte máy khách gửi, trả authOk tùy [reply].
class Impostor {
  final ServerSocket server;
  final BytesBuilder seen = BytesBuilder();
  final Uint8List Function(Uint8List authBody) reply;
  int connections = 0;

  Impostor._(this.server, this.reply) {
    server.listen((s) {
      connections++;
      final dec = FrameDecoder();
      s.listen((data) {
        seen.add(data);
        for (final f in dec.add(data)) {
          final p = Packet.decode(f);
          if (p?.type == PacketType.auth) {
            s.add(encodeFrame(Packet(PacketType.authOk, 0, 0, reply(p!.body)).encode()));
            s.add(encodeFrame(Packet(PacketType.audio, 7, 0, Uint8List(10)).encode()));
          }
        }
      }, onError: (Object _) {}, onDone: () {});
      s.done.then((_) {}, onError: (Object _) {});
    });
  }

  static Future<Impostor> start(Uint8List Function(Uint8List) reply) async =>
      Impostor._(await ServerSocket.bind(InternetAddress.loopbackIPv4, 0), reply);
}

/// Đọc các trang Ogg: kiểm CRC từng trang, trả (granule cuối, các gói).
(int, List<Uint8List>) parseOgg(Uint8List data) {
  var off = 0, granule = 0;
  final packets = <Uint8List>[];
  final partial = BytesBuilder();
  while (off < data.length) {
    expect(String.fromCharCodes(data.sublist(off, off + 4)), 'OggS');
    final bd = ByteData.sublistView(data, off);
    final nseg = data[off + 26];
    final lacing = data.sublist(off + 27, off + 27 + nseg);
    final bodyLen = lacing.fold<int>(0, (a, b) => a + b);
    final page = Uint8List.fromList(data.sublist(off, off + 27 + nseg + bodyLen));
    final crc = bd.getUint32(22, Endian.little);
    ByteData.sublistView(page).setUint32(22, 0, Endian.little);
    expect(oggCrc(page), crc, reason: 'CRC trang Ogg');
    granule = bd.getUint32(6, Endian.little) | (bd.getUint32(10, Endian.little) << 32);
    var p = off + 27 + nseg;
    for (final l in lacing) {
      partial.add(data.sublist(p, p + l));
      p += l;
      if (l < 255) packets.add(partial.takeBytes());
    }
    off = p;
  }
  return (granule, packets);
}

/// Bộ mã hóa giả: mỗi 100 ms PCM → 5 gói Opus 20 ms (TOC 0xF8 = CELT 20 ms).
class FakeOpus implements OpusEncoder {
  int calls = 0;
  int failAfter;
  Duration delay;
  FakeOpus({this.failAfter = 1 << 30, this.delay = const Duration(milliseconds: 5)});
  @override
  Future<List<Uint8List>?> encode(Uint8List pcm) async {
    await Future<void>.delayed(delay);
    if (++calls > failAfter) return null;
    final n = pcm.length ~/ 640; // 20 ms = 320 mẫu = 640 byte
    return [for (var i = 0; i < n; i++) Uint8List.fromList([0xF8, ...List.filled(19, calls % 256)])];
  }

  @override
  Future<List<Uint8List>> flush() async => const [];

  @override
  void close() {}
}

/// Soniox giả hiểu Ogg/Opus: tính total_audio_proc_ms theo granule của trang Ogg (như Soniox thật báo theo thời
/// lượng âm thanh), mu-law và PCM theo số byte. Có thể từ chối định dạng "auto".
class OggSoniox {
  final FakeSoniox server = FakeSoniox();
  final Map<int, Map<String, dynamic>> configs = {};
  final Map<int, BytesBuilder> audio = {};
  final Map<int, List<String>> order = {};
  bool rejectAuto = false;

  Future<void> start() async {
    server.onMessage = (ws, i, m) {
      (order[i] ??= []).add(m is List<int> ? 'a' : '$m');
      if (m is String && m.isNotEmpty) {
        final c = jsonDecode(m);
        if (c is Map<String, dynamic> && c.containsKey('audio_format')) {
          configs[i] = c;
          if (rejectAuto && c['audio_format'] == 'auto') {
            ws.add(jsonEncode({'error_code': 400, 'error_message': 'Unsupported audio format'}));
            ws.close();
          }
        }
        return;
      }
      if (m is! List<int>) return;
      final b = (audio[i] ??= BytesBuilder(copy: true))..add(m);
      final fmt = configs[i]?['audio_format'];
      final int procMs;
      if (fmt == 'auto') {
        procMs = parseOgg(b.toBytes()).$1 ~/ 48;
      } else {
        procMs = fmt == 'mulaw' ? b.length ~/ 8 : b.length ~/ 32;
      }
      try {
        ws.add(jsonEncode({
          'tokens': [{'text': 't$procMs ', 'is_final': true, 'language': 'vi'}],
          'total_audio_proc_ms': procMs,
        }));
      } catch (_) {}
    };
    await server.start();
  }

  int lowSession(String fmt) => configs.entries.lastWhere((e) => e.value['audio_format'] == fmt,
      orElse: () => MapEntry(-1, const {})).key;
}

Future<void> waitLong(bool Function() c, Duration t) => waitFor(c, timeout: t);

void main() {
  group('Ogg/Opus', () {
    test('số mẫu của gói Opus theo byte TOC', () {
      expect(opusPacketSamples48k(Uint8List.fromList([0xF8])), 960); // CELT 20 ms
      expect(opusPacketSamples48k(Uint8List.fromList([0x08])), 960); // SILK 20 ms (config 1)
      expect(opusPacketSamples48k(Uint8List.fromList([0x79])), 960 * 2); // Hybrid 20 ms, 2 khung (config 15, code 1)
      expect(opusPacketSamples48k(Uint8List.fromList([0xFB, 0x03])), 960 * 3); // code 3: 3 khung
      expect(opusPacketSamples48k(Uint8List(0)), 0);
    });

    test('trang Ogg: đầu OpusHead/OpusTags, CRC đúng, gói dài hơn 255 byte, granule cộng dồn', () {
      final w = OggOpusWriter(serial: 7);
      final head = w.header();
      final big = Uint8List.fromList([0xF8, ...List.filled(600, 1)]);
      final pages = w.pages([Uint8List.fromList([0xF8, 1, 2]), big, Uint8List.fromList([0xF8])]);
      final (g, packets) = parseOgg(Uint8List.fromList([...head, ...pages]));
      expect(String.fromCharCodes(packets[0].sublist(0, 8)), 'OpusHead');
      expect(packets[0][9], 1, reason: 'một kênh');
      expect(ByteData.sublistView(packets[0]).getUint32(12, Endian.little), 16000);
      expect(String.fromCharCodes(packets[1].sublist(0, 8)), 'OpusTags');
      expect(packets.sublist(2).map((p) => p.length), [3, 601, 1]);
      expect(g, 960 * 3);
      expect(head[5], 0x02, reason: 'trang đầu có cờ BOS');
    });
  });

  group('Soniox: âm thanh nhẹ bằng Opus', () {
    late OggSoniox soniox;
    late ThrottleProxy proxy;
    late SonioxStream stt;
    Timer? mic;
    Uint8List speech() {
      final b = ByteData(3200);
      for (var i = 0; i < 1600; i++) {
        b.setInt16(i * 2, (8000 * (i % 40 < 20 ? 1 : -1)).toInt(), Endian.little);
      }
      return b.buffer.asUint8List();
    }

    setUp(() async {
      soniox = OggSoniox();
      await soniox.start();
      proxy = ThrottleProxy(soniox.server.port, upBytesPerSec: 12000, delay: const Duration(milliseconds: 150));
      await proxy.start();
    });

    tearDown(() async {
      mic?.cancel();
      await stt.stop();
      await proxy.close();
      await soniox.server.close();
      SonioxStream.opusFactory = null;
    });

    void startStream([void Function(String)? onEvent]) {
      stt = SonioxStream(
        apiKey: 'k',
        label: 'thử',
        startRequest: buildSonioxStartRequest(),
        url: 'ws://127.0.0.1:${proxy.port}',
        onEvent: onEvent,
      );
      stt.start();
      mic = Timer.periodic(const Duration(milliseconds: 100), (_) => stt.sendAudio(speech()));
    }

    test('mạng chậm → chuyển sang Opus 16 kHz trong Ogg (không phải 8 kHz), Soniox theo kịp, "chốt câu" đi sau âm thanh',
        () async {
      SonioxStream.opusFactory = (_) async => FakeOpus(delay: const Duration(milliseconds: 30));
      final events = <String>[];
      startStream(events.add);
      await waitLong(() => stt.lowBandwidth && stt.opusNow, const Duration(seconds: 20));
      await waitLong(() => soniox.lowSession('auto') >= 0, const Duration(seconds: 5));
      final i = soniox.lowSession('auto');
      expect(soniox.configs[i]!.containsKey('sample_rate'), isFalse);
      expect(soniox.configs[i]!.containsKey('num_channels'), isFalse);
      await waitLong(() => (soniox.audio[i]?.length ?? 0) > 2000 && stt.hasLag, const Duration(seconds: 10));
      final (_, packets) = parseOgg(soniox.audio[i]!.toBytes());
      expect(String.fromCharCodes(packets.first.sublist(0, 8)), 'OpusHead');
      await waitLong(() => stt.lagMs < 1500, const Duration(seconds: 15));
      expect(stt.opusDisabled, isFalse);
      expect(events.any((e) => e.contains('Opus 16 kHz')), isTrue);
      // Lệnh chốt câu gửi ngay sau 3 gói âm thanh phải tới SAU 3 gói đó (bộ mã hóa chậm 30 ms mỗi gói)
      mic?.cancel();
      await Future<void>.delayed(const Duration(milliseconds: 800));
      final before = soniox.order[i]!.where((x) => x == 'a').length;
      for (var k = 0; k < 3; k++) {
        stt.sendAudio(speech());
      }
      stt.finalize();
      await waitLong(() => soniox.order[i]!.any((x) => x.contains('finalize')), const Duration(seconds: 5));
      final o = soniox.order[i]!;
      expect(o.sublist(0, o.indexWhere((x) => x.contains('finalize'))).where((x) => x == 'a').length,
          greaterThanOrEqualTo(before + 3));
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('máy không mã hóa được Opus → âm thanh nhẹ là mu-law 8 kHz như cũ', () async {
      SonioxStream.opusFactory = (_) async => null;
      startStream();
      await waitLong(() => stt.lowBandwidth, const Duration(seconds: 20));
      expect(stt.opusNow, isFalse);
      await waitLong(() => soniox.lowSession('mulaw') >= 0, const Duration(seconds: 5));
      expect(soniox.lowSession('auto'), -1);
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('Soniox không nhận Opus → vẫn tiết kiệm bằng mu-law (không quay về âm thanh nặng), nhận dạng không dừng',
        () async {
      SonioxStream.opusFactory = (_) async => FakeOpus();
      soniox.rejectAuto = true;
      final statuses = <String>[];
      startStream();
      stt.status.listen(statuses.add);
      await waitLong(() => stt.opusDisabled, const Duration(seconds: 30));
      await waitLong(() => stt.connected && stt.lowBandwidth && !stt.opusNow, const Duration(seconds: 20));
      expect(stt.lowBandwidthDisabled, isFalse);
      await waitLong(() => soniox.lowSession('mulaw') > soniox.lowSession('auto'), const Duration(seconds: 5));
      expect(statuses.any((s) => s.startsWith('fatal')), isFalse);
    }, timeout: const Timeout(Duration(seconds: 70)));

    test('bộ mã hóa hỏng giữa chừng → đóng phiên Opus, nối lại bằng mu-law', () async {
      var made = 0;
      SonioxStream.opusFactory = (_) async => FakeOpus(failAfter: made++ == 0 ? 1 << 30 : 15);
      startStream();
      await waitLong(() => stt.opusDisabled, const Duration(seconds: 40));
      await waitLong(() => stt.connected && stt.lowBandwidth && !stt.opusNow, const Duration(seconds: 20));
      expect(stt.lowBandwidthDisabled, isFalse);
    }, timeout: const Timeout(Duration(seconds: 70)));
  });

  test('HMAC-SHA256 đúng chuẩn (RFC 4231 ca 2, khóa dài hơn 64 byte)', () {
    expect(hmacSha256Hex('Jefe', 'what do ya want for nothing?'),
        '5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843');
    expect(hmacSha256Hex('a' * 100, 'x'), 'd071eef2ffa0e46cdeee4042c6e881a91b05a171178c0c3eb08014f3c65364a0');
    expect(sha256Hex('abc'), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
  });

  test('cùng khóa: nối được, gói đi hai chiều', () async {
    final h = await host();
    final g = guest(h.port)..start();
    await waitFor(() => h.connected && g.connected);
    final got = <Packet>[];
    final sub = h.packets.listen(got.add);
    g.send(Packet(PacketType.audio, 1, 0, Uint8List(20)));
    await waitFor(() => got.isNotEmpty);
    expect(got.first.seq, 1);
    await sub.cancel();
    await g.close();
    await h.close();
  });

  test('khác khóa: máy khách thấy máy chủ không chứng minh được, máy chủ không nhận', () async {
    final h = await host();
    final problems = <String>[];
    final g = guest(h.port, key: 'ffffffffffffffff')
      ..onAuthProblem = problems.add
      ..start();
    await waitFor(() => g.hostProofFailed >= 2);
    expect(h.connected, isFalse);
    expect(g.connected, isFalse);
    expect(problems, hasLength(1), reason: 'báo một lần, không lặp mỗi lần thử');
    expect(problems.first, contains('không chứng minh được khóa'));
    await g.close();
    await h.close();
  });

  test('máy lạ giả làm máy chủ: máy khách không nối, và khóa không lộ ra mạng', () async {
    for (final reply in <Uint8List Function(Uint8List)>[
      (_) => Uint8List(0), // máy chủ bản cũ / máy lạ trả "OK" suông
      (b) => LinkAuth.body({'v': 2, 'n': LinkAuth.nonce(), 'p': 'ab' * 32}), // bằng chứng bịa
      (b) => LinkAuth.body({'v': 2, 'n': LinkAuth.parse(b)!['n'], 'p': hmacSha256Hex('', 'x')}),
    ]) {
      final fake = await Impostor.start(reply);
      final g = guest(fake.server.port)..start();
      final got = <Packet>[];
      final sub = g.packets.listen(got.add);
      await waitFor(() => g.hostProofFailed >= 1);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(g.connected, isFalse);
      expect(got, isEmpty, reason: 'không nhận gói nào từ máy lạ');
      expect(latin1.decode(fake.seen.toBytes()).contains(secret), isFalse, reason: 'khóa không được gửi đi');
      expect(latin1.decode(fake.seen.toBytes()).contains('"p"'), isFalse, reason: 'không gửi bằng chứng cho máy lạ');
      await sub.cancel();
      await g.close();
      await fake.server.close();
    }
  });

  test('máy khách bản cũ gửi nguyên khóa: máy chủ đóng, ghi một dòng nhắc cài cùng bản', () async {
    final h = await host();
    final problems = <String>[];
    h.onAuthProblem = problems.add;
    for (var i = 0; i < 3; i++) {
      final s = await Socket.connect(InternetAddress.loopbackIPv4, h.port);
      s.add(encodeFrame(Packet(PacketType.auth, 0, 0, Uint8List.fromList(utf8.encode(secret))).encode()));
      await s.done.timeout(const Duration(seconds: 2), onTimeout: () => s.destroy());
    }
    expect(h.connected, isFalse);
    expect(h.legacyAuthRejected, 3);
    expect(problems, hasLength(1));
    expect(problems.first, contains('bản app cũ'));
    await h.close();
  });

  test('phát lại bằng chứng của lần nối trước: máy chủ không nhận (số ngẫu nhiên mới mỗi lần)', () async {
    final h = await host();
    Future<(Socket, List<Packet>)> open() async {
      final s = await Socket.connect(InternetAddress.loopbackIPv4, h.port);
      final got = <Packet>[];
      final dec = FrameDecoder();
      s.listen((d) {
        for (final f in dec.add(d)) {
          final p = Packet.decode(f);
          if (p != null) got.add(p);
        }
      }, onError: (Object _) {}, onDone: () {});
      return (s, got);
    }

    // Lần 1: kẻ nghe lén thấy số của máy khách và bằng chứng hợp lệ
    final gn = LinkAuth.nonce();
    final (s1, got1) = await open();
    s1.add(encodeFrame(Packet(PacketType.auth, 0, 0, LinkAuth.body({'v': 2, 'n': gn})).encode()));
    await waitFor(() => got1.isNotEmpty);
    final hn1 = LinkAuth.parse(got1.first.body)!['n'] as String;
    final proof1 = LinkAuth.guestProof(secret, gn, hn1);
    s1.destroy();
    // Lần 2: gửi lại đúng số cũ + bằng chứng cũ
    final (s2, got2) = await open();
    s2.add(encodeFrame(Packet(PacketType.auth, 0, 0, LinkAuth.body({'v': 2, 'n': gn})).encode()));
    await waitFor(() => got2.isNotEmpty);
    expect(LinkAuth.parse(got2.first.body)!['n'], isNot(hn1));
    s2.add(encodeFrame(Packet(PacketType.authProof, 0, 0, LinkAuth.body({'p': proof1})).encode()));
    await s2.done.timeout(const Duration(seconds: 2), onTimeout: () => s2.destroy());
    expect(h.connected, isFalse);
    await h.close();
  });

  test('ghép đôi cố định: mã + khóa giữ nguyên giữa các lần, đổi mã thì khác', () async {
    FlutterSecureStorage.store.clear();
    final a = await HostPairing.loadOrCreate();
    final b = await HostPairing.loadOrCreate();
    expect(b, a);
    expect(RegExp(r'^[0-9a-f]{16}$').hasMatch(a.$2), isTrue);
    final c = await HostPairing.reset();
    expect(c.$2, isNot(a.$2));
    expect(await HostPairing.loadOrCreate(), c);
    FlutterSecureStorage.store['hostPairingV1'] = '{rác';
    final d = await HostPairing.loadOrCreate();
    expect(RegExp(r'^[A-Z0-9]{6}$').hasMatch(d.$1), isTrue, reason: 'dữ liệu hỏng thì tạo mã mới');
  });

  test('máy khách nhớ máy chủ Điểm phát di động lâu dài; điểm phát riêng của app vẫn hết hạn sau 15 phút', () async {
    FlutterSecureStorage.store.clear();
    PairingInfo info(String mode) => PairingInfo(
          ssid: 'Galaxy',
          passphrase: 'matkhau123',
          security: 'wpa2',
          hostIp: null,
          port: HostPairing.tetherPort,
          secret: secret,
          code: 'ABCDEF',
          mode: mode,
        );
    final t0 = DateTime.utc(2026, 12, 1);
    await GuestRecovery.remember(info('tether'), now: t0);
    expect((await GuestRecovery.load(now: t0.add(const Duration(days: 30))))?.code, 'ABCDEF');
    await GuestRecovery.remember(info('local'), now: t0);
    expect(await GuestRecovery.load(now: t0.add(GuestRecovery.lifetime)), isNull);
  });
}
