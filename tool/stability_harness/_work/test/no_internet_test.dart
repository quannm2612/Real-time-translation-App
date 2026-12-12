// Wi-Fi CÒN SÓNG NHƯNG KHÔNG CÓ INTERNET (Wi-Fi quán đứt đường truyền, đi xa router sóng còn 1 vạch, Wi-Fi bắt đăng
// nhập…): Android vẫn báo "có internet" một lúc lâu, app tự phải nhận ra. Phiên hai máy thật (LinkSession), Soniox
// thật (SonioxStream) nối qua một proxy "nuốt" dữ liệu, model dịch giả báo lỗi mạng khi đang mất mạng.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/pipeline/host_pipeline.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:kovi_talk/translation/model_translators.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:test/test.dart';
import 'package:translator_core/translator_core.dart' show TranslationError, TranslationOutput;

import 'chaos_kit.dart' show waitFor;
import 'link_session_sim_test.dart' show FakeNative, wifiEvent, localSettings;
import 'soniox_resilience_test.dart' show FakeSoniox, BlackholeProxy;

/// Model dịch giả: mất mạng thì báo lỗi mạng (lỗi tạm thời, giống HttpClient khi không có internet).
class _NetTranslator implements ModelTranslator {
  final bool Function() offline;
  _NetTranslator(this.offline);

  @override
  String get provider => 'anthropic';
  @override
  String get model => 'gia';
  @override
  String get displayName => 'Giả';

  @override
  TranslationCall start(String userMessage, {void Function(String text)? onPartial}) {
    final first = Completer<void>();
    final done = Completer<TranslationOutput>();
    Timer(const Duration(milliseconds: 50), () {
      if (offline()) {
        final e = TranslationError('Lỗi mạng khi gọi Giả: SocketException: Failed host lookup');
        first.completeError(e);
        done.completeError(e);
      } else {
        first.complete();
        done.complete(const TranslationOutput(text: '<dich>đã dịch</dich>', latencyMs: 50));
      }
    });
    unawaited(first.future.catchError((Object _) {}));
    unawaited(done.future.then((_) {}, onError: (Object _) {}));
    return TranslationCall(first.future, done.future, () {});
  }

  @override
  Future<List<ModelInfo>> listModels() async => const [];
  @override
  void close() {}
}

late FakeNative native;
late Directory tmp;

void main() {
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kovi_noinet');
    native = FakeNative(tmp.path);
    FakePlatform.reset();
    FakePlatform.methodHandlers['kovi/native'] = native.handle;
    HostPipeline.internetTroubleAfter = const Duration(seconds: 2);
  });
  tearDown(() {
    LinkSession.debugSttFactory = null;
    LinkSession.debugRouterFactory = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test(
      'Wi-Fi còn sóng nhưng không có internet (Android vẫn báo có mạng) → hai máy được báo, nhờ Android kiểm tra '
      'lại mạng; có internet lại → tự chạy tiếp và dịch lại các câu lỗi', () async {
    // Soniox giả: mỗi 5 gói âm thanh trả một câu đúng ngôn ngữ của micro đó
    final soniox = FakeSoniox();
    final lang = <int, String>{};
    final chunks = <int, int>{};
    soniox.onMessage = (ws, i, m) {
      if (m is String && m.contains('language_hints')) {
        lang[i] = '${(jsonDecode(m)['language_hints'] as List).first}';
      } else if (m is List<int>) {
        final n = chunks[i] = (chunks[i] ?? 0) + 1;
        if (n % 5 == 0) {
          final l = lang[i] ?? 'vi';
          ws.add(jsonEncode({
            'tokens': [
              {'text': l == 'ko' ? '안녕' : 'xin', 'is_final': true, 'language': l},
              {'text': l == 'ko' ? ' 하세요' : ' chào', 'is_final': true, 'language': l},
              {'text': ' s$i-$n', 'is_final': true, 'language': l},
              {'text': '<end>', 'is_final': true},
            ]
          }));
        }
      }
    };
    await soniox.start();
    final proxy = BlackholeProxy(soniox.port);
    await proxy.start();
    var offline = false;
    LinkSession.debugSttFactory = (speaker, own) => SonioxStream(
          apiKey: 'k',
          label: speaker,
          url: 'ws://127.0.0.1:${proxy.port}',
          startRequest: buildSonioxStartRequest(languageHints: [own, 'en']),
          pingEvery: const Duration(seconds: 1),
        );
    LinkSession.debugRouterFactory = () =>
        TranslationRouter(primary: _NetTranslator(() => offline), retryDelay: const Duration(milliseconds: 10));

    final host = LinkSession.host(localSettings());
    await host.start();
    final guest = LinkSession.guest(host.pairing!);
    await guest.start();
    wifiEvent('available', gateway: '127.0.0.1');
    await waitFor(() => host.connected && guest.connected);
    // Hai người nói liên tục (micro của cả hai máy)
    final mic = Timer.periodic(const Duration(milliseconds: 100), (_) => FakePlatform.emit('kovi/mic', Uint8List(3200)));
    int translated() => host.captions.where((c) => c.isFinal && c.translatedText.isNotEmpty).length;
    await waitFor(() => translated() >= 3, timeout: const Duration(seconds: 10));

    // Mất internet KIỂU WI-FI HỎNG: mạng vẫn "có", Android không báo gì; dữ liệu đi vào là mất
    offline = true;
    await Future<void>.delayed(const Duration(milliseconds: 1500)); // vài câu dịch lỗi trong lúc này
    proxy.blackhole = true;
    final lostAt = DateTime.now();
    await waitFor(() => guest.notices.containsKey('internet'), timeout: const Duration(seconds: 20));
    final detectS = DateTime.now().difference(lostAt).inMilliseconds / 1000;
    expect(host.warnings.any((w) => w.contains('internet')), isTrue, reason: 'máy chủ phải thấy cảnh báo');
    expect(native.count('reportBadNetwork'), greaterThan(0), reason: 'phải nhờ Android kiểm tra lại mạng (để chuyển 4G)');
    final failed = host.captions.where((c) => c.flags.contains('translation_error')).map((c) => c.id).toSet();
    expect(failed, isNotEmpty, reason: 'test cần vài câu dịch lỗi trong lúc mất mạng');

    // Internet có lại
    offline = false;
    proxy.blackhole = false;
    final backAt = DateTime.now();
    await waitFor(() => !guest.notices.containsKey('internet'), timeout: const Duration(seconds: 30));
    final recoverS = DateTime.now().difference(backAt).inMilliseconds / 1000;
    expect(host.warnings.any((w) => w.contains('không vào được internet')), isFalse);
    // Câu lỗi lúc mất mạng được dịch lại
    await waitFor(
        () => host.captions.where((c) => failed.contains(c.id)).every((c) => !c.flags.contains('translation_error')),
        timeout: const Duration(seconds: 10));
    final before = translated();
    await waitFor(() => translated() > before + 2, timeout: const Duration(seconds: 10));
    // ignore: avoid_print
    print('Nhận ra mất internet sau ${detectS.toStringAsFixed(1)} s, chạy lại sau ${recoverS.toStringAsFixed(1)} s');

    mic.cancel();
    await guest.stop();
    await host.stop();
    await proxy.close();
    await soniox.close();
  }, timeout: const Timeout(Duration(seconds: 120)));
}
