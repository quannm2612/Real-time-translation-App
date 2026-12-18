/// Chạy benchmark dịch: gửi từng câu thật qua ĐÚNG code dịch của app (prompt, xưng hô, ngữ cảnh, model), chấm điểm,
/// viết báo cáo. Xem tool/benchmark/README.md.
///
///   dart run tool/benchmark/run.dart [--dry-run] [--provider anthropic] [--model claude-haiku-5-5] ...
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kovi_talk/translation/model_translators.dart';
import 'package:kovi_talk/translation/translation_request.dart';
import 'package:translator_core/translator_core.dart' show Glossary, GlossaryEntry, loadGlossary;

import 'bench_lib.dart';

const String _help = '''
Cách dùng: dart run tool/benchmark/run.dart [tùy chọn]

  --cases FILE        câu thử (mặc định tool/benchmark/data/cases.jsonl)
  --labels FILE       nhãn chấm (mặc định tool/benchmark/data/labels.jsonl)
  --all               chạy mọi câu trong cases (mặc định: chỉ câu có nhãn)
  --tag TAG           chỉ câu có nhãn tự gắn này (ngan, so, em_anh, tieng_anh, rac)
  --limit N           chỉ N câu đầu
  --provider P        anthropic | openai | gemini (mặc định anthropic)
  --model M           mặc định: model gợi ý của hãng (như trong app)
  --key KEY           API key; bỏ trống thì đọc ANTHROPIC_API_KEY / OPENAI_API_KEY / GEMINI_API_KEY
  --thinking T        off | low | default (mặc định off, như app)
  --address A         anh_em | em_anh | minh_ban | to_cau | tao_may | auto (mặc định anh_em)
  --register R        haeyo | banmal | hamnida (mặc định banmal, như nhật ký 29/11)
  --no-context        không gửi các câu trước
  --glossary FILE     file từ khóa (.csv / .xlsx như trong app)
  --dry-run           không gọi model: chấm chính bản dịch trong nhật ký (để có mốc so sánh)
  --compare FILE      results.jsonl của lần chạy trước → báo câu vừa sửa được / vừa hỏng
  --name TÊN          tên lần chạy (thư mục kết quả)
''';

