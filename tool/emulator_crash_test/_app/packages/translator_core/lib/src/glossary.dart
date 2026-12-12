/// Nạp và tra cứu file từ khóa glossary.csv (3 cột: ko, vi, ghi_chu). Chuyển từ src/glossary.py.
///
/// - Chấp nhận file lưu từ Excel (UTF-8 có BOM).
/// - Báo lỗi kèm số dòng khi thiếu cột, dòng thiếu dữ liệu, hoặc thuật ngữ trùng.
/// - Dùng ở 2 nơi: danh sách từ khóa cho Soniox (context.terms) và
///   các cặp từ khóa xuất hiện trong câu cho prompt dịch của Claude.
library;

import 'dart:convert';
import 'dart:io';

import 'py_compat.dart';
import 'py_csv.dart';

const List<String> requiredColumns = ['ko', 'vi'];

/// Giới hạn an toàn cho Soniox: tổng số ký tự từ khóa gửi đi.
const int maxSttTermsChars = 12000;

class GlossaryEntry {
  final String ko;
  final String vi;
  final String note;
  final int line;

  const GlossaryEntry(this.ko, this.vi, {this.note = '', this.line = 0});

  String term(String lang) => lang == 'ko' ? ko : vi;

  @override
  bool operator ==(Object other) =>
      other is GlossaryEntry && other.ko == ko && other.vi == vi && other.note == note && other.line == line;

  @override
  int get hashCode => Object.hash(ko, vi, note, line);

  @override
  String toString() => 'GlossaryEntry($ko → $vi, dòng $line)';
}

final RegExp _wsRunRe = RegExp('[$pyWhitespaceClass]+');
final RegExp _nonWordRe = RegExp('[^\\p{L}\\p{N}_$pyWhitespaceClass]', unicode: true);

/// Chuẩn hóa để so khớp: chữ thường, gộp khoảng trắng; tiếng Hàn bỏ hẳn khoảng trắng
/// (STT có thể viết '삼성 전자' hoặc '삼성전자').
String normalizeTerm(String text, String lang) {
  final lower = pyLower(text);
  if (lang == 'ko') return lower.replaceAll(_wsRunRe, '');
  return ' ${pyStrip(lower.replaceAll(_wsRunRe, ' '))} ';
}

/// ' từ1 từ2 ... ' — chữ thường, bỏ dấu câu, gộp khoảng trắng, có dấu cách ở hai đầu.
String wordString(String text) {
  final cleaned = pyLower(text).replaceAll(_nonWordRe, ' ');
  return ' ${pySplit(cleaned).join(' ')} ';
}

class Glossary {
  final List<GlossaryEntry> entries;

  const Glossary(this.entries);

  int get length => entries.length;

  /// Danh sách từ khóa cho STT theo ngôn ngữ của luồng (không trùng, có giới hạn độ dài).
  List<String> sttTerms(List<String> languages) {
    final terms = <String>[];
    final seen = <String>{};
    var total = 0;
    for (final entry in entries) {
      for (final lang in languages) {
        final term = pyStrip(entry.term(lang));
        if (term.isEmpty || seen.contains(term)) continue;
        final len = term.runes.length;
        if (total + len > maxSttTermsChars) {
          coreLog('WARNING', 'File từ khóa quá dài cho Soniox: chỉ gửi ${terms.length} từ khóa đầu tiên.');
          return terms;
        }
        seen.add(term);
        terms.add(term);
        total += len;
      }
    }
    return terms;
  }

  /// Các cặp từ khóa có thuật ngữ nguồn xuất hiện trong câu (để đưa vào prompt dịch).
  List<GlossaryEntry> findInText(String text, String sourceLang) {
    if (sourceLang == 'ko') {
      final haystack = normalizeTerm(text, 'ko');
      return [
        for (final e in entries)
          if (normalizeTerm(e.ko, 'ko').isNotEmpty && haystack.contains(normalizeTerm(e.ko, 'ko'))) e,
      ];
    }
    // Tiếng Việt: so khớp trọn từ để 'an' không khớp nhầm trong 'bàn'
    final haystack = wordString(text);
    final found = <GlossaryEntry>[];
    for (final entry in entries) {
      final needle = wordString(entry.vi);
      if (pyStrip(needle).isNotEmpty && haystack.contains(needle)) found.add(entry);
    }
    return found;
  }
}

