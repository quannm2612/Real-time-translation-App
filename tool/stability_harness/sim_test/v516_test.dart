// BẢN 5.16 – ba lỗi người dùng gặp trên máy thật:
// 1. Báo "sóng yếu" (bíp + rung) khi mạng không yếu: một lần đo trễ cao thoáng qua bị đọc lại nhiều lần → coi là
//    sóng yếu; vừa nối lại gửi dồn âm thanh → số đo cao giả. Sóng yếu thật (chậm mà vẫn chạy) giờ phải kéo dài
//    ~20 giây mới bíp.
// 2. Sau mỗi câu "걱정하지 마 → Đừng lo lắng" đọc vào Galaxy Buds, máy chủ lại tự nghe ra "Hi." → máy khách bị đọc
//    "안녕": tiếng đọc bản dịch lọt ngược vào micro của chính máy đó.
// 3. Nhật ký: mỗi phiên một file, giữ 10 phiên gần nhất; "Gửi nhật ký" chỉ gửi MỘT phiên, logcat bỏ dòng hệ thống.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:kovi_talk/diagnostics/log_bundle.dart';
import 'package:kovi_talk/diagnostics/session_logs.dart';
import 'package:kovi_talk/link/error_alert.dart';
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/pipeline/caption.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:kovi_talk/stt/stt_source.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:test/test.dart';
import 'package:translator_core/translator_core.dart' show SttToken;

import 'chaos_kit.dart' show waitFor;
import 'link_session_sim_test.dart' show FakeNative, wifiEvent, localSettings;
import 'pause_test.dart' show EchoTranslator;
import 'soniox_resilience_test.dart' show FakeSoniox;

/// Nhận dạng giả: test tự "nói" từng câu (chữ + token hết câu).
class SayStt implements SttSource {
  final String speaker;
  final StreamController<SttToken> _tokens = StreamController<SttToken>.broadcast();
  final StreamController<String> _status = StreamController<String>.broadcast();
  SayStt(this.speaker);

  @override
  Stream<SttToken> get tokens => _tokens.stream;
  @override
  Stream<String> get status => _status.stream;
  @override
  void start() => _status.add('connected');
  @override
  void sendAudio(Uint8List pcm) {}
  @override
  void finalize() {}
  @override
  Future<void> stop() async {}

  void sentence(String text, String lang) {
    _tokens.add(SttToken(text: text, isFinal: true, language: lang));
    _tokens.add(const SttToken(text: '<end>', isFinal: true, isEndpoint: true));
  }
}

late FakeNative native;
late Directory tmp;
final List<SayStt> stts = [];
SayStt sttOf(String speaker) => stts.lastWhere((s) => s.speaker == speaker);

Future<(LinkSession, LinkSession)> pair({bool guestEnglish = false}) async {
  final host = LinkSession.host(localSettings()..guestEnglish = guestEnglish);
  await host.start();
  final guest = LinkSession.guest(host.pairing!);
  await guest.start();
  wifiEvent('available', gateway: '127.0.0.1');
  await waitFor(() => host.connected && guest.connected);
  return (host, guest);
}

void tts(String id, String state) => FakePlatform.emit('kovi/tts_events', {'id': id, 'state': state});

Caption? captionOf(LinkSession s, String text) {
  for (final c in s.captions.reversed) {
    if (c.sourceText.contains(text)) return c;
  }
  return null;
}

