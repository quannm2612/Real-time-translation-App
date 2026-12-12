// BẢN 5.22 – Soniox model v6 + bối cảnh hội thoại (Soniox từ chối thì tự về cấu hình cũ), đo độ trễ từng chặng.
import 'dart:convert';

import 'package:kovi_talk/link/latency_stats.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:test/test.dart';

import 'soniox_resilience_test.dart' show FakeSoniox, waitFor;

void main() {
  group('cấu hình Soniox', () {
    test('mặc định: model v6, có bối cảnh hội thoại đời thường, giữ danh sách từ riêng', () {
      final r = buildSonioxStartRequest(languageHints: ['ko', 'en'], contextTerms: ['Galaxy Buds']);
      expect(r['model'], 'stt-rt-v6');
      final ctx = r['context'] as Map<String, Object?>;
      expect(ctx['terms'], ['Galaxy Buds']);
      final general = (ctx['general'] as List).cast<Map<String, String>>();
      expect(general.length, inInclusiveRange(2, 8), reason: 'Soniox khuyên 2–8 cặp');
      expect(general.any((g) => g['key'] == 'domain'), isTrue);
      expect((ctx['text'] as String).length, lessThan(2000));
      expect(jsonEncode(r).length, lessThan(10000), reason: 'bối cảnh tối đa ~10.000 ký tự');
    });

    test('cấu hình cũ (dự phòng): v5, chỉ có danh sách từ riêng như bản 5.21', () {
      final r = buildSonioxStartRequest(
          model: sonioxLegacyModel, languageHints: ['vi'], contextTerms: ['KoVi'], withContext: false);
      expect(r['model'], 'stt-rt-v5');
      expect(r['context'], {'terms': ['KoVi']});
      expect(buildSonioxStartRequest(languageHints: ['vi'], withContext: false).containsKey('context'), isFalse);
    });

    test('Soniox trả lỗi 400 cho cấu hình mới → nối lại bằng cấu hình cũ, không dừng nhận dạng', () async {
      final starts = <Map<String, dynamic>>[];
      final server = FakeSoniox()
        ..onMessage = (ws, i, m) {
          if (m is! String || m.isEmpty) return;
          final j = jsonDecode(m);
          if (j is! Map<String, dynamic> || !j.containsKey('model')) return;
          starts.add(j);
          if (j['model'] == 'stt-rt-v6') {
            ws.add(jsonEncode({'error_code': 400, 'error_type': 'invalid_request', 'error_message': 'bad model'}));
            ws.close();
          }
        };
      await server.start();
      final stt = SonioxStream(
        apiKey: 'k',
        label: 'guest',
        url: server.url,
        startRequest: buildSonioxStartRequest(languageHints: ['ko']),
        fallbackRequests: [buildSonioxStartRequest(model: sonioxLegacyModel, languageHints: ['ko'], withContext: false)],
      );
      final statuses = <String>[];
      stt.status.listen(statuses.add);
      stt.start();
      await waitFor(() => starts.length >= 2 && stt.connected, timeout: const Duration(seconds: 8));
      expect(starts.first['model'], 'stt-rt-v6');
      expect(starts[1]['model'], 'stt-rt-v5');
      expect(starts[1].containsKey('context'), isFalse);
      expect(stt.usingFallbackRequest, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 800));
      expect(statuses.any((s) => s.startsWith('fatal:')), isFalse);
      expect(server.connections, 2, reason: 'cấu hình cũ chạy được thì không nối lại nữa');
      await stt.stop();
      await server.close();
    });

    test('lỗi 401 (sai key) vẫn dừng hẳn, không thử cấu hình cũ', () async {
      final server = FakeSoniox()
        ..onSocket = (ws, i) {
          ws.add(jsonEncode({'error_code': 401, 'error_type': 'unauthenticated', 'error_message': 'bad key'}));
          ws.close();
        };
      await server.start();
      final stt = SonioxStream(
        apiKey: 'k',
        label: 'host',
        url: server.url,
        startRequest: buildSonioxStartRequest(),
        fallbackRequests: [buildSonioxStartRequest(model: sonioxLegacyModel, withContext: false)],
      );
      final statuses = <String>[];
      stt.status.listen(statuses.add);
      stt.start();
      await waitFor(() => statuses.any((s) => s.startsWith('fatal:')));
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(server.connections, 1);
      await stt.stop();
      await server.close();
    });
  });

  group('đo độ trễ', () {
    test('âm thanh tới chậm: trừ lệch đồng hồ hai máy, chỉ còn phần đi đường', () {
      final lag = ArrivalLag();
      const skew = 73000; // đồng hồ máy khách chậm hơn 73 giây
      var now = 1000000;
      for (var i = 0; i < 50; i++) {
        now += 20;
        lag.add(now, now - skew - 15); // đi đường 15 ms
      }
      expect(lag.lastLagMs, 0);
      // Wi-Fi nghẽn 2,5 giây: gói thu lúc đó tới muộn
      now += 2500;
      expect(lag.add(now, now - skew - 15 - 2500), 2500);
      // Hết nghẽn
      now += 20;
      expect(lag.add(now, now - skew - 15), 0);
    });

    test('tóm tắt: hai chiều, trung vị và lâu nhất', () {
      final w = LatencyWindow();
      expect(w.summary(5), isNull);
      for (final ms in [1000, 1200, 5000]) {
        w.add('g_tr', ms);
      }
      w.add('g_link', 300);
      w.add('g_link', 2600);
      w.add('h_tr', 1800);
      w.add('h_read', 2500);
      final s = w.summary(5)!;
      expect(s, contains('Đối tác→Tôi (3 câu)'));
      expect(s, contains('dịch thường 1.2 s, lâu nhất 5.0 s'));
      expect(s, contains('âm thanh qua Wi-Fi tới chậm thường 2.6 s, lâu nhất 2.6 s'));
      expect(s, contains('Tôi→Đối tác (1 câu)'));
      expect(s, contains('máy khách bắt đầu đọc sau thường 2.5 s'));
    });
  });
}
