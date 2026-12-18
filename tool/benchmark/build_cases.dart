/// Dựng file câu thử từ nhật ký thật.
///
///   dart run tool/benchmark/build_cases.dart [file hoặc thư mục nhật ký]... [--out tool/benchmark/data/cases.jsonl]
///
/// Nhận file "kovi_nhat_ky_*.txt" (Gửi nhật ký hỗ trợ) hoặc "metrics_*.jsonl". Câu trùng giữa các file chỉ lấy một lần.
library;

import 'dart:convert';
import 'dart:io';

import 'bench_lib.dart';

void main(List<String> args) {
  var out = 'tool/benchmark/data/cases.jsonl';
  final inputs = <String>[];
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--out' && i + 1 < args.length) {
      out = args[++i];
    } else {
      inputs.add(args[i]);
    }
  }
  if (inputs.isEmpty) {
    stderr.writeln('Cách dùng: dart run tool/benchmark/build_cases.dart <nhật ký hoặc thư mục>... [--out file.jsonl]');
    exit(64);
  }
  final files = <String, String>{};
  for (final p in inputs) {
    final entity = FileSystemEntity.typeSync(p);
    final list = entity == FileSystemEntityType.directory
        ? Directory(p).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.txt') || f.path.endsWith('.jsonl'))
        : [File(p)];
    for (final f in list) {
      files[f.path] = f.readAsStringSync();
    }
  }
  final cases = casesFromLogs(files);
  File(out).parent.createSync(recursive: true);
  File(out).writeAsStringSync(cases.map((c) => jsonEncode(c.toJson())).join('\n') + (cases.isEmpty ? '' : '\n'));
  final sessions = cases.map((c) => c.session).toSet();
  final tags = <String, int>{};
  for (final c in cases) {
    for (final t in c.tags) {
      tags[t] = (tags[t] ?? 0) + 1;
    }
  }
  stdout.writeln('${files.length} file → ${cases.length} câu, ${sessions.length} phiên → $out');
  stdout.writeln('Nhãn tự gắn: ${tags.entries.map((e) => '${e.key} ${e.value}').join(', ')}');
}