Future<void> main(List<String> args) async {
  final opt = <String, String>{};
  final flags = <String>{};
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (!a.startsWith('--')) continue;
    const valueless = {'--all', '--no-context', '--dry-run', '--help'};
    if (valueless.contains(a)) {
      flags.add(a);
    } else if (i + 1 < args.length) {
      opt[a] = args[++i];
    }
  }
  if (flags.contains('--help')) {
    stdout.write(_help);
    return;
  }
  final dryRun = flags.contains('--dry-run');
  final provider = opt['--provider'] ?? 'anthropic';
  final model = opt['--model'] ?? suggestedModels[provider] ?? 'claude-haiku-5-5';
  final thinking = opt['--thinking'] ?? 'off';
  final address = opt['--address'] ?? 'anh_em';
  final register = opt['--register'] ?? 'banmal';
  final useContext = !flags.contains('--no-context');

  final cases = readJsonl(_read(opt['--cases'] ?? 'tool/benchmark/data/cases.jsonl'), BenchCase.fromJson);
  final labelsFile = opt['--labels'] ?? 'tool/benchmark/data/labels.jsonl';
  final labels = File(labelsFile).existsSync()
      ? {for (final l in readJsonl(_read(labelsFile), BenchLabel.fromJson)) l.id: l}
      : <String, BenchLabel>{};
  var selected = flags.contains('--all') || labels.isEmpty ? cases : cases.where((c) => labels.containsKey(c.id)).toList();
  final tag = opt['--tag'];
  if (tag != null) selected = selected.where((c) => c.tags.contains(tag)).toList();
  final limit = int.tryParse(opt['--limit'] ?? '');
  if (limit != null && selected.length > limit) selected = selected.sublist(0, limit);
  final missing = labels.keys.where((id) => !cases.any((c) => c.id == id)).toList();
  if (missing.isNotEmpty) stderr.writeln('Cảnh báo: ${missing.length} nhãn không có câu tương ứng (vd ${missing.first})');

  Glossary? glossary;
  if (opt['--glossary'] != null) {
    final (g, errors) = loadGlossary(opt['--glossary']!);
    for (final e in errors) {
      stderr.writeln('Từ khóa: $e');
    }
    glossary = g;
  }

  ModelTranslator? translator;
  if (!dryRun) {
    final envName = switch (provider) { 'openai' => 'OPENAI_API_KEY', 'gemini' => 'GEMINI_API_KEY', _ => 'ANTHROPIC_API_KEY' };
    final key = opt['--key'] ?? Platform.environment[envName] ?? '';
    if (key.isEmpty) {
      stderr.writeln('Thiếu API key: dùng --key hoặc đặt biến môi trường $envName (hoặc --dry-run để chấm bản trong nhật ký).');
      exit(64);
    }
    translator = createTranslator(provider, key, model, thinkingMode: thinking);
  }

  final runName = opt['--name'] ??
      '${DateTime.now().toIso8601String().substring(0, 16).replaceAll(':', '-')}_${dryRun ? 'nhat-ky' : model}';
  final outDir = Directory('tool/benchmark/data/runs/$runName')..createSync(recursive: true);
  final resultsFile = File('${outDir.path}/results.jsonl');
  final sink = resultsFile.openWrite();

  final who = dryRun ? 'bản dịch trong nhật ký (${cases.isEmpty ? '' : cases.first.baselineModel})' : translator!.displayName;
  stdout.writeln('Benchmark: ${selected.length} câu · $who · xưng hô $address · văn phong $register · '
      'ngữ cảnh ${useContext ? 'có' : 'không'}${dryRun ? '' : ' · suy nghĩ $thinking'}');

  final results = <BenchResult>[];
  for (var i = 0; i < selected.length; i++) {
    final c = selected[i];
    final label = labels[c.id];
    final entries = (glossary == null || c.sourceLang == 'en')
        ? const <GlossaryEntry>[]
        : glossary.findInText(c.source, c.sourceLang);
    final message = buildTranslationMessage(
      c.source,
      c.sourceLang,
      c.targetLang,
      glossaryEntries: entries,
      koreanRegister: register,
      isIncomplete: c.incomplete,
      address: address,
      speakerIsHost: c.speaker == 'host',
      context: useContext ? c.context : const [],
    );
    String output = '';
    int? firstMs, totalMs;
    String? error;
    var truncated = false;
    if (dryRun) {
      output = c.baseline;
      firstMs = c.baselineFirstTokenMs;
      totalMs = c.baselineTotalMs;
    } else {
      final sw = Stopwatch()..start();
      final call = translator!.start(message);
      try {
        unawaited(call.firstToken.then((_) => firstMs = sw.elapsedMilliseconds, onError: (_) {}));
        final out = await call.result.timeout(const Duration(seconds: 30));
        totalMs = sw.elapsedMilliseconds;
        output = out.text;
        truncated = out.truncated;
      } on TimeoutException {
        call.abort();
        error = 'quá 30 giây';
      } catch (e) {
        error = '$e';
      }
    }
    final problems =
        error == null ? problemsOf(c, label, output, truncated: truncated, address: address) : const <String>[];
    final r = BenchResult(
      id: c.id,
      category: label?.category ?? 'chua_gan_nhan',
      output: output,
      problems: problems,
      firstTokenMs: firstMs,
      totalMs: totalMs,
      error: error,
      promptChars: message.length,
    );
    results.add(r);
    sink.writeln(jsonEncode(r.toJson()));
    final mark = r.passed ? 'đạt' : (error != null ? 'LỖI' : 'SAI');
    stdout.writeln('[${i + 1}/${selected.length}] $mark ${c.sourceLang}→${c.targetLang} ${c.source} → '
        '${error ?? output}${problems.isEmpty ? '' : '  (${problems.join('; ')})'}');
    if (error != null && error.contains('API key')) break; // key sai: dừng luôn, khỏi tốn thời gian
  }
  await sink.close();
  translator?.close();

  final previous = <String, BenchResult>{};
  if (opt['--compare'] != null) {
    for (final r in readJsonl(_read(opt['--compare']!), BenchResult.fromJson)) {
      previous[r.id] = r;
    }
  }
  final report = reportMarkdown(
    title: 'Benchmark dịch – $runName',
    settingsLines: [
      'Dịch: $who${dryRun ? '' : ' (suy nghĩ: $thinking)'}',
      'Xưng hô: $address · văn phong Hàn: $register · ngữ cảnh: ${useContext ? 'có' : 'không'}'
          '${glossary == null ? '' : ' · từ khóa: ${opt['--glossary']}'}',
      'Câu thử: ${selected.length} (${opt['--cases'] ?? 'tool/benchmark/data/cases.jsonl'})',
    ],
    cases: selected,
    results: results,
    previous: previous,
  );
  File('${outDir.path}/report.md').writeAsStringSync(report);
  final passed = results.where((r) => r.passed).length;
  stdout.writeln('\nĐạt $passed/${results.length}. Báo cáo: ${outDir.path}/report.md');
}

String _read(String path) {
  final f = File(path);
  if (!f.existsSync()) {
    stderr.writeln('Không thấy file $path');
    exit(66);
  }
  return f.readAsStringSync();
}
