// SÓNG DI ĐỘNG YẾU, CẢ PHIÊN HAI MÁY: máy chủ xuống hầm, mạng gửi lên chỉ còn ~1/3 lượng âm thanh cần gửi.
// Hai máy phải được báo "sóng yếu", Soniox tự chuyển sang âm thanh nén, câu vẫn được dịch (trễ ít); ra chỗ sóng tốt
// → thông báo tự tắt.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:test/test.dart';

import 'chaos_kit.dart' show waitFor;
import 'link_session_sim_test.dart' show FakeNative, wifiEvent, localSettings;
import 'pause_test.dart' show EchoTranslator;
import 'soniox_resilience_test.dart' show FakeSoniox;
import 'weak_signal_test.dart' show ThrottleProxy;

late FakeNative native;
late Directory tmp;

void main() {
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kovi_weak');
    native = FakeNative(tmp.path);
    FakePlatform.reset();
    FakePlatform.methodHandlers['kovi/native'] = native.handle;
    SonioxStream.normalRetryAfter = const Duration(seconds: 8);
  });
  tearDown(() {
    LinkSession.debugSttFactory = null;
    LinkSession.debugRouterFactory = null;
    SonioxStream.normalRetryAfter = const Duration(minutes: 2);
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('máy chủ xuống hầm (4G yếu) → hai máy báo sóng yếu, tự chuyển âm thanh nén, vẫn dịch; lên mặt đất → hết báo',
      () async {
    // Soniox giả: trả total_audio_proc_ms mỗi gói, một câu mỗi 10 gói, đúng ngôn ngữ của micro
    final soniox = FakeSoniox();
    final cfg = <int, Map<String, dynamic>>{};
    final bytes = <int, int>{};
    final chunks = <int, int>{};
    soniox.onMessage = (ws, i, m) {
      void send(Object o) {
        try {
          ws.add(jsonEncode(o));
        } catch (_) {}
      }

      if (m is String && m.contains('audio_format')) {
        cfg[i] = jsonDecode(m) as Map<String, dynamic>;
        return;
      }
      if (m is! List<int>) return;
      final c = cfg[i] ?? const {};
      final l = '${(c['language_hints'] as List?)?.first ?? 'vi'}';
      final b = bytes[i] = (bytes[i] ?? 0) + m.length;
      final n = chunks[i] = (chunks[i] ?? 0) + 1;
      send({
        'tokens': [
          if (n % 10 == 0) ...[
            {'text': l == 'ko' ? '안녕' : 'xin', 'is_final': true, 'language': l},
            {'text': ' s$i-$n', 'is_final': true, 'language': l},
            {'text': '<end>', 'is_final': true},
          ],
        ],
        'total_audio_proc_ms': c['audio_format'] == 'mulaw' ? b ~/ 8 : b ~/ 32,
      });
    };
    await soniox.start();
    final proxies = <ThrottleProxy>[];
    // Mỗi micro một đường (một kết nối) – chung một "mạng di động"
    final proxy = ThrottleProxy(soniox.port, upBytesPerSec: 1000000, delay: const Duration(milliseconds: 40));
    await proxy.start();
    proxies.add(proxy);
    LinkSession.debugSttFactory = (speaker, own) => SonioxStream(
          apiKey: 'k',
          label: speaker,
          url: 'ws://127.0.0.1:${proxy.port}',
          startRequest: buildSonioxStartRequest(languageHints: [own, 'en']),
        );

    LinkSession.debugRouterFactory = () => TranslationRouter(primary: EchoTranslator());

    final host = LinkSession.host(localSettings());
    await host.start();
    final guest = LinkSession.guest(host.pairing!);
    await guest.start();
    wifiEvent('available', gateway: '127.0.0.1');
    await waitFor(() => host.connected && guest.connected);
    final rnd = Random(3);
    final mic = Timer.periodic(const Duration(milliseconds: 100), (_) {
      final pcm = Uint8List(3200);
      for (var k = 0; k < pcm.length; k++) {
        pcm[k] = rnd.nextInt(256);
      }
      FakePlatform.emit('kovi/mic', pcm);
    });
    int translated() => host.captions.where((c) => c.isFinal && c.translatedText.isNotEmpty).length;
    await waitFor(() => translated() >= 3, timeout: const Duration(seconds: 15));

    // Xuống hầm: cả máy chỉ còn 20 KB/s gửi lên (hai micro cần 64, âm thanh nén cần 16), trễ 300 ms
    proxy
      ..upBytesPerSec = 20000
      ..delay = const Duration(milliseconds: 300);
    final downAt = DateTime.now();
    await waitFor(() => guest.notices.containsKey('weak'), timeout: const Duration(seconds: 20));
    final detectS = DateTime.now().difference(downAt).inMilliseconds / 1000;
    expect(host.warnings.any((w) => w.contains('Sóng yếu')), isTrue, reason: 'máy chủ phải thấy cảnh báo sóng yếu');
    // Vẫn dịch được trong lúc sóng yếu, chữ không trễ dần
    await waitFor(() => host.warnings.any((w) => w.contains('âm thanh nhẹ')), timeout: const Duration(seconds: 15));
    final before = translated();
    await waitFor(() => translated() >= before + 4, timeout: const Duration(seconds: 20));
    final p = host.pipeline!;
    for (final sp in ['host', 'guest']) {
      final stt = p.streamOf(sp)!.stt as SonioxStream;
      expect(stt.lagMs, lessThan(3000), reason: 'micro $sp: chữ không được trễ dần khi đã chuyển âm thanh nén');
    }

    // Lên mặt đất
    proxy
      ..upBytesPerSec = 1000000
      ..delay = const Duration(milliseconds: 40);
    final upAt = DateTime.now();
    await waitFor(() => !guest.notices.containsKey('weak'), timeout: const Duration(seconds: 30));
    final clearS = DateTime.now().difference(upAt).inMilliseconds / 1000;
    // Máy chủ vẫn ghi đang dùng âm thanh nhẹ cho tới lúc thử lại âm thanh thường; rồi hết hẳn
    await waitFor(() => !host.warnings.any((w) => w.contains('Sóng yếu')), timeout: const Duration(seconds: 30));
    final after = translated();
    await waitFor(() => translated() >= after + 3, timeout: const Duration(seconds: 15));
    // ignore: avoid_print
    print('Báo sóng yếu sau ${detectS.toStringAsFixed(1)} s; lên mặt đất → hết báo sau ${clearS.toStringAsFixed(1)} s');

    mic.cancel();
    await guest.stop();
    await host.stop();
    for (final x in proxies) {
      await x.close();
    }
    await soniox.close();
  }, timeout: const Timeout(Duration(seconds: 120)));
}
