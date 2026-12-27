/// Benchmark dịch: dịch lại các câu có nhãn trong data/ bằng đúng prompt và code gọi model của app, rồi chấm.
///
///   dart run tool/benchmark/benchmark.dart                       # chấm bản dịch có sẵn trong nhật ký
///   dart run tool/benchmark/benchmark.dart --provider gemini      # model gợi ý của hãng đó
///   dart run tool/benchmark/benchmark.dart --provider anthropic --model claude-haiku-5-5 --thinking off
///
/// Đổi nhãn rồi muốn chấm lại một lần chạy cũ mà không gọi model: --rescore tool/benchmark/out/<thư mục>.
/// Gói miễn phí của Gemini chỉ cho 15 câu / phút: thêm --rpm 14.
/// Tham số khác: --label tên-lần-chạy, --address anh_em, --register banmal, --context off, --names "Tuấn (뚜언), Minji (민지)", --jobs 3, --limit 10.
///
/// Key: biến môi trường ANTHROPIC_API_KEY / OPENAI_API_KEY / GEMINI_API_KEY, hoặc file tool/benchmark/keys.env
/// (mỗi dòng TÊN=giá trị; file này không đưa lên git). Kết quả: `tool/benchmark/out/<giờ>_<model>/report.md` và
/// results.jsonl.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:kovi_talk/translation/conversation_prompt.dart';
import 'package:kovi_talk/translation/model_translators.dart';
import 'package:kovi_talk/translation/translation_request.dart';
import 'package:translator_core/translator_core.dart';

import 'scoring.dart';

const _keyNames = {
  'anthropic': ['ANTHROPIC_API_KEY'],
  'openai': ['OPENAI_API_KEY'],
  'gemini': ['GEMINI_API_KEY', 'GOOGLE_API_KEY'],
};

final String _dir = File.fromUri(Platform.script).parent.path;

