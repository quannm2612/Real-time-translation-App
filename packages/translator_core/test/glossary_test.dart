// Chuyển từ tests/test_glossary.py.
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:translator_core/translator_core.dart';

late Directory tmp;

String write(String content, {bool bom = false}) {
  final path = '${tmp.path}${Platform.pathSeparator}glossary.csv';
  File(path).writeAsBytesSync([if (bom) ...[0xEF, 0xBB, 0xBF], ...utf8.encode(content)]);
  return path;
}

void main() {
  setUp(() => tmp = Directory.systemTemp.createTempSync('glossary_test'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('đọc file Excel có BOM và bỏ qua dòng trống', () {
    final (glossary, warnings) =
        loadGlossary(write('ko,vi,ghi_chu\n양산,sản xuất hàng loạt,\n\n납기,thời hạn giao hàng,x\n', bom: true));
    expect(glossary.length, 2);
    expect(warnings, isEmpty);
  });

  test('cảnh báo thiếu cột và thiếu giá trị', () {
    var (glossary, warnings) = loadGlossary(write('korean,vietnamese\n양산,sản xuất\n'));
    expect(glossary.length, 0);
    expect(warnings[0], contains('thiếu cột'));
    (glossary, warnings) = loadGlossary(write('ko,vi\n양산,\n납기,thời hạn giao hàng\n'));
    expect(glossary.length, 1);
    expect(warnings[0], contains('Dòng 2'));
  });

  test('cảnh báo trùng', () {
    final (_, warnings) = loadGlossary(write('ko,vi\n양산,sản xuất hàng loạt\n양산,sản xuất đại trà\n'));
    expect(warnings.any((w) => w.contains('trùng')), isTrue);
  });

  test('thiếu file không làm app dừng', () {
    final (glossary, warnings) = loadGlossary('${tmp.path}${Platform.pathSeparator}khong_co.csv');
    expect(glossary.length, 0);
    expect(warnings, isNotEmpty);
  });

  test('tìm tiếng Hàn không phụ thuộc dấu cách', () {
    final (glossary, _) = loadGlossary(write('ko,vi\n삼성전자,Samsung Electronics\n납기,thời hạn giao hàng\n'));
    final found = glossary.findInText('삼성 전자 납기가 늦어요', 'ko');
    expect([for (final e in found) e.vi], ['Samsung Electronics', 'thời hạn giao hàng']);
  });

  test('tìm tiếng Việt chỉ khớp trọn từ', () {
    final (glossary, _) = loadGlossary(write('ko,vi\n안,an\n납기,thời hạn giao hàng\n'));
    final found = glossary.findInText('Bàn giao đúng thời hạn giao hàng.', 'vi');
    expect(found[0].ko, '납기');
    expect(found.length, 1);
  });

  test('từ khóa cho STT theo ngôn ngữ', () {
    final (glossary, _) = loadGlossary(write('ko,vi\n양산,sản xuất hàng loạt\n'));
    expect(glossary.sttTerms(['ko']), ['양산']);
    expect(glossary.sttTerms(['vi']), ['sản xuất hàng loạt']);
    expect(glossary.sttTerms(['ko', 'vi']), ['양산', 'sản xuất hàng loạt']);
  });

  test('file không phải UTF-8', () {
    final path = '${tmp.path}${Platform.pathSeparator}bad.csv';
    File(path).writeAsBytesSync([...utf8.encode('ko,vi\n'), 0xFF, ...utf8.encode('a,b\n')]);
    final (glossary, warnings) = loadGlossary(path);
    expect(glossary.length, 0);
    expect(warnings.single, contains('UTF-8'));
  });
}
