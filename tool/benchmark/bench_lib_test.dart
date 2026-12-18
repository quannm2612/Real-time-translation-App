// Chạy: flutter test tool/benchmark/bench_lib_test.dart
// Dữ liệu ở đây là câu tự đặt, không phải nhật ký thật.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'bench_lib.dart';

String _metric(String id, int order, String speaker, String src, String tr, int endMs,
        {String sl = 'vi', String tl = 'ko', List<String> flags = const []}) =>
    jsonEncode({
      'id': id,
      'order': order,
      'speaker': speaker,
      'src_lang': sl,
      'tgt_lang': tl,
      'src': src,
      'tr': tr,
      'flags': flags,
      'model': 'Claude · test',
      'speech_end_ms': endMs,
      'translated_ms': endMs + 1500,
      'first_token_ms': 1400,
      'ignored': false,
    });

void main() {
  group('casesFromLogs', () {
    final log = [
      '===== KoVi Talk – nhật ký gửi hỗ trợ =====',
      '===== Độ trễ từng câu (metrics_A.jsonl) =====',
      _metric('h1', 1, 'host', 'Câu một.', '하나.', 0),
      _metric('g1', 2, 'guest', '\uFFFD<end>', '[?]', 1000, sl: 'ko', tl: 'vi'),
      _metric('g2', 3, 'guest', '\uFFFD, 오빠 배고파?', '[?] Anh đói không?', 2000, sl: 'ko', tl: 'vi'),
      _metric('h2', 4, 'host', 'Câu hai.', '둘.', 3000),
      _metric('h3', 5, 'host', 'Câu ba.', '셋.', 4000),
      _metric('h4', 6, 'host', 'Câu bốn.', '넷.', 5000),
      _metric('h5', 7, 'host', 'Em ăn chưa?', '밥 먹었어?', 6000),
      _metric('h6', 8, 'host', 'Muộn rồi, 3 giờ.', '늦었어, 3시야.', 100000),
      '===== Các phiên còn lưu trên máy =====',
      '{"src":"không phải metrics","tgt_lang":"ko"}',
    ].join('\n');

    test('đọc đúng phiên, bỏ câu chỉ có ký tự lỗi, làm sạch ký tự lỗi như app', () {
      final cases = casesFromLogs({'kovi_nhat_ky_1.txt': log});
      expect(cases.map((c) => c.id), ['h1', 'g2', 'h2', 'h3', 'h4', 'h5', 'h6']);
      final g2 = cases.firstWhere((c) => c.id == 'g2');
      expect(g2.source, '오빠 배고파?');
      expect(g2.tags, containsAll(['rac', 'em_anh']));
      expect(g2.baselineTotalMs, 1500);
    });

    test('ngữ cảnh giống app: tối đa 4 câu trước, trong 60 giây, đánh dấu cùng người nói', () {
      final cases = {for (final c in casesFromLogs({'kovi_nhat_ky_1.txt': log})) c.id: c};
      expect(cases['h5']!.context.map((l) => l.text), ['오빠 배고파?', 'Câu hai.', 'Câu ba.', 'Câu bốn.']);
      expect(cases['h5']!.context.first.sameSpeaker, isFalse);
      expect(cases['h5']!.context.last.sameSpeaker, isTrue);
      expect(cases['h6']!.context, isEmpty); // cách câu trước hơn 60 giây
      expect(cases['h6']!.tags, contains('so'));
    });

    test('cùng một câu trong hai file chỉ lấy một lần; đọc được file metrics .jsonl', () {
      final jsonl = [_metric('x1', 1, 'host', 'Xin chào.', '안녕.', 0)].join('\n');
      final cases = casesFromLogs({'a.txt': log, 'b.txt': log, 'metrics_B.jsonl': jsonl});
      expect(cases.where((c) => c.id == 'h1'), hasLength(1));
      expect(cases.where((c) => c.id == 'x1'), hasLength(1));
    });

    test('ghi ra rồi đọc lại không mất gì', () {
      final c = casesFromLogs({'a.txt': log}).firstWhere((c) => c.id == 'h5');
      final back = BenchCase.fromJson(jsonDecode(jsonEncode(c.toJson())) as Map<String, Object?>);
      expect(back.toJson(), c.toJson());
    });
  });

  group('problemsOf', () {
    BenchCase mk(String src, String sl, String tl) => BenchCase(
          id: 'x',
          session: 's',
          order: 1,
          speaker: 'host',
          sourceLang: sl,
          targetLang: tl,
          source: src,
          incomplete: false,
          context: const [],
          baseline: '',
          baselineModel: '',
        );

    test('Hàn → Việt: "tôi / bạn / cậu / tớ" là sai xưng hô; "bạn bè", "bạn gái" thì không', () {
      final c = mk('모르겠어.', 'ko', 'vi');
      expect(problemsOf(c, null, 'Tôi không biết.'), ['xưng hô: có "Tôi"']);
      expect(problemsOf(c, null, 'Em không biết.'), isEmpty);
      expect(problemsOf(c, null, 'Anh nói với bạn bè là có bạn gái chưa?'), isEmpty);
      expect(problemsOf(c, null, 'Tôi không biết.', address: 'minh_ban'), isEmpty);
    });

    test('nhãn: must_any / must_not, mẫu @toi_ko không bắt nhầm 내려와', () {
      final c = mk('Em có lạnh không?', 'vi', 'ko');
      const label = BenchLabel(id: 'x', category: 'xung_ho', mustNot: ['@toi_ko']);
      expect(problemsOf(c, label, '너 추워?'), isEmpty);
      expect(problemsOf(c, label, '나 추워?'), ['không được có: @toi_ko']);
      expect(problemsOf(c, label, '내 친구가 추워?'), hasLength(1));
      expect(problemsOf(c, label, '빨리 내려와.'), isEmpty);
      const any = BenchLabel(id: 'x', category: 'so_lieu', mustAny: ['5시', 're:다섯 ?시']);
      expect(problemsOf(mk("5 o'clock.", 'en', 'ko'), any, '다섯시.'), isEmpty);
      expect(problemsOf(mk("5 o'clock.", 'en', 'ko'), any, '여섯 시.'), contains('thiếu: 5시 / re:다섯 ?시'));
    });

    test('con số lệch, bị cắt, bản dịch kèm lời giải thích', () {
      final c = mk('Hẹn lúc 7 giờ.', 'vi', 'ko');
      expect(problemsOf(c, null, '8시에 만나.'), contains('con số không khớp'));
      expect(problemsOf(c, null, '7시에 만나.'), isEmpty);
      expect(problemsOf(c, null, '7시에', truncated: true), ['bị cắt']);
      expect(problemsOf(c, null, "I'll go with 7시에 만나, the translation means meet at seven."),
          contains(startsWith('định dạng')));
    });
  });

  test('báo cáo: bảng theo nhóm, độ trễ, câu vừa sửa được / vừa hỏng', () {
    BenchCase mk(String id) => BenchCase(
          id: id,
          session: 's',
          order: 1,
          speaker: 'host',
          sourceLang: 'vi',
          targetLang: 'ko',
          source: 'câu $id',
          incomplete: false,
          context: const [],
          baseline: 'cũ $id',
          baselineModel: '',
        );
    final results = [
      const BenchResult(id: 'a', category: 'xung_ho', output: '너', problems: [], firstTokenMs: 800, totalMs: 900),
      const BenchResult(id: 'b', category: 'xung_ho', output: '나', problems: ['không được có: @toi_ko'], totalMs: 1200),
      const BenchResult(id: 'c', category: 'ngan', output: '', problems: [], error: 'quá 30 giây'),
    ];
    final previous = {
      'a': const BenchResult(id: 'a', category: 'xung_ho', output: '나', problems: ['x']),
      'b': const BenchResult(id: 'b', category: 'xung_ho', output: '너', problems: []),
    };
    final md = reportMarkdown(
      title: 'T',
      settingsLines: const ['s'],
      cases: [mk('a'), mk('b'), mk('c')],
      results: results,
      previous: previous,
    );
    expect(md, contains('**Đạt: 1/3** (lần trước: 1/2)'));
    expect(md, contains('| Xưng hô (anh/em, 오빠, 나/너) | 2 | 1 | 50% |'));
    expect(md, contains('| Câu ngắn / câu đệm | 1 | 0 | 0% |'));
    expect(md, contains('1 câu vừa đạt, 1 câu vừa hỏng'));
    expect(md, contains('LỖI quá 30 giây'));
    expect(percentile([5, 1, 3], .5), 3);
  });
}