Future<void> main(List<String> argv) async {
  final a = _args(argv);
  final provider = a['provider'] ?? 'log';
  final address = a['address'] ?? 'anh_em';
  final register = a['register'] ?? 'banmal';
  final useContext = a['context'] != 'off';
  final thinking = a['thinking'] ?? 'off';
  final rpm = a['rpm'] == null ? null : int.parse(a['rpm']!);
  final jobs = rpm != null ? 1 : int.parse(a['jobs'] ?? '3');
  final casesPath = a['cases'] ?? '$_dir/data/cases.jsonl';

  final cases = {
    for (final l in File(casesPath).readAsLinesSync())
      if (l.trim().isNotEmpty) (jsonDecode(l) as Map<String, dynamic>)['id'] as String: jsonDecode(l) as Map<String, dynamic>
  };
  final labels = [
    for (final l in File(a['labels'] ?? '$_dir/data/labels.jsonl').readAsLinesSync())
      if (l.trim().isNotEmpty && !l.trimLeft().startsWith('//')) Label.fromJson(jsonDecode(l) as Map<String, dynamic>)
  ];
  final missing = labels.where((l) => !cases.containsKey(l.id)).map((l) => l.id).toList();
  if (missing.isNotEmpty) stderr.writeln('Bỏ qua ${missing.length} nhãn không có câu: ${missing.take(5).join(', ')}');
  // Theo thứ tự câu trong nhật ký (cases.jsonl), không theo thứ tự file nhãn.
  final order = {for (final (i, id) in cases.keys.indexed) id: i};
  final todo = [
    for (final l in labels)
      if (cases.containsKey(l.id)) l
  ]..sort((x, y) => order[x.id]!.compareTo(order[y.id]!));
  if (a['limit'] != null) todo.removeRange(min(int.parse(a['limit']!), todo.length), todo.length);

  String message(Map<String, dynamic> c) => buildTranslationMessage(
        c['src'] as String,
        c['src_lang'] as String,
        c['tgt_lang'] as String,
        koreanRegister: register,
        isIncomplete: c['incomplete'] == true,
        address: address,
        speakerIsHost: c['speaker'] == 'host',
        context: useContext
            ? [
                for (final x in (c['context'] as List).cast<Map<String, dynamic>>())
                  ContextLine(sameSpeaker: x['same_speaker'] == true, text: x['text'] as String)
              ]
            : const [],
        knownNames: a['names'] ?? '',
      );

  // Chấm lại bản dịch đã lưu của một lần chạy cũ (không gọi model).
  final rescoreDir = a['rescore'];
  final saved = rescoreDir == null
      ? null
      : {
          for (final l in File('$rescoreDir/results.jsonl').readAsLinesSync())
            if (l.trim().isNotEmpty) (jsonDecode(l) as Map<String, dynamic>)['id'] as String: jsonDecode(l) as Map<String, dynamic>
        };
  if (saved != null) {
    final old = File('$rescoreDir/report.md').readAsLinesSync();
    todo.removeWhere((l) => !saved.containsKey(l.id));
    a['label'] ??= old.first.replaceFirst('# Benchmark dịch – ', '');
    a['out'] ??= rescoreDir!;
  }

  ModelTranslator? tr;
  String engine;
  if (saved != null) {
    engine = File('$rescoreDir/report.md').readAsLinesSync().firstWhere((l) => l.startsWith('- Dịch: ')).substring(8);
  } else if (provider == 'log') {
    engine = 'bản dịch trong nhật ký (${cases[todo.first.id]!['baseline_model']})';
  } else {
    if (!_keyNames.containsKey(provider)) _die('--provider phải là log, anthropic, openai hoặc gemini');
    final key = _key(provider);
    if (key == null) {
      _die('Chưa có key ${providerName(provider)}: đặt biến môi trường ${_keyNames[provider]!.first} '
          'hoặc thêm dòng ${_keyNames[provider]!.first}=... vào tool/benchmark/keys.env');
    }
    tr = createTranslator(provider, key, a['model'] ?? suggestedModels[provider]!, thinkingMode: thinking);
    engine = '${tr.displayName}${provider == 'openai' ? '' : ' · suy nghĩ: $thinking'}';
  }

  stdout.writeln('Dịch: $engine · ${todo.length} câu · xưng hô $address · $register · ngữ cảnh ${useContext ? 'có' : 'không'}');
  final results = <String, Map<String, dynamic>>{};
  var next = 0, done = 0, errors = 0;
  Future<void> worker() async {
    while (next < todo.length) {
      final l = todo[next++];
      final c = cases[l.id]!;
      final msg = message(c);
      Map<String, dynamic> r;
      if (saved != null) {
        final o = saved[l.id]!;
        final err = (o['reasons'] as List).where((x) => '$x'.startsWith('lỗi gọi model: ')).firstOrNull;
        r = {
          'text': o['translation'],
          'first_ms': o['first_ms'],
          'total_ms': o['total_ms'],
          if (err != null) 'error': '$err'.substring(15),
        };
        if (err != null) errors++;
      } else if (tr == null) {
        r = {
          'text': c['baseline'],
          'first_ms': c['baseline_first_token_ms'],
          'total_ms': c['baseline_total_ms'],
        };
      } else {
        if (rpm != null) await _pace(rpm);
        r = await _translate(tr!, msg);
        if (r['error'] != null) errors++;
      }
      final text = (r['text'] as String?) ?? '';
      final reasons = r['error'] != null
          ? ['lỗi gọi model: ${r['error']}']
          : score(l, text, targetLang: c['tgt_lang'] as String, address: address);
      final bad = text.isEmpty
          ? null
          : suspiciousTranslation(c['src'] as String, text, c['tgt_lang'] as String,
              withContext: (c['context'] as List).isNotEmpty && useContext);
      results[l.id] = {
        'id': l.id,
        'cat': l.cat,
        'dir': '${c['src_lang']}→${c['tgt_lang']}',
        'src': c['src'],
        'translation': text,
        'baseline': c['baseline'],
        'pass': reasons.isEmpty,
        'reasons': reasons,
        if (bad != null) 'app_would_reject': bad,
        'first_ms': r['first_ms'],
        'total_ms': r['total_ms'],
        'request_chars': msg.length,
      };
      done++;
      if (tr != null && (done % 10 == 0 || done == todo.length)) {
        stdout.writeln('  $done/${todo.length} câu${errors > 0 ? ' · $errors lỗi' : ''}');
      }
    }
  }

  await Future.wait([for (var i = 0; i < (tr == null ? 1 : jobs); i++) worker()]);
  tr?.close();

  // Bản dịch trong nhật ký chấm cùng cách, để so.
  final baselinePass = {
    for (final l in todo)
      l.id: score(l, cases[l.id]!['baseline'] as String,
              targetLang: cases[l.id]!['tgt_lang'] as String, address: address)
          .isEmpty
  };

  final name = provider == 'log' ? 'nhat-ky' : (a['model'] ?? suggestedModels[provider]!);
  final stamp = DateTime.now().toIso8601String().substring(0, 16).replaceAll(RegExp('[-:T]'), '');
  final out = Directory(a['out'] ?? '$_dir/out/${stamp}_$name')..createSync(recursive: true);
  final ordered = [for (final l in todo) results[l.id]!];
  File('${out.path}/results.jsonl').writeAsStringSync('${ordered.map(jsonEncode).join('\n')}\n');
  final report = _report(a['label'] ?? name, engine, ordered, baselinePass, provider == 'log' && saved == null, casesPath, address, register, useContext, errors);
  File('${out.path}/report.md').writeAsStringSync(report);
  stdout.writeln(report.split('\n## ').first.trim());
  stdout.writeln('\nĐã ghi ${out.path}/report.md');
}

