// BẢN 5.24 (đợt 1 theo đề xuất sửa lỗi ngày 09/12):
// 1.3 – Soniox từ chối cấu hình (lỗi 400) → lùi 3 nấc (v6 + bối cảnh → v6 không bối cảnh → v5), hai micro chung nấc,
//       mỗi lần lùi và cấu hình đã chạy được đều có dòng nhật ký (bản 5.22 nuốt mất dòng này).
// 2.2 – Gửi nhật ký giữa phiên / sau khi app bị tắt: hội thoại đọc từ session_*.jsonl.
// Logcat chạy qua giao thừa không bị lọc mất.
import 'dart:convert';
import 'dart:io';

import 'package:kovi_talk/diagnostics/log_bundle.dart';
import 'package:kovi_talk/diagnostics/session_logs.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:test/test.dart';

import 'soniox_resilience_test.dart' show FakeSoniox, waitFor;

/// Máy chủ Soniox giả: từ chối (lỗi 400) mọi gói cấu hình mà [reject] trả true; ghi lại các gói cấu hình nhận được.
Future<(FakeSoniox, List<Map<String, dynamic>>)> fakeSoniox(bool Function(Map<String, dynamic> start) reject) async {
  final starts = <Map<String, dynamic>>[];
  final server = FakeSoniox()
    ..onMessage = (ws, i, m) {
      if (m is! String || m.isEmpty) return;
      final j = jsonDecode(m);
      if (j is! Map<String, dynamic> || !j.containsKey('model')) return;
      starts.add(j);
      if (reject(j)) {
        ws.add(jsonEncode({'error_code': 400, 'error_type': 'invalid_request', 'error_message': 'bad config'}));
        ws.close();
      } else {
        ws.add(jsonEncode({'tokens': [], 'total_audio_proc_ms': 0}));
      }
    };
  await server.start();
  return (server, starts);
}

SonioxStream stream(FakeSoniox server, String label, List<String> hints, List<String> events, {SonioxTier? tier}) {
  final ladder = buildSonioxRequestLadder(languageHints: hints, contextTerms: ['KoVi']);
  return SonioxStream(
    apiKey: 'k',
    label: label,
    url: server.url,
    startRequest: ladder.first,
    fallbackRequests: ladder.sublist(1),
    tierLabels: sonioxTierLabels,
    tier: tier,
    onEvent: events.add,
  );
}

bool hasContextText(Map<String, dynamic> j) => (j['context'] as Map?)?.containsKey('general') ?? false;

