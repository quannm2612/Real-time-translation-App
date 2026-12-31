/// Chấm tỉ lệ từ sai (WER) và tỉ lệ ký tự sai (CER) của một hay nhiều kết quả nghe so với đáp án.
///
///   dart run tool/benchmark/wer.dart <dap_an.txt> <ket_qua_1.jsonl|.txt> [<ket_qua_2> …] [--show]
///
/// Đáp án: file chữ người nói đã sửa (xuống dòng tùy ý). Kết quả: file .jsonl của stt_benchmark.dart (Soniox) hoặc
/// openai_stt_benchmark.dart (OpenAI), hoặc file .txt chữ thường. Mọi file được chấm cùng một cách (stt_compare.dart),
/// nên so được với nhau; số liệu có thể lệch với bảng đo 27/12 vì cách chuẩn hóa khác. --show in kèm chữ đã nghe.
library;

import 'dart:io';

import 'stt_compare.dart';

void main(List<String> args) {
  final argv = [...args];
  final show = argv.remove('--show');
  if (argv.length < 2) {
    stderr.writeln('Cách dùng: dart run tool/benchmark/wer.dart <dap_an.txt> <ket_qua.jsonl|.txt> … [--show]');
    exit(2);
  }
  final reference = File(argv[0]).readAsStringSync();
  print('Đáp án: ${normalizeWords(reference).where((w) => w != gapToken).length} từ đã nghe rõ');
  for (final path in argv.skip(1)) {
    final raw = File(path).readAsStringSync();
    final hyp = path.endsWith('.jsonl') ? transcriptFromJsonl(raw) : raw;
    final name = path.split(Platform.pathSeparator).last;
    print('${name.padRight(40)} WER ${wordErrorRate(reference, hyp)}   CER ${charErrorRate(reference, hyp)}');
    if (show) print('  $hyp');
  }
}