DateTime? _lastStart;

/// Giãn các lần gọi để không quá [rpm] lần mỗi phút.
Future<void> _pace(int rpm) async {
  final gap = Duration(milliseconds: (60000 / rpm).ceil());
  final last = _lastStart;
  if (last != null) {
    final wait = last.add(gap).difference(DateTime.now());
    if (wait > Duration.zero) await Future<void>.delayed(wait);
  }
  _lastStart = DateTime.now();
}

Future<Map<String, dynamic>> _translate(ModelTranslator tr, String msg) async {
  Object? last;
  for (var attempt = 0; attempt < 3; attempt++) {
    if (attempt > 0) await Future<void>.delayed(Duration(seconds: '$last'.contains('429') ? 30 : 2 * attempt));
    final sw = Stopwatch()..start();
    int? firstMs;
    final call = tr.start(msg);
    call.firstToken.then<void>((_) => firstMs = sw.elapsedMilliseconds, onError: (Object _) {});
    try {
      final o = await call.result.timeout(const Duration(seconds: 60));
      return {'text': o.text, 'first_ms': firstMs ?? sw.elapsedMilliseconds, 'total_ms': sw.elapsedMilliseconds};
    } on TranslationError catch (e) {
      last = e.message;
      if (e.fatal) _die('Lỗi không thử lại được: ${e.message}');
    } on TimeoutException {
      call.abort();
      last = 'quá 60 giây';
    } catch (e) {
      last = e;
    }
  }
  return {'error': '$last'};
}

