// Bản 5.34: chữ dịch tạm của Soniox không bị gói chữ gốc xóa, xả bộ mã hóa Opus khi kết thúc phiên, thử bộ mã hóa một
// lần cho cả app, nhớ Soniox từ chối Opus, nhật ký âm thanh nhẹ không nhấp nháy, thử lại cổng cố định.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:kovi_talk/link/host_pairing.dart';
import 'package:kovi_talk/link/tcp_link.dart';
import 'package:kovi_talk/pipeline/host_pipeline.dart';
import 'package:kovi_talk/pipeline/soniox_translation.dart';
import 'package:kovi_talk/settings/app_settings.dart';
import 'package:kovi_talk/stt/ogg_opus.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:test/test.dart';
import 'package:translator_core/translator_core.dart' show SttToken;

import 'soniox_resilience_test.dart' show FakeSoniox;
import 'stt_translation_test.dart' show FakeTranslator;
import 'v533_test.dart' show FakeOpus, OggSoniox, parseOgg, waitFor;

Map<String, dynamic> translated(String s, {required bool isFinal}) => {
      'tokens': [
        {'text': s, 'is_final': isFinal, 'language': 'ko', 'translation_status': 'translation'}
      ]
    };

final Map<String, dynamic> originalOnly = {
  'tokens': [
    {'text': ' nha', 'is_final': false, 'language': 'vi', 'translation_status': 'original'}
  ]
};

/// Bộ mã hóa giữ lại gói cuối cùng, chỉ trả khi flush (như MediaCodec còn dở một khung).
class LaggyOpus extends FakeOpus {
  LaggyOpus() : super(delay: const Duration(milliseconds: 40));
  int flushed = 0;
  @override
  Future<List<Uint8List>> flush() async {
    flushed++;
    return [
      Uint8List.fromList([0xF8, 77, 77, 77])
    ];
  }
}

