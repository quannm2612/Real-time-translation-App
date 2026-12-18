/// Phần thuần (không gọi mạng) của bộ benchmark dịch: đọc nhật ký, dựng ngữ cảnh giống app, chấm điểm, viết báo cáo.
/// Có test: tool/benchmark/bench_lib_test.dart.
library;

import 'dart:convert';

import 'package:kovi_talk/translation/conversation_prompt.dart';
import 'package:kovi_talk/translation/number_words.dart';
import 'package:kovi_talk/translation/translation_request.dart';

// ---------------------------------------------------------------- Câu thử

/// Một câu thật lấy từ nhật ký, kèm ngữ cảnh đúng như app đã gửi (4 câu trước, trong 60 giây).
class BenchCase {
  final String id;
  final String session;
  final int order;
  final String speaker; // 'host' | 'guest'
  final String sourceLang;
  final String targetLang;
  final String source;
  final bool incomplete;
  final List<ContextLine> context;

  /// Bản dịch trong nhật ký (bản app lúc đó) – mốc để so.
  final String baseline;
  final String baselineModel;
  final int? baselineFirstTokenMs;
  final int? baselineTotalMs;
  final List<String> tags;

  const BenchCase({
    required this.id,
    required this.session,
    required this.order,
    required this.speaker,
    required this.sourceLang,
    required this.targetLang,
    required this.source,
    required this.incomplete,
    required this.context,
    required this.baseline,
    required this.baselineModel,
    this.baselineFirstTokenMs,
    this.baselineTotalMs,
    this.tags = const [],
  });

  Map<String, Object?> toJson() => {
        'id': id,
        'session': session,
        'order': order,
        'speaker': speaker,
        'src_lang': sourceLang,
        'tgt_lang': targetLang,
        'src': source,
        'incomplete': incomplete,
        'context': [
          for (final c in context) {'same_speaker': c.sameSpeaker, 'text': c.text}
        ],
        'baseline': baseline,
        'baseline_model': baselineModel,
        'baseline_first_token_ms': baselineFirstTokenMs,
        'baseline_total_ms': baselineTotalMs,
        'tags': tags,
      };

  factory BenchCase.fromJson(Map<String, Object?> j) => BenchCase(
        id: j['id'] as String,
        session: j['session'] as String,
        order: (j['order'] as num).toInt(),
        speaker: j['speaker'] as String,
        sourceLang: j['src_lang'] as String,
        targetLang: j['tgt_lang'] as String,
        source: j['src'] as String,
        incomplete: j['incomplete'] == true,
        context: [
          for (final c in (j['context'] as List? ?? const []))
            ContextLine(sameSpeaker: (c as Map)['same_speaker'] == true, text: c['text'] as String),
        ],
        baseline: j['baseline'] as String? ?? '',
        baselineModel: j['baseline_model'] as String? ?? '',
        baselineFirstTokenMs: (j['baseline_first_token_ms'] as num?)?.toInt(),
        baselineTotalMs: (j['baseline_total_ms'] as num?)?.toInt(),
        tags: [for (final t in (j['tags'] as List? ?? const [])) t as String],
      );
}

/// Một dòng metrics trong nhật ký (mỗi câu đã dịch).
class _Metric {
  final String session;
  final Map<String, Object?> m;
  _Metric(this.session, this.m);
  int get order => (m['order'] as num).toInt();
  int get speechEndMs => (m['speech_end_ms'] as num).toInt();
  String get src => m['src'] as String? ?? '';
}

final RegExp _metricsHeader = RegExp(r'^===== Độ trễ từng câu \((.+?)\) =====');

/// Đọc các dòng metrics từ nhật ký gửi hỗ trợ (kovi_nhat_ky_*.txt) hoặc file metrics_*.jsonl.
/// [fileName] dùng làm tên phiên khi file là .jsonl.
List<_Metric> _readMetrics(String fileName, String content) {
  final out = <_Metric>[];
  String? session = fileName.endsWith('.jsonl') ? fileName.split(RegExp(r'[\\/]')).last : null;
  final isLog = !fileName.endsWith('.jsonl');
  for (final line in const LineSplitter().convert(content)) {
    if (isLog) {
      final h = _metricsHeader.firstMatch(line);
      if (h != null) {
        session = h.group(1);
        continue;
      }
      if (line.startsWith('=====')) {
        session = null;
        continue;
      }
    }
    if (session == null || !line.startsWith('{')) continue;
    try {
      final m = jsonDecode(line);
      if (m is Map<String, Object?> && m['src'] is String && m['tgt_lang'] is String) out.add(_Metric(session, m));
    } catch (_) {}
  }
  return out;
}