String _report(String title, String engine, List<Map<String, dynamic>> rs, Map<String, bool> baselinePass, bool isLog,
    String casesPath, String address, String register, bool ctx, int errors) {
  final b = StringBuffer();
  final pass = rs.where((r) => r['pass'] == true).length;
  b.writeln('# Benchmark dịch – $title');
  b.writeln();
  b.writeln('- Dịch: $engine');
  b.writeln('- Xưng hô: $address · văn phong Hàn: $register · ngữ cảnh: ${ctx ? 'có' : 'không'}');
  b.writeln('- Câu thử: ${rs.length} (${casesPath.replaceAll('\\', '/').split('/').skip(1).join('/').replaceFirst(RegExp(r'^.*?tool/'), 'tool/')})');
  b.writeln();
  b.writeln('**Đạt: $pass/${rs.length}**');
  if (!isLog) {
    final base = rs.where((r) => baselinePass[r['id']] == true).length;
    final fixed = rs.where((r) => r['pass'] == true && baselinePass[r['id']] != true).length;
    final broke = rs.where((r) => r['pass'] != true && baselinePass[r['id']] == true).length;
    b.writeln();
    b.writeln('So với bản dịch trong nhật ký ($base/${rs.length}): đúng thêm $fixed câu, sai thêm $broke câu.');
  }
  b.writeln();
  b.writeln('| Nhóm | Số câu | Đạt | Tỉ lệ |');
  b.writeln('|---|---:|---:|---:|');
  for (final e in categoryNames.entries) {
    final g = rs.where((r) => r['cat'] == e.key).toList();
    if (g.isEmpty) continue;
    final p = g.where((r) => r['pass'] == true).length;
    b.writeln('| ${e.value} | ${g.length} | $p | ${(100 * p / g.length).round()}% |');
  }
  final first = [for (final r in rs) if (r['first_ms'] != null) r['first_ms'] as int]..sort();
  final total = [for (final r in rs) if (r['total_ms'] != null) r['total_ms'] as int]..sort();
  final chars = rs.fold<int>(0, (s, r) => s + (r['request_chars'] as int)) / rs.length;
  b.writeln();
  b.writeln('**Độ trễ** (ms): chữ đầu tiên p50 ${percentile(first, .5)} · p90 ${percentile(first, .9)}; '
      'cả câu p50 ${percentile(total, .5)} · p90 ${percentile(total, .9)} · lớn nhất ${total.isEmpty ? 0 : total.last}. '
      'Lỗi gọi model: $errors.');
  b.writeln('Độ dài yêu cầu gửi model (không tính prompt hệ thống): trung bình ${chars.round()} ký tự.');
  if (!isLog) {
    b.writeln('Độ trễ đo từ máy tính này, chạy song song vài câu một lúc: chỉ để so giữa các model, không giống hệt trên điện thoại.');
  }
  final rejected = rs.where((r) => r['app_would_reject'] != null).toList();
  if (rejected.isNotEmpty) {
    b.writeln();
    b.writeln('Bản dịch app sẽ loại và chuyển model dự phòng: ${rejected.length} câu '
        '(${rejected.map((r) => '`${r['id']}`').join(', ')}).');
  }
  final failed = rs.where((r) => r['pass'] != true).toList();
  b.writeln();
  b.writeln('## Câu chưa đạt (${failed.length})');
  b.writeln();
  for (final r in failed) {
    b.writeln('- `${r['id']}` [${r['cat']}] ${r['dir']}: ${r['src']}');
    b.writeln('  - Bản này: **${r['translation']}**');
    if (!isLog) b.writeln('  - Nhật ký: ${r['baseline']}${baselinePass[r['id']] == true ? ' (đạt)' : ''}');
    b.writeln('  - Lý do: ${(r['reasons'] as List).join('; ')}');
  }
  if (!isLog) {
    final fixed = rs.where((r) => r['pass'] == true && baselinePass[r['id']] != true).toList();
    if (fixed.isNotEmpty) {
      b.writeln();
      b.writeln('## Đúng thêm so với nhật ký (${fixed.length})');
      b.writeln();
      for (final r in fixed) {
        b.writeln('- `${r['id']}` ${r['dir']}: ${r['src']}');
        b.writeln('  - Bản này: **${r['translation']}** · nhật ký: ${r['baseline']}');
      }
    }
  }
  return b.toString();
}

String? _key(String provider) {
  for (final n in _keyNames[provider]!) {
    final v = Platform.environment[n];
    if (v != null && v.trim().isNotEmpty) return v.trim();
  }
  final f = File('$_dir/keys.env');
  if (!f.existsSync()) return null;
  for (final line in f.readAsLinesSync()) {
    final i = line.indexOf('=');
    if (i < 0 || line.trimLeft().startsWith('#')) continue;
    final k = line.substring(0, i).trim(), v = line.substring(i + 1).trim();
    if (_keyNames[provider]!.contains(k) && v.isNotEmpty) return v;
  }
  return null;
}

Map<String, String> _args(List<String> argv) {
  final m = <String, String>{};
  for (var i = 0; i < argv.length; i++) {
    final s = argv[i];
    if (!s.startsWith('--')) _die('Không hiểu tham số "$s"');
    final eq = s.indexOf('=');
    if (eq > 0) {
      m[s.substring(2, eq)] = s.substring(eq + 1);
    } else if (i + 1 < argv.length) {
      m[s.substring(2)] = argv[++i];
    } else {
      _die('Thiếu giá trị cho $s');
    }
  }
  return m;
}

Never _die(String msg) {
  stderr.writeln(msg);
  exit(2);
}