void main() {
  group('Soniox lùi nấc', () {
    test('các nấc: v6 + bối cảnh → v6 chỉ từ riêng → v5 chỉ từ riêng', () {
      final l = buildSonioxRequestLadder(languageHints: ['ko'], contextTerms: ['KoVi']);
      expect(l.map((r) => r['model']).toList(), ['stt-rt-v6', 'stt-rt-v6', 'stt-rt-v5']);
      expect((l[0]['context'] as Map).containsKey('general'), isTrue);
      expect(l[1]['context'], {'terms': ['KoVi']});
      expect(l[2]['context'], {'terms': ['KoVi']});
    });

    test('Soniox chỉ từ chối phần bối cảnh → dùng v6 không bối cảnh (KHÔNG lùi về v5), có dòng nhật ký', () async {
      final (server, starts) = await fakeSoniox(hasContextText);
      final events = <String>[];
      final stt = stream(server, 'guest', ['ko'], events);
      stt.start();
      await waitFor(() => events.any((e) => e.contains('đang dùng')), timeout: const Duration(seconds: 8));
      expect(starts.map((s) => s['model']).toList(), ['stt-rt-v6', 'stt-rt-v6']);
      expect(hasContextText(starts[1]), isFalse);
      expect(events.first, contains('Soniox (micro Đối tác) không nhận cấu hình "v6 + bối cảnh" → dùng "v6 không bối cảnh"'));
      expect(events.last, 'Soniox (micro Đối tác): đang dùng stt-rt-v6 – v6 không bối cảnh');
      expect(stt.usingFallbackRequest, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(server.connections, 2);
      await stt.stop();
      await server.close();
    });

    test('v6 bị từ chối hẳn → lùi tiếp về v5; cấu hình đầu chạy được thì ghi "đang dùng" ngay, không lùi', () async {
      final (server, starts) = await fakeSoniox((j) => j['model'] == 'stt-rt-v6');
      final events = <String>[];
      final stt = stream(server, 'host', ['vi'], events);
      stt.start();
      await waitFor(() => events.any((e) => e.contains('đang dùng')), timeout: const Duration(seconds: 8));
      expect(starts.map((s) => s['model']).toList(), ['stt-rt-v6', 'stt-rt-v6', 'stt-rt-v5']);
      expect(events.where((e) => e.contains('không nhận cấu hình')).length, 2);
      expect(events.last, 'Soniox (micro Tôi): đang dùng stt-rt-v5 – v5 (cấu hình cũ)');
      await stt.stop();
      await server.close();

      final (ok, okStarts) = await fakeSoniox((_) => false);
      final events2 = <String>[];
      final good = stream(ok, 'host', ['vi'], events2);
      good.start();
      await waitFor(() => events2.isNotEmpty);
      expect(events2, ['Soniox (micro Tôi): đang dùng stt-rt-v6 – v6 + bối cảnh']);
      expect(okStarts.length, 1);
      await good.stop();
      await ok.close();
    });

    test('mọi nấc đều bị từ chối → dừng hẳn (fatal) sau 3 lần, không nối lại mãi', () async {
      final (server, starts) = await fakeSoniox((_) => true);
      final statuses = <String>[];
      final stt = stream(server, 'host', ['vi'], []);
      stt.status.listen(statuses.add);
      stt.start();
      await waitFor(() => statuses.any((s) => s.startsWith('fatal:')), timeout: const Duration(seconds: 8));
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(starts.length, 3);
      await stt.stop();
      await server.close();
    });

    test('hai micro chung nấc: micro kia bắt đầu thẳng ở nấc đã lùi, không chịu thêm lỗi 400', () async {
      final (server, starts) = await fakeSoniox(hasContextText);
      final tier = SonioxTier();
      final events = <String>[];
      final host = stream(server, 'host', ['vi'], events, tier: tier);
      host.start();
      await waitFor(() => events.any((e) => e.contains('đang dùng')), timeout: const Duration(seconds: 8));
      final guest = stream(server, 'guest', ['ko'], events, tier: tier);
      guest.start();
      await waitFor(() => events.any((e) => e.startsWith('Soniox (micro Đối tác): đang dùng')),
          timeout: const Duration(seconds: 8));
      expect(starts.length, 3, reason: 'micro Tôi: 2 lần (bị từ chối 1), micro Đối tác: 1 lần');
      expect(hasContextText(starts.last), isFalse);
      expect(starts.last['language_hints'], ['ko']);
      await host.stop();
      await guest.stop();
      await server.close();
    });

    test('lỗi 401 (sai key) vẫn dừng hẳn ngay, không lùi nấc', () async {
      final server = FakeSoniox()
        ..onSocket = (ws, i) {
          ws.add(jsonEncode({'error_code': 401, 'error_type': 'unauthenticated', 'error_message': 'bad key'}));
          ws.close();
        };
      await server.start();
      final events = <String>[];
      final stt = stream(server, 'host', ['vi'], events);
      final statuses = <String>[];
      stt.status.listen(statuses.add);
      stt.start();
      await waitFor(() => statuses.any((s) => s.startsWith('fatal:')));
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(server.connections, 1);
      expect(events, isEmpty);
      await stt.stop();
      await server.close();
    });
  });

  group('gửi nhật ký', () {
    test('chưa có .md (phiên chưa kết thúc / app bị tắt) → hội thoại đọc từ .jsonl, mỗi câu một lần, đúng thứ tự', () {
      final dir = Directory.systemTemp.createTempSync('kovi_v524');
      try {
        final f = File('${dir.path}/session_20261129_182150.jsonl');
        String rec(int order, String id, String src, String tr, String time) => jsonEncode({
              'sentence_id': id,
              'order': order,
              'speaker': order.isEven ? 'Tôi' : 'Đối tác',
              'source_lang': order.isEven ? 'vi' : 'ko',
              'target_lang': order.isEven ? 'ko' : 'vi',
              'source_text': src,
              'translated_text': tr,
              'flags': <String>[],
              'time': time,
            });
        f.writeAsStringSync([
          rec(1, 'g1', '오빠 뭐 먹을래?', '', '2026-11-29 18:22:10'),
          rec(2, 'h1', 'Ăn phở đi.', '쌀국수 먹자.', '2026-11-29 18:22:15'),
          rec(1, 'g1', '오빠 뭐 먹을래?', 'Anh ăn gì?', '2026-11-29 18:22:10'),
          'dòng hỏng {',
        ].join('\n'));
        final text = transcriptFromJsonl(f);
        expect(text.indexOf('Anh ăn gì?'), lessThan(text.indexOf('Ăn phở đi.')));
        expect('**18:22:10 · Đối tác · KO→VI**'.allMatches(text).length, 1);
        expect(text, contains('> 오빠 뭐 먹을래?'));
        expect(text, contains('쌀국수 먹자.'));
      } finally {
        dir.deleteSync(recursive: true);
      }
    });

    test('logcat qua giao thừa: dòng 01-01 của phiên bắt đầu 31/12 vẫn được giữ', () {
      const raw = '12-31 23:59:50.000 I/flutter (123): truoc giao thua\n'
          '01-01 00:00:10.000 I/flutter (123): sau giao thua\n';
      final (kept, _) = filterLogcat(raw, from: DateTime(2026, 12, 31, 23, 59, 40));
      expect(kept.length, 2);
      expect(kept.last, contains('sau giao thua'));
      // Mốc đầu năm, dòng cuối năm trước nằm trước phiên → bỏ
      final (kept2, dropped2) = filterLogcat(raw, from: DateTime(2027, 1, 1, 0, 0, 5));
      expect(kept2.single, contains('sau giao thua'));
      expect(dropped2, 1);
    });
  });
}