final RegExp _digit = RegExp(r'\d');
final RegExp _letterOrDigit = RegExp(r'[\p{L}\p{N}]', unicode: true);

String cleanSource(String s) =>
    s.replaceAll('\uFFFD', '').replaceAll('<end>', '').replaceAll('<fin>', '').replaceFirst(RegExp(r'^[\s,.]+'), '').trim();
final RegExp _viPronoun = RegExp(r'(?<!\p{L})(em|anh)(?!\p{L})', caseSensitive: false, unicode: true);

/// Nhãn tự gắn để lọc nhanh.
List<String> autoTags(String src, String sourceLang, String targetLang) => [
      if (src.trim().split(RegExp(r'\s+')).length <= 2) 'ngan',
      if (_digit.hasMatch(src) || spokenNumbers(src, sourceLang).isNotEmpty) 'so',
      if (sourceLang == 'vi' && _viPronoun.hasMatch(src)) 'em_anh',
      if (sourceLang == 'ko' && src.contains('오빠')) 'em_anh',
      if (sourceLang == 'en') 'tieng_anh',
    ];

/// Dựng danh sách câu thử từ các file nhật ký. Ngữ cảnh dựng giống HostPipeline.contextFor: tối đa [maxContextLines]
/// câu GỐC trước đó trong [contextWindowMs], bỏ câu rác. Câu trùng (cùng phiên, cùng id) chỉ lấy một lần.
List<BenchCase> casesFromLogs(Map<String, String> files) {
  final bySession = <String, Map<String, _Metric>>{};
  for (final e in files.entries) {
    for (final m in _readMetrics(e.key, e.value)) {
      bySession.putIfAbsent(m.session, () => {})['${m.m['id']}'] = m;
    }
  }
  final cases = <BenchCase>[];
  for (final s in (bySession.keys.toList()..sort())) {
    final items = bySession[s]!.values.toList()..sort((a, b) => a.order.compareTo(b.order));
    for (var i = 0; i < items.length; i++) {
      final c = items[i];
      if (c.m['ignored'] == true) continue;
      final ctx = <ContextLine>[];
      for (var k = i - 1; k >= 0; k--) {
        final p = items[k];
        if (c.speechEndMs - p.speechEndMs > contextWindowMs || ctx.length >= maxContextLines) break;
        // App hiện tại đã bỏ ký tự lỗi từ lúc nhận chữ (5.21) → so trên câu đã làm sạch
        final text = cleanSource(p.src);
        if (p.m['ignored'] == true || !_letterOrDigit.hasMatch(text)) continue;
        ctx.add(ContextLine(sameSpeaker: p.m['speaker'] == c.m['speaker'], text: text));
      }
      // Làm sạch giống app hiện tại: Soniox bỏ ký tự lỗi "�" và dấu "<end>"/"<fin>" (5.21); câu không còn chữ/số thì
      // app không gửi đi dịch (HostPipeline) → bỏ khỏi bộ thử.
      final source = cleanSource(c.src);
      if (!_letterOrDigit.hasMatch(source)) continue;
      final translated = (c.m['translated_ms'] as num?)?.toInt();
      final sl = c.m['src_lang'] as String, tl = c.m['tgt_lang'] as String;
      cases.add(BenchCase(
        id: '${c.m['id']}',
        session: s,
        order: c.order,
        speaker: c.m['speaker'] as String? ?? 'host',
        sourceLang: sl,
        targetLang: tl,
        source: source,
        incomplete: (c.m['flags'] as List? ?? const []).contains('incomplete'),
        context: ctx.reversed.toList(),
        baseline: c.m['tr'] as String? ?? '',
        baselineModel: c.m['model'] as String? ?? '',
        baselineFirstTokenMs: (c.m['first_token_ms'] as num?)?.toInt(),
        baselineTotalMs: translated == null ? null : translated - c.speechEndMs,
        tags: [...autoTags(source, sl, tl), if (source != c.src.trim()) 'rac'],
      ));
    }
  }
  return cases;
}

// ---------------------------------------------------------------- Nhãn chấm

/// Yêu cầu riêng cho một câu (viết tay trong labels.jsonl).
class BenchLabel {
  final String id;

  /// Nhóm: xung_ho | stt_loi | so_lieu | ngan | thuong
  final String category;

  /// Bản dịch phải có ÍT NHẤT MỘT trong các cụm này (rỗng = không yêu cầu).
  final List<String> mustAny;

  /// Bản dịch KHÔNG được có cụm nào trong này.
  final List<String> mustNot;
  final String note;

  const BenchLabel({
    required this.id,
    required this.category,
    this.mustAny = const [],
    this.mustNot = const [],
    this.note = '',
  });