/// Đọc file từ khóa. Trả về (Glossary, danh sách cảnh báo).
/// File không tồn tại → glossary rỗng kèm cảnh báo, app vẫn chạy.
(Glossary, List<String>) loadGlossary(String path) {
  final file = File(path);
  if (!file.existsSync()) {
    return (const Glossary([]), ['Không tìm thấy file từ khóa $path — chạy không có từ khóa.']);
  }
  List<int>? bytes;
  Object? readError;
  try {
    bytes = file.readAsBytesSync();
  } catch (err) {
    readError = err;
  }
  if (bytes == null) {
    return (const Glossary([]), ['Lỗi đọc file từ khóa: $readError']);
  }
  return parseGlossaryBytes(bytes);
}

/// Đọc nội dung file từ khóa dạng byte (UTF-8, có hoặc không có BOM).
(Glossary, List<String>) parseGlossaryBytes(List<int> bytes) {
  String content;
  try {
    content = utf8.decode(bytes);
  } on FormatException {
    return (const Glossary([]), ["File từ khóa không phải UTF-8. Trong Excel hãy lưu dạng 'CSV UTF-8'."]);
  }
  if (content.startsWith('\uFEFF')) content = content.substring(1);
  return parseGlossaryText(content);
}

/// Đọc nội dung file từ khóa đã giải mã.
(Glossary, List<String>) parseGlossaryText(String content) {
  final warnings = <String>[];
  final entries = <GlossaryEntry>[];
  final seen = <(String, String), int>{};
  try {
    final records = readPyCsv(content).iterator;
    final fieldnames = records.moveNext() ? records.current : const <String>[];
    final header = [for (final h in fieldnames) pyLower(pyStrip(h))];
    final missing = [for (final c in requiredColumns) if (!header.contains(c)) c];
    if (missing.isNotEmpty) {
      warnings.add('File từ khóa thiếu cột ${pyStrListRepr(missing)}. Dòng đầu phải là: ko,vi,ghi_chu');
      return (const Glossary([]), warnings);
    }

    var lineNo = 1;
    while (records.moveNext()) {
      final row = records.current;
      if (row.isEmpty) continue; // csv.DictReader bỏ qua bản ghi rỗng và không đếm nó
      lineNo++;
      // Giống dict(zip(header, row)) + giá trị None cho cột thiếu của csv.DictReader
      final d = <String, String?>{};
      final n = header.length < row.length ? header.length : row.length;
      for (var i = 0; i < n; i++) {
        d[header[i]] = row[i];
      }
      if (header.length > row.length) {
        for (final key in header.sublist(row.length)) {
          d[key] = null;
        }
      }
      final ko = pyStrip(d['ko'] ?? '');
      final vi = pyStrip(d['vi'] ?? '');
      final note = pyStrip(d['ghi_chu'] ?? '');
      if (ko.isEmpty && vi.isEmpty) continue; // dòng trống
      if (ko.isEmpty || vi.isEmpty) {
        warnings.add('Dòng $lineNo: thiếu ${ko.isEmpty ? 'ko' : 'vi'} — bỏ qua dòng này.');
        continue;
      }
      for (final (lang, term) in [('ko', ko), ('vi', vi)]) {
        final key = (lang, normalizeTerm(term, lang));
        final previous = seen[key];
        if (previous != null) {
          warnings.add("Dòng $lineNo: '$term' trùng với dòng $previous — kiểm tra lại.");
        } else {
          seen[key] = lineNo;
        }
      }
      entries.add(GlossaryEntry(ko, vi, note: note, line: lineNo));
    }
  } on PyCsvError catch (err) {
    warnings.add('Lỗi đọc file từ khóa: ${err.message}');
    return (const Glossary([]), warnings);
  }

  return (Glossary(entries), warnings);
}