Future<void> idle(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kovi_v516');
    native = FakeNative(tmp.path);
    FakePlatform.reset();
    FakePlatform.methodHandlers['kovi/native'] = native.handle;
    stts.clear();
    LinkSession.debugSttFactory = (speaker, _) {
      final s = SayStt(speaker);
      stts.add(s);
      return s;
    };
    LinkSession.debugRouterFactory = () => TranslationRouter(primary: EchoTranslator());
  });
  tearDown(() {
    LinkSession.debugSttFactory = null;
    LinkSession.debugRouterFactory = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  // ------------------------------------------------------------------ 2. câu "Hi." ma
  group('tiếng đọc bản dịch lọt vào micro', () {
    test('máy chủ đang đọc "Đừng lo lắng" vào tai nghe → "Hi." nghe nhầm KHÔNG được dịch; không đọc thì vẫn dịch',
        () async {
      final (host, guest) = await pair();
      // Trước khi đọc gì: "Hi." là câu thật → dịch
      sttOf('host').sentence('Hi.', 'en');
      await waitFor(() => captionOf(host, 'Hi.')?.translatedText == 'DỊCH');

      sttOf('guest').sentence('걱정하지 마.', 'ko');
      await waitFor(() => captionOf(host, '걱정하지')?.translatedText == 'DỊCH');
      final id = captionOf(host, '걱정하지')!.id;
      tts(id, 'start');
      await idle(300);
      sttOf('host').sentence('Hi.', 'en');
      await waitFor(() => host.captions.where((c) => c.sourceText == 'Hi.').length == 2);
      final ghost = host.captions.lastWhere((c) => c.sourceText == 'Hi.');
      expect(ghost.ignored, isTrue);
      expect(ghost.ignoreReason, 'echo');
      await idle(300);
      expect(ghost.translatedText, isEmpty, reason: 'không dịch → máy khách không bị đọc "안녕"');
      tts(id, 'done');

      // Vừa đọc xong (~0,5 giây): vẫn coi là tiếng vọng
      await idle(400);
      sttOf('host').sentence('Hi.', 'en');
      await waitFor(() => host.captions.where((c) => c.sourceText == 'Hi.').length == 3);
      expect(host.captions.lastWhere((c) => c.sourceText == 'Hi.').ignored, isTrue);
      await guest.stop();
      await host.stop();
    });

    test('đang đọc mà người dùng nói câu thật (dài, tiếng của mình) → vẫn dịch; nói "OK" sau khi đọc xong → dịch',
        () async {
      final (host, guest) = await pair();
      sttOf('guest').sentence('걱정하지 마.', 'ko');
      await waitFor(() => captionOf(host, '걱정하지')?.translatedText == 'DỊCH');
      final id = captionOf(host, '걱정하지')!.id;
      tts(id, 'start');
      await idle(200);
      sttOf('host').sentence('Anh ơi cho tôi hỏi đường ra ga tàu với', 'vi');
      await waitFor(() => captionOf(host, 'ga tàu')?.translatedText == 'DỊCH');
      sttOf('host').sentence('Vâng.', 'vi'); // ngắn nhưng là tiếng của mình, không giống câu đang đọc
      await waitFor(() => captionOf(host, 'Vâng')?.translatedText == 'DỊCH');
      tts(id, 'done');
      await idle(2600);
      sttOf('host').sentence('OK.', 'en');
      await waitFor(() => captionOf(host, 'OK.')?.translatedText == 'DỊCH');
      expect(captionOf(host, 'OK.')!.ignored, isFalse);
      await guest.stop();
      await host.stop();
    });

    test('máy khách đang đọc tiếng Hàn → báo máy chủ; "Hi." lọt vào micro máy khách không được dịch', () async {
      final (host, guest) = await pair(guestEnglish: true); // máy khách chọn Hàn + Anh (5.45)
      sttOf('guest').sentence('Hi.', 'en');
      await waitFor(() => captionOf(host, 'Hi.')?.translatedText == 'DỊCH');
      sttOf('host').sentence('Đừng lo lắng.', 'vi');
      await waitFor(() => captionOf(host, 'Đừng lo')?.translatedText == 'DỊCH');
      // Chỉ máy khách gửi gói báo đang đọc (máy chủ cũng nhận sự kiện giả này nhưng chỉ ghi cho micro máy chủ)
      tts(captionOf(host, 'Đừng lo')!.id, 'start');
      await idle(300);
      sttOf('guest').sentence('Hi.', 'en');
      await waitFor(() => host.captions.where((c) => c.sourceText == 'Hi.').length == 2);
      final ghost = host.captions.lastWhere((c) => c.sourceText == 'Hi.');
      expect(ghost.ignored, isTrue, reason: 'máy chủ phải biết máy khách đang đọc');
      expect(ghost.speaker, 'guest');
      await guest.stop();
      await host.stop();
    });
  });

  // ------------------------------------------------------------------ 1. sóng yếu
  group('sóng yếu', () {
    test('báo bíp: sóng yếu phải kéo dài 20 giây; mất kết nối vẫn 2 giây', () {
      ErrorAlerter.confirmMs = 2000;
      ErrorAlerter.minGapMs = 20000;
      final fired = <Map<String, String>>[];
      final a = ErrorAlerter(fired.add);
      for (var t = 0; t <= 12000; t += 1000) {
        a.update({'status:weak': 'Sóng yếu'}, t); // chậm 12 giây rồi hết
      }
      a.update({}, 13000);
      expect(fired, isEmpty, reason: 'chậm thoáng qua: chỉ hiện chữ, không bíp');
      for (var t = 20000; t <= 41000; t += 1000) {
        a.update({'peer:weak': '신호가 약해서'}, t);
      }
      expect(fired, hasLength(1), reason: 'chậm kéo dài 20 giây → báo');
      final b = ErrorAlerter(fired.add);
      b.update({'link': 'Mất kết nối'}, 0);
      b.update({'link': 'Mất kết nối'}, 2000);
      expect(fired, hasLength(2));
    });

    Future<(SonioxStream, FakeSoniox, Timer)> streamWith(int? Function(int elapsedMs, int bytes) procOf) async {
      final soniox = FakeSoniox();
      final bytes = <int, int>{};
      final t0 = DateTime.now();
      soniox.onMessage = (ws, i, m) {
        if (m is! List<int>) return;
        final b = bytes[i] = (bytes[i] ?? 0) + m.length;
        final proc = procOf(DateTime.now().difference(t0).inMilliseconds, b);
        if (proc == null) return; // không trả lời (Soniox chưa gửi tin mới)
        try {
          ws.add(jsonEncode({'tokens': [], 'total_audio_proc_ms': proc < 0 ? 0 : proc}));
        } catch (_) {}
      };
      await soniox.start();
      final stt = SonioxStream(apiKey: 'k', label: 'host', url: soniox.url, startRequest: buildSonioxStartRequest(languageHints: ['vi']));
      stt.start();
      final mic = Timer.periodic(const Duration(milliseconds: 100), (_) => stt.sendAudio(Uint8List(3200)));
      return (stt, soniox, mic);
    }

    test('MỘT lần đo trễ cao rồi Soniox im 5 giây (số đo cũ) → KHÔNG coi là sóng yếu, không chuyển âm thanh nhẹ',
        () async {
      var sentHigh = false;
      final (stt, soniox, mic) = await streamWith((ms, b) {
        if (ms < 6000) return b ~/ 32;
        if (ms < 11000) {
          if (sentHigh) return null;
          sentHigh = true;
          return b ~/ 32 - 3600;
        }
        return b ~/ 32;
      });
      var everSlow = false;
      final watch = Timer.periodic(const Duration(milliseconds: 200), (_) => everSlow |= stt.slowNow);
      await idle(13000);
      watch.cancel();
      mic.cancel();
      expect(sentHigh, isTrue);
      expect(everSlow, isFalse);
      expect(stt.lowBandwidthSwitches, 0, reason: 'bản cũ: đọc số đo cũ hai lần → chuyển âm thanh nhẹ');
      await stt.stop();
      await soniox.close();
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('vừa nối: âm thanh dồn làm số đo cao giả vài giây đầu → không tính; chậm thật kéo dài → có tính', () async {
      final (stt, soniox, mic) = await streamWith((ms, b) {
        if (ms < 3000) return b ~/ 32 - 3500; // gửi dồn lúc mới nối
        if (ms < 9000) return b ~/ 32;
        return b ~/ 32 - 3800; // từ giây 9: mạng gửi lên chậm thật
      });
      var slowBefore9 = false;
      final watch = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (DateTime.now().millisecondsSinceEpoch > 0 && stt.lowBandwidthSwitches == 0) slowBefore9 |= stt.slowNow;
      });
      await idle(8500);
      expect(slowBefore9, isFalse, reason: 'vài giây đầu không được tính');
      expect(stt.lowBandwidthSwitches, 0);
      await waitFor(() => stt.lowBandwidthSwitches > 0, timeout: const Duration(seconds: 10));
      watch.cancel();
      mic.cancel();
      await stt.stop();
      await soniox.close();
    }, timeout: const Timeout(Duration(seconds: 40)));
  });

  // ------------------------------------------------------------------ 3. nhật ký theo phiên
  group('nhật ký theo phiên', () {
    late Directory logs;
    String two(int n) => n.toString().padLeft(2, '0');
    String iso(DateTime t) =>
        '${t.year}-${two(t.month)}-${two(t.day)}T${two(t.hour)}-${two(t.minute)}-${two(t.second)}';
    String compact(DateTime t) =>
        '${t.year}${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}${two(t.second)}';
    File write(String name, String text, DateTime mtime) {
      final f = File('${logs.path}/$name')..writeAsStringSync(text);
      f.setLastModifiedSync(mtime);
      return f;
    }

    /// Phiên thứ i bắt đầu lúc 08:00 + i giờ, kéo dài 30 phút, có biên bản + độ trễ
    void session(int i, {bool host = true, int day = 28}) {
      final start = DateTime(2026, 11, day, 8 + i);
      final end = start.add(const Duration(minutes: 30));
      write('su_kien_${host ? 'may_chu' : 'may_khach'}_${iso(start)}.txt', 'PHIEN-$i\n', end);
      write('session_${compact(start.add(const Duration(seconds: 1)))}.md', 'Tôi: câu của phiên $i\n', end);
      write('session_${compact(start.add(const Duration(seconds: 1)))}.jsonl', '{}\n', end);
      write('metrics_${iso(start.add(const Duration(seconds: 1)))}.jsonl', '{"phien": $i}\n', end);
    }

    setUp(() => logs = Directory('${tmp.path}/logs')..createSync());

    test('giữ 10 phiên gần nhất: phiên cũ nhất bị xóa cùng biên bản / độ trễ của nó; file chung được giới hạn', () {
      for (var i = 0; i < 12; i++) {
        session(i);
      }
      for (var i = 0; i < 14; i++) {
        write('crash_2026-11-${two(10 + i)}_08-00-00.txt', 'crash $i', DateTime(2026, 11, 10 + i));
      }
      write('loi_app.txt', List.generate(20000, (i) => 'loi $i').join('\n'), DateTime(2026, 11, 28));
      write('ly_do_app_tat.txt', '2026-11-28 09:26:05  Người dùng buộc dừng\n', DateTime(2026, 11, 28));
      pruneSessionLogs(logs.path);
      final names = logs.listSync().map((f) => f.uri.pathSegments.last).toSet();
      final sessions = listSessionLogs(logs.path);
      expect(sessions, hasLength(10));
      expect(sessions.first.events.readAsStringSync(), contains('PHIEN-11'), reason: 'mới nhất trước');
      expect(sessions.last.events.readAsStringSync(), contains('PHIEN-2'));
      expect(names.where((n) => n.startsWith('session_') && n.endsWith('.md')), hasLength(10));
      expect(names.where((n) => n.startsWith('metrics_')), hasLength(10));
      expect(names.any((n) => n.contains('20261128_080001')), isFalse, reason: 'biên bản phiên 0 bị xóa');
      expect(names.any((n) => n.contains('20261128_100001')), isTrue, reason: 'biên bản phiên 2 (còn giữ) không bị xóa');
      expect(names.where((n) => n.startsWith('crash_')), hasLength(maxCrashFiles));
      expect(File('${logs.path}/loi_app.txt').lengthSync(), lessThan(20000));
      expect(File('${logs.path}/loi_app.txt').readAsStringSync(), contains('loi 19999'));
      expect(File('${logs.path}/ly_do_app_tat.txt').readAsStringSync(), contains('buộc dừng'));
    });

    test('phiên thật mở file sự kiện mới → tự xóa phiên cũ, tổng cộng còn 10', () async {
      for (var i = 0; i < 11; i++) {
        session(i, day: 20); // các phiên cũ (trước hôm nay)
      }
      final n = FakeNative(logs.path);
      FakePlatform.methodHandlers['kovi/native'] = n.handle;
      final host = LinkSession.host(localSettings());
      await host.start();
      await waitFor(() => host.eventFilePath != null);
      await waitFor(() => listSessionLogs(logs.path).length == 10);
      final sessions = listSessionLogs(logs.path);
      expect(sessions.first.name, host.eventFileName);
      expect(sessions.any((s) => s.events.readAsStringSync().contains('PHIEN-1\n')), isFalse);
      await host.stop();
    });

    test('gửi nhật ký: chỉ phiên được chọn (mặc định gần nhất), lỗi / logcat đúng khoảng giờ của phiên đó', () async {
      session(1); // 09:00
      session(2); // 10:00
      write('ly_do_app_tat.txt',
          '2026-11-28 09:26:05  Người dùng buộc dừng (PHIEN1)\n2026-11-28 10:27:48  remove task (PHIEN2)\n', DateTime(2026, 11, 28, 11));
      write('crash_2026-11-28_09-10-00.txt', 'CRASH-PHIEN1', DateTime(2026, 11, 28, 9, 10));
      write('loi_app.txt', '2026-11-28T10:05:00.000 [nền] LOI-PHIEN2\n#0 foo\n\n2026-11-28T09:05:00.000 [nền] LOI-PHIEN1\n\n',
          DateTime(2026, 11, 28, 11));
      const logcat = '--------- beginning of main\n'
          '11-28 09:30:00.000 I/flutter (1): LOGCAT-PHIEN1\n'
          '11-28 10:12:55.460 I/.kovi.kovi_talk(18889): Using CollectorTypeCC GC.\n'
          '11-28 10:12:55.857 I/DecorView(18889): [INFO] isPopOver=false\n'
          '11-28 10:12:55.912 I/ViewRootImpl@6137756[MainActivity](18889): Relayout returned\n'
          '11-28 10:12:56.025 W/Parcel  (18889): Expecting binder but got null!\n'
          '11-28 10:13:05.225 I/KoviAudio(18889): Dùng thiết bị: Loa ngoài điện thoại\n'
          '11-28 10:13:05.533 I/Choreographer(18889): Skipped 32 frames!\n'
          '11-28 10:13:07.599 D/AudioTrack(18889): stop(5198): called with 0 frames delivered\n'
          '11-28 10:14:00.000 E/AndroidRuntime(18889): FATAL EXCEPTION: main\n'
          '\tat com.kovi.Foo.bar(Foo.kt:1)\n';
      final out = '${tmp.path}/share';
      final latest = (await buildLogBundle(LogBundleOptions(
        logDir: logs.path,
        outDir: out,
        logcat: logcat,
        sessionSnapshot: 'Vai trò: máy chủ',
      )))
          .readAsStringSync();
      for (final want in [
        'PHIEN-2',
        'remove task (PHIEN2)',
        'LOI-PHIEN2',
        'KoviAudio',
        'Skipped 32 frames',
        'AudioTrack',
        'FATAL EXCEPTION',
        'Foo.kt:1',
        'Vai trò: máy chủ',
        'Các phiên còn lưu trên máy (2 phiên',
      ]) {
        expect(latest, contains(want), reason: want);
      }
      for (final no in ['PHIEN-1\n', 'PHIEN1', 'CRASH-PHIEN1', 'LOI-PHIEN1', 'LOGCAT-PHIEN1', 'DecorView', 'ViewRootImpl', 'Parcel', 'CollectorTypeCC']) {
        expect(latest, isNot(contains(no)), reason: no);
      }

      final older = (await buildLogBundle(LogBundleOptions(
        logDir: logs.path,
        outDir: out,
        logcat: logcat,
        sessionSnapshot: 'Vai trò: máy chủ',
        includeConversation: true,
        sessionFile: listSessionLogs(logs.path).last.name,
      )))
          .readAsStringSync();
      for (final want in ['PHIEN-1', 'PHIEN1', 'CRASH-PHIEN1', 'LOI-PHIEN1', 'LOGCAT-PHIEN1', 'câu của phiên 1', '"phien": 1']) {
        expect(older, contains(want), reason: want);
      }
      for (final no in ['PHIEN-2', 'PHIEN2', 'LOI-PHIEN2', 'KoviAudio', 'câu của phiên 2', 'Vai trò: máy chủ']) {
        expect(older, isNot(contains(no)), reason: no);
      }
    });

    test('nhãn phiên dễ đọc', () {
      session(1);
      session(2, host: false);
      final s = listSessionLogs(logs.path);
      expect(s.first.label, '28/11 10:00 · máy khách · 30 phút');
      expect(s.last.label, '28/11 09:00 · máy chủ · 30 phút');
    });
  });
}