void main() {
  group('chữ dịch tạm của Soniox', () {
    late SonioxTranslationCollector c;
    void feed(Map<String, dynamic> d) {
      final m = parseSonioxMessage(d);
      m.translationFinals.forEach(c.add);
      if (m.translationPartial != null) c.add(m.translationPartial!);
    }

    setUp(() => c = SonioxTranslationCollector());

    test('các gói chỉ có chữ gốc không làm nháy chữ, không cắt cụt câu, đuôi câu không dính sang câu sau', () async {
      final shown = <String>[];
      feed(translated('오늘 날씨가 ', isFinal: true));
      final first = c.claim(moreComing: () => false, onProgress: shown.add);
      feed(translated('좋아서', isFinal: false));
      for (var i = 0; i < 13; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        feed(originalOnly);
      }
      feed(translated('좋아서 산책했어.', isFinal: true));
      expect(await first, '오늘 날씨가 좋아서 산책했어.');
      expect(shown.sublist(1), everyElement(startsWith('오늘 날씨가 좋아서')));
      expect(await c.claim(moreComing: () => false, ignored: true), isNull);
    });

    test('Soniox rút chữ tạm mà không chốt: không chờ tới hết giờ', () async {
      feed(translated('오늘 날씨가 좋네', isFinal: true));
      feed(translated(' 아', isFinal: false));
      final sw = Stopwatch()..start();
      final claim = c.claim(moreComing: () => false);
      final t = Timer.periodic(const Duration(milliseconds: 100), (_) => feed(originalOnly));
      expect(await claim, '오늘 날씨가 좋네');
      t.cancel();
      expect(sw.elapsedMilliseconds, inInclusiveRange(1300, 2100));
    });

    test('chữ đã chốt thay chữ tạm, không hiện hai lần', () async {
      final shown = <String>[];
      unawaited(c.claim(moreComing: () => false, onProgress: shown.add));
      await Future<void>.delayed(Duration.zero);
      feed(translated('좋아', isFinal: false));
      feed(translated('좋아.', isFinal: true));
      expect(shown.last, '좋아.');
      c.close();
    });
  });

  test('Ogg: trang cuối mang cờ hết luồng, CRC đúng, giữ mốc thời gian', () {
    final w = OggOpusWriter();
    final head = w.header();
    final body = w.pages([Uint8List.fromList([0xF8, 1, 2])]);
    final end = w.end([Uint8List.fromList([0xF8, 3, 4])]);
    final (granule, packets) = parseOgg(Uint8List.fromList([...head, ...body, ...end]));
    expect(granule, 1920);
    expect(packets.length, 4); // OpusHead, OpusTags, hai gói
    final last = end.sublist(end.length - 27);
    expect(String.fromCharCodes(last.sublist(0, 4)), 'OggS');
    expect(last[5] & 0x04, 0x04);
    expect(body[5] & 0x04, 0);
  });

  group('Soniox + Opus', () {
    late OggSoniox soniox;
    final open = <SonioxStream>[];
    final mics = <Timer>[];
    late int savedLag;
    late Duration savedRetry;

    setUp(() async {
      soniox = OggSoniox();
      await soniox.start();
      savedLag = SonioxStream.weakLagMs;
      savedRetry = SonioxStream.normalRetryAfter;
      // Coi là sóng yếu ngay (không cần làm nghẽn mạng), và không quay lại âm thanh thường trong lúc thử
      SonioxStream.weakLagMs = -100000;
      SonioxStream.normalRetryAfter = const Duration(hours: 1);
    });
    tearDown(() async {
      for (final t in mics) {
        t.cancel();
      }
      for (final s in open) {
        await s.stop();
      }
      mics.clear();
      open.clear();
      await soniox.server.close();
      SonioxStream.opusFactory = null;
      SonioxStream.weakLagMs = savedLag;
      SonioxStream.normalRetryAfter = savedRetry;
    });

    SonioxStream stream({SonioxTier? tier, void Function(String)? onEvent, bool start = true}) {
      final s = SonioxStream(
          apiKey: 'k',
          label: 'host',
          startRequest: buildSonioxStartRequest(),
          url: soniox.server.url,
          tier: tier,
          onEvent: onEvent);
      if (start) {
        open.add(s);
        s.start();
        mics.add(Timer.periodic(const Duration(milliseconds: 100), (_) => s.sendAudio(Uint8List(3200))));
      }
      return s;
    }

    test('dừng phiên Opus: đủ âm thanh, phần còn trong bộ mã hóa, trang hết luồng, rồi mới tới lệnh kết thúc', () async {
      final encoders = <LaggyOpus>[];
      SonioxStream.opusFactory = (_) async {
        encoders.add(LaggyOpus());
        return encoders.last;
      };
      final s = stream();
      await waitFor(() => s.opusNow && soniox.lowSession('auto') >= 0, timeout: const Duration(seconds: 20));
      final i = soniox.lowSession('auto');
      await waitFor(() => (soniox.audio[i]?.length ?? 0) > 500, timeout: const Duration(seconds: 10));
      for (final t in mics) {
        t.cancel();
      }
      for (var k = 0; k < 4; k++) {
        s.sendAudio(Uint8List(3200)); // còn nằm trong hàng đợi lúc bấm dừng
      }
      open.clear();
      await s.stop();
      await waitFor(() => soniox.order[i]!.contains(''));
      expect(soniox.order[i]!.last, '');
      final bytes = soniox.audio[i]!.toBytes();
      final (_, packets) = parseOgg(bytes);
      expect(packets.last, [0xF8, 77, 77, 77]);
      expect(bytes[bytes.length - 27 + 5] & 0x04, 0x04);
      expect(encoders.fold<int>(0, (a, e) => a + e.flushed), 1);
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('bộ mã hóa chỉ được thử một lần cho cả hai micro và các lần thức dậy; lỗi thoáng qua thì thử lại', () async {
      var opened = 0;
      Future<OpusEncoder?> factory(int _) async {
        opened++;
        if (opened == 1) throw const FileSystemException('codec đang bận');
        return FakeOpus();
      }

      SonioxStream.opusFactory = factory;
      final events = <String>[];
      SonioxStream.weakLagMs = 1 << 30; // không chuyển âm thanh nhẹ
      stream(onEvent: events.add);
      await waitFor(() => events.any((e) => e.contains('Không thử được bộ mã hóa Opus')));
      expect(opened, 1);
      stream(onEvent: events.add);
      stream(onEvent: events.add);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      stream(onEvent: events.add);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(opened, 2);
    });

    test('Soniox từ chối Opus (400): phiên sau khi tự nghỉ dùng mu-law luôn, không thử lại Opus', () async {
      SonioxStream.opusFactory = (_) async => FakeOpus();
      soniox.rejectAuto = true;
      final tier = SonioxTier();
      stream(tier: tier);
      await waitFor(() => tier.opusRejected, timeout: const Duration(seconds: 25));
      for (final t in mics) {
        t.cancel();
      }
      await open.removeLast().stop();
      final tried = soniox.configs.values.where((c) => c['audio_format'] == 'auto').length;
      final again = stream(tier: tier);
      await waitFor(() => again.connected && again.lowBandwidth, timeout: const Duration(seconds: 20));
      expect(again.opusNow, isFalse);
      expect(soniox.configs.values.where((c) => c['audio_format'] == 'auto').length, tried);
    }, timeout: const Timeout(Duration(seconds: 70)));

    test('Soniox ngắt vài giây giữa lúc dùng âm thanh nhẹ: nhật ký không ghi "trở lại" rồi lại "chuyển sang"', () async {
      final events = <String>[];
      final p = HostPipeline(
        settings: AppSettings(sonioxKey: 'k'),
        onCaption: (_) {},
        onLive: (a, b) {},
        onChanged: () {},
        autoLanguage: true,
        sttFactory: (speaker, own) => stream(start: false, onEvent: events.add),
        routerOverride: TranslationRouter(primary: FakeTranslator('m')),
        onEvent: events.add,
      )..start();
      mics.add(Timer.periodic(const Duration(milliseconds: 100), (_) => p.addHostAudio(Uint8List(3200))));
      int count(String s) => events.where((e) => e.startsWith(s)).length;
      await waitFor(() => count('Chuyển sang âm thanh nhẹ') == 1, timeout: const Duration(seconds: 20));
      final until = DateTime.now().add(const Duration(milliseconds: 2500));
      soniox.server.rejectUpgrade = (_) => DateTime.now().isBefore(until);
      for (final ws in List.of(soniox.server.sockets)) {
        unawaited(ws.close());
      }
      final stt = p.streamOf('host')!.stt as SonioxStream;
      await waitFor(() => !stt.connected);
      await waitFor(() => stt.connected && stt.lowBandwidth, timeout: const Duration(seconds: 20));
      await Future<void>.delayed(const Duration(milliseconds: 2200));
      expect(count('Trở lại âm thanh thường'), 0);
      expect(count('Chuyển sang âm thanh nhẹ'), 1);
      await p.stop();
    }, timeout: const Timeout(Duration(seconds: 70)));
  });

  group('Soniox kẹt lặp câu', () {
    SttToken word(String s, int ms) => SttToken(text: s, isFinal: true, startMs: ms, language: 'ko');
    const end = SttToken(text: '', isFinal: true, isEndpoint: true);

    test('chỉ tính cùng câu lặp dồn dập; nói "네" nhiều lần thong thả, hoặc câu khác nhau, thì không', () {
      final g = RepeatGuard();
      String? say(String s, int ms) {
        g.add(word(s, ms));
        return g.add(end);
      }

      expect([for (var i = 0; i < 6; i++) say('네.', i * 1500)], everyElement(isNull));
      expect([for (var i = 0; i < 8; i++) say(i.isEven ? '네.' : '응.', 20000 + i * 500)], everyElement(isNull));
      expect([for (var i = 0; i < 4; i++) say('안녕하세요.', 40000 + i * 700)], [null, null, null, '안녕하세요.']);
    });

    test('phiên bị kẹt được thay bằng phiên mới, chữ lặp thôi hiện, lời nói sau đó vẫn ra chữ', () async {
      final server = FakeSoniox();
      final chunks = <int, int>{};
      server.onMessage = (ws, i, m) {
        if (m is! List<int>) {
          if (m == '') {
            ws.add('{"tokens":[],"finished":true}');
            ws.close();
          }
          return;
        }
        final n = chunks[i] = (chunks[i] ?? 0) + 1;
        if (i == 0 && n % 2 == 0) {
          ws.add('{"tokens":[{"text":"안녕하세요.","is_final":true,"language":"ko","start_ms":${n * 100},"end_ms":${n * 100}},'
              '{"text":"<end>","is_final":true}]}');
        } else if (i == 1 && n == 5) {
          ws.add('{"tokens":[{"text":"Đi đâu đấy?","is_final":true,"language":"vi","start_ms":500,"end_ms":900},'
              '{"text":"<end>","is_final":true}]}');
        }
      };
      await server.start();
      final events = <String>[];
      final heard = <String>[];
      final s = SonioxStream(
          apiKey: 'k', label: 'host', startRequest: buildSonioxStartRequest(), url: server.url, onEvent: events.add);
      s.tokens.listen((t) {
        if (t.isFinal && !t.isEndpoint) heard.add(t.text);
      });
      s.start();
      final mic = Timer.periodic(const Duration(milliseconds: 50), (_) => s.sendAudio(Uint8List(1600)));
      await waitFor(() => heard.contains('Đi đâu đấy?'), timeout: const Duration(seconds: 15));
      mic.cancel();
      expect(heard.where((t) => t.startsWith('안녕')).length, 4);
      expect(s.stuckRestarts, 1);
      expect(server.connections, 2);
      expect(events.where((e) => e.contains('bị kẹt')).length, 1);
      await s.stop();
      await server.close();
    });
  });

  group('cổng cố định', () {
    test('cổng đang bận mà nhả ngay sau đó: vẫn mở được đúng cổng', () async {
      final busy = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
      final port = busy.port;
      Timer(const Duration(milliseconds: 400), busy.close);
      final host = TcpHostLink(secret: '0123456789abcdef');
      expect(await HostPairing.listen(host, port: port), isNull);
      expect(host.port, port);
      await host.close();
    });

    test('cổng bận mãi: trả lỗi sau khoảng một giây để dùng cổng khác; bấm Kết thúc thì thôi', () async {
      final busy = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
      final host = TcpHostLink(secret: '0123456789abcdef');
      final sw = Stopwatch()..start();
      expect(await HostPairing.listen(host, port: busy.port), isA<SocketException>());
      expect(sw.elapsedMilliseconds, inInclusiveRange(900, 3000));
      expect(await HostPairing.listen(host, port: busy.port, cancelled: () => true), isNull);
      await host.start();
      expect(host.port, isNot(busy.port));
      await host.close();
      await busy.close();
    });

    test('hỏi "đã từng làm máy chủ" không tự tạo mã', () async {
      FlutterSecureStorage.store.clear();
      expect(await HostPairing.exists(), isFalse);
      expect(FlutterSecureStorage.store, isEmpty);
      await HostPairing.loadOrCreate();
      expect(await HostPairing.exists(), isTrue);
    });
  });
}