  factory BenchLabel.fromJson(Map<String, Object?> j) => BenchLabel(
        id: j['id'] as String,
        category: j['cat'] as String? ?? 'thuong',
        mustAny: [for (final s in (j['must_any'] as List? ?? const [])) s as String],
        mustNot: [for (final s in (j['must_not'] as List? ?? const [])) s as String],
        note: j['note'] as String? ?? '',
      );
}

List<T> readJsonl<T>(String content, T Function(Map<String, Object?>) parse) => [
      for (final line in const LineSplitter().convert(content))
        if (line.trim().isNotEmpty && !line.trimLeft().startsWith('//')) parse(jsonDecode(line) as Map<String, Object?>),
    ];

// ---------------------------------------------------------------- Chấm điểm

/// Tiếng Việt xưng "tôi / bạn / cậu / tớ" trong khi hai người gọi nhau anh – em (lỗi 41/242 câu của 29/11).
/// "bạn bè", "bạn gái", "bạn trai", "bạn thân"… (nói về người khác) không tính.
final RegExp _formalVi =
    RegExp(r'(?<!\p{L})(tôi|bạn(?! (bè|gái|trai|thân|học|cùng))|cậu|tớ)(?!\p{L})', caseSensitive: false, unicode: true);

/// Mẫu dùng chung trong nhãn: "@toi_ko" = tiếng Hàn xưng "tôi" (나/내/난/날 + tiểu từ), "@ban_ko" = gọi "bạn"
/// (너/네/넌/널/니 + tiểu từ). Cụm bắt đầu bằng "re:" là biểu thức chính quy. Còn lại: so chuỗi con, không phân biệt hoa thường.
const Map<String, String> labelMacros = {
  '@toi_ko': r'(?<![가-힣])(나|내|난|날)(가|도|는|랑|를|한테|하고|만)?(?![가-힣])',
  '@ban_ko': r'(?<![가-힣])(너|네|넌|널|니)(가|도|는|랑|를|한테|하고|만)?(?![가-힣])',
};

bool labelMatches(String pattern, String output) {
  final macro = labelMacros[pattern];
  if (macro != null) return RegExp(macro, unicode: true).hasMatch(output);
  if (pattern.startsWith('re:')) return RegExp(pattern.substring(3), unicode: true, caseSensitive: false).hasMatch(output);
  return output.toLowerCase().contains(pattern.toLowerCase());
}

/// Các lỗi của một bản dịch (rỗng = đạt).
List<String> problemsOf(
  BenchCase c,
  BenchLabel? label,
  String output, {
  bool truncated = false,
  String address = 'anh_em',
}) {
  final out = <String>[];
  final bad = suspiciousTranslation(c.source, output, c.targetLang, withContext: c.context.isNotEmpty);
  if (bad != null) out.add('định dạng: $bad');
  if (truncated) out.add('bị cắt');
  if (!checkNumbersSpoken(c.source, c.sourceLang, output, c.targetLang).ok) out.add('con số không khớp');
  if (c.targetLang == 'vi' && (address == 'anh_em' || address == 'em_anh')) {
    final m = _formalVi.firstMatch(output);
    if (m != null) out.add('xưng hô: có "${m.group(0)}"');
  }
  if (label != null) {
    if (label.mustAny.isNotEmpty && !label.mustAny.any((s) => labelMatches(s, output))) {
      out.add('thiếu: ${label.mustAny.join(' / ')}');
    }
    for (final s in label.mustNot) {
      if (labelMatches(s, output)) out.add('không được có: $s');
    }
  }
  return out;
}

/// Kết quả một câu.
class BenchResult {
  final String id;
  final String category;
  final String output;
  final List<String> problems;
  final int? firstTokenMs;
  final int? totalMs;
  final String? error;
  final int promptChars;

  const BenchResult({
    required this.id,
    required this.category,
    required this.output,
    required this.problems,
    this.firstTokenMs,
    this.totalMs,
    this.error,
    this.promptChars = 0,
  });

  bool get passed => error == null && problems.isEmpty;

  Map<String, Object?> toJson() => {
        'id': id,
        'cat': category,
        'output': output,
        'problems': problems,
        'first_token_ms': firstTokenMs,
        'total_ms': totalMs,
        'error': error,
        'prompt_chars': promptChars,
      };

  factory BenchResult.fromJson(Map<String, Object?> j) => BenchResult(
        id: j['id'] as String,
        category: j['cat'] as String? ?? '',
        output: j['output'] as String? ?? '',
        problems: [for (final p in (j['problems'] as List? ?? const [])) p as String],
        firstTokenMs: (j['first_token_ms'] as num?)?.toInt(),
        totalMs: (j['total_ms'] as num?)?.toInt(),
        error: j['error'] as String?,
        promptChars: (j['prompt_chars'] as num?)?.toInt() ?? 0,
      );
}

int? percentile(List<int> values, double p) {
  if (values.isEmpty) return null;
  final s = [...values]..sort();
  return s[((s.length - 1) * p).round()];
}

const List<String> categoryOrder = ['xung_ho', 'stt_loi', 'so_lieu', 'ngan', 'thuong'];
const Map<String, String> categoryNames = {
  'xung_ho': 'Xưng hô (anh/em, 오빠, 나/너)',
  'stt_loi': 'Nhận dạng giọng nói sai (không bịa nghĩa)',
  'so_lieu': 'Con số, giờ, tiền',
  'ngan': 'Câu ngắn / câu đệm',
  'thuong': 'Câu thường',
};

/// Báo cáo Markdown. [previous]: kết quả lần chạy trước (để thấy câu nào vừa sửa được / vừa hỏng).
String reportMarkdown({
  required String title,
  required List<String> settingsLines,
  required List<BenchCase> cases,
  required List<BenchResult> results,
  Map<String, BenchResult> previous = const {},
}) {
  final byId = {for (final c in cases) c.id: c};
  final b = StringBuffer('# $title\n\n');
  for (final l in settingsLines) {
    b.writeln('- $l');
  }
  final passed = results.where((r) => r.passed).length;
  b.writeln('\n**Đạt: $passed/${results.length}**'
      '${previous.isEmpty ? '' : ' (lần trước: ${previous.values.where((r) => r.passed).length}/${previous.length})'}\n');

  b.writeln('| Nhóm | Số câu | Đạt | Tỉ lệ |');
  b.writeln('|---|---:|---:|---:|');
  final cats = {...categoryOrder, ...results.map((r) => r.category)};
  for (final cat in cats) {
    final rs = results.where((r) => r.category == cat).toList();
    if (rs.isEmpty) continue;
    final ok = rs.where((r) => r.passed).length;
    b.writeln('| ${categoryNames[cat] ?? cat} | ${rs.length} | $ok | ${(100 * ok / rs.length).round()}% |');
  }

  final ft = [for (final r in results) if (r.firstTokenMs != null) r.firstTokenMs!];
  final tot = [for (final r in results) if (r.totalMs != null) r.totalMs!];
  final errors = results.where((r) => r.error != null).length;
  b.writeln('\n**Độ trễ** (ms): chữ đầu tiên p50 ${percentile(ft, .5) ?? '-'} · p90 ${percentile(ft, .9) ?? '-'}; '
      'cả câu p50 ${percentile(tot, .5) ?? '-'} · p90 ${percentile(tot, .9) ?? '-'} · lớn nhất ${percentile(tot, 1) ?? '-'}. '
      'Lỗi gọi model: $errors.');
  final chars = [for (final r in results) r.promptChars];
  if (chars.any((c) => c > 0)) {
    b.writeln('Độ dài yêu cầu gửi model (không tính prompt hệ thống): trung bình '
        '${(chars.reduce((a, c) => a + c) / chars.length).round()} ký tự.');
  }

  if (previous.isNotEmpty) {
    final fixed = [for (final r in results) if (r.passed && previous[r.id]?.passed == false) r];
    final broken = [for (final r in results) if (!r.passed && previous[r.id]?.passed == true) r];
    b.writeln('\n## So với lần trước: ${fixed.length} câu vừa đạt, ${broken.length} câu vừa hỏng\n');
    for (final r in broken) {
      final c = byId[r.id];
      b.writeln('- HỎNG `${r.id}`: ${c?.source} → **${r.output}** (trước: ${previous[r.id]?.output}) – ${r.problems.join('; ')}');
    }
    for (final r in fixed) {
      final c = byId[r.id];
      b.writeln('- SỬA ĐƯỢC `${r.id}`: ${c?.source} → **${r.output}** (trước: ${previous[r.id]?.output})');
    }
  }

  final failed = results.where((r) => !r.passed).toList();
  b.writeln('\n## Câu chưa đạt (${failed.length})\n');
  for (final r in failed) {
    final c = byId[r.id];
    b.writeln('- `${r.id}` [${r.category}] ${c?.sourceLang}→${c?.targetLang}: ${c?.source}');
    b.writeln('  - Bản này: **${r.error != null ? 'LỖI ${r.error}' : r.output}**');
    if (c != null && c.baseline != r.output) b.writeln('  - Trong nhật ký: ${c.baseline}');
    b.writeln('  - Lý do: ${r.problems.join('; ')}');
  }
  return b.toString();
}
