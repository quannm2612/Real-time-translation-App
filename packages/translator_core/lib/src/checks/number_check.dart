/// NumberCheck: đối chiếu con số giữa câu gốc và bản dịch (chuyển từ src/checks/number_check.py).
///
/// Xử lý:
/// 1. Chữ số Ả Rập, với quy ước dấu phân cách khác nhau:
///    - Tiếng Việt: dấu chấm phân cách hàng nghìn, dấu phẩy là thập phân (1.000 = một nghìn)
///    - Tiếng Hàn / tiếng Anh: ngược lại (1,000 = một nghìn; 1.5 = một phẩy năm)
///    Khi không chắc ("1,000" hoặc "1.000"), giữ CẢ HAI cách hiểu.
/// 2. Đơn vị số lớn: tiếng Hàn 십/백/천 + 만/억/조, tiếng Việt trăm/nghìn/ngàn/triệu/tỷ/tỉ (+ "rưỡi").
/// 3. Phần trăm: con số đứng trước %, 퍼센트, "phần trăm" được so như số thường.
///
/// Ngoài phạm vi: số viết hoàn toàn bằng chữ (삼천, ba nghìn), ngày tháng dạng chữ, số âm.
///
/// CHỈ gắn cờ khi một con số ở câu gốc không tìm thấy trong bản dịch.
///
/// Khác Python duy nhất ở vị trí (start, end): Dart đếm theo đơn vị UTF-16, đúng với cách
/// Flutter tô màu chữ. Với chữ Hàn, chữ Việt và chữ số, hai cách đếm cho cùng kết quả.
library;

import '../py_compat.dart';

final RegExp _digitRe = RegExp(r'\p{Nd}+(?:[.,]\p{Nd}+)*', unicode: true);
final RegExp _numberAfterSpaceRe =
    RegExp('[$pyWhitespaceClass]*(\\p{Nd}+(?:[.,]\\p{Nd}+)*)', unicode: true);
final RegExp _viUnitRe = RegExp(
  '[$pyWhitespaceClass]*(trăm|nghìn|ngàn|triệu|tỷ|tỉ)(?![\\p{L}\\p{N}_])',
  unicode: true,
  caseSensitive: false,
);
final RegExp _viGrouped = RegExp(r'^[0-9]{1,3}(\.[0-9]{3})+$');
final RegExp _viHalfRe = RegExp(
  '[$pyWhitespaceClass]*rưỡi(?![\\p{L}\\p{N}_])',
  unicode: true,
  caseSensitive: false,
);

final RegExp _enUnitRe = RegExp(
  '[$pyWhitespaceClass]*(hundred|thousand|k|million|mn|billion|bn|trillion|tn)(?![\\p{L}\\p{N}_])',
  unicode: true,
  caseSensitive: false,
);

const Map<String, int> _enUnits = {
  'hundred': 100,
  'thousand': 1000,
  'k': 1000,
  'million': 1000000,
  'mn': 1000000,
  'billion': 1000000000,
  'bn': 1000000000,
  'trillion': 1000000000000,
  'tn': 1000000000000,
};

const Map<String, int> _koSmallUnits = {'십': 10, '백': 100, '천': 1000};
const Map<String, int> _koBigUnits = {'만': 10000, '억': 100000000, '조': 1000000000000};
const Map<String, int> _viUnits = {
  'trăm': 100,
  'nghìn': 1000,
  'ngàn': 1000,
  'triệu': 1000000,
  'tỷ': 1000000000,
  'tỉ': 1000000000,
};

/// Chuỗi số có dấu phân cách không đọc được (ví dụ "1,2.3,4") → NaN: không khớp với số nào,
/// nên con số đó được gắn cờ để người dùng tự kiểm tra, thay vì làm app báo lỗi.
const double _unparseable = double.nan;

class NumberMention {
  final String text;
  final int start;
  final int end;
  final Set<double> values;

  const NumberMention(this.text, this.start, this.end, this.values);

  @override
  String toString() => 'NumberMention("$text", $start-$end, $values)';
}

class NumberCheckResult {
  final bool ok;
  final List<NumberMention> sourceNumbers;
  final List<NumberMention> targetNumbers;
  final List<NumberMention> missingInTarget;
  final List<NumberMention> unmatchedTarget;

  const NumberCheckResult({
    required this.ok,
    this.sourceNumbers = const [],
    this.targetNumbers = const [],
    this.missingInTarget = const [],
    this.unmatchedTarget = const [],
  });

  String? get reason {
    if (ok) return null;
    final missing = missingInTarget.map((m) => m.text).join(', ');
    return 'Con số không khớp giữa câu gốc và bản dịch: $missing';
  }
}

// ---------- Chữ số Unicode → ASCII (Python float() nhận mọi chữ số Unicode) ----------
final RegExp _ndCharRe = RegExp(r'^\p{Nd}$', unicode: true);

bool _isNd(int cp) => _ndCharRe.hasMatch(String.fromCharCode(cp));

int _digitValue(int cp) {
  if (cp >= 0x30 && cp <= 0x39) return cp - 0x30;
  // Unicode bảo đảm chữ số thập phân luôn nằm thành dãy liên tiếp 0..9.
  var start = cp;
  while (start > 0 && _isNd(start - 1)) {
    start--;
  }
  return (cp - start) % 10;
}

String _asciiDigits(String s) {
  var allAscii = true;
  for (final cu in s.codeUnits) {
    if (cu > 0x7F) {
      allAscii = false;
      break;
    }
  }
  if (allAscii) return s;
  final b = StringBuffer();
  for (final r in s.runes) {
    if (r == 0x2C || r == 0x2E || (r >= 0x30 && r <= 0x39)) {
      b.writeCharCode(r);
    } else {
      b.writeCharCode(0x30 + _digitValue(r));
    }
  }
  return b.toString();
}

/// Đổi chuỗi chữ số thành tập các giá trị có thể (xem quy ước ở đầu file).
Set<double> parseDigitLiteral(String literal, {bool preferThousands = false}) {
  final lit = _asciiDigits(literal);
  final hasComma = lit.contains(',');
  final hasDot = lit.contains('.');
  if (!hasComma && !hasDot) return {double.parse(lit)};

  if (hasComma && hasDot) {
    // Dấu xuất hiện sau cùng là dấu thập phân
    final decimalSep = lit.lastIndexOf(',') > lit.lastIndexOf('.') ? ',' : '.';
    final thousandsSep = decimalSep == ',' ? '.' : ',';
    final cleaned = lit.replaceAll(thousandsSep, '').replaceAll(decimalSep, '.');
    final v = double.tryParse(cleaned);
    return v == null ? <double>{} : {v};
  }

  final sep = hasComma ? ',' : '.';
  final parts = lit.split(sep);
  if (parts.length > 2) {
    // Lặp lại nhiều lần → chắc chắn là phân cách hàng nghìn
    return {double.parse(parts.join())};
  }

  final integerPart = parts[0];
  final fractionPart = parts[1];
  final asDecimal = double.parse('$integerPart.$fractionPart');
  if (fractionPart.length == 3) {
    final asThousands = double.parse(integerPart + fractionPart);
    if (preferThousands) return {asThousands};
    return {asThousands, asDecimal};
  }
  return {asDecimal};
}

double _maxOrUnparseable(Set<double> values) {
  if (values.isEmpty) return _unparseable;
  var best = values.first;
  for (final v in values) {
    if (v > best) best = v;
  }
  return best;
}

Match? _searchFrom(RegExp re, String text, int pos) {
  final it = re.allMatches(text, pos).iterator;
  return it.moveNext() ? it.current : null;
}

int _skipSpace(String text, int pos) =>
    (pos < text.length && text[pos] == ' ') ? pos + 1 : pos;

List<NumberMention> _scanKorean(String text) {
  final mentions = <NumberMention>[];
  var pos = 0;
  while (true) {
    final m = _searchFrom(_digitRe, text, pos);
    if (m == null) break;
    final start = m.start;
    pos = m.end;
    final literal = m.group(0)!;
    var hasUnit = false;
    var total = 0.0;
    var smallAcc = 0.0;
    var current = literal;
    while (true) {
      // Đơn vị nhỏ (십/백/천), có thể nối tiếp: 3천5백
      var nxt = _skipSpace(text, pos);
      final value = _maxOrUnparseable(parseDigitLiteral(current, preferThousands: true));
      final smallUnit = nxt < text.length ? _koSmallUnits[text[nxt]] : null;
      if (smallUnit != null) {
        smallAcc += value * smallUnit;
        hasUnit = true;
        pos = nxt + 1;
        // (Python còn kiểm tra ký tự đó không phải 만/억/조 — luôn đúng khi đã khớp chữ số.)
        final nm = _digitRe.matchAsPrefix(text, _skipSpace(text, pos));
        if (nm != null) {
          current = nm.group(0)!;
          pos = nm.end;
          continue;
        }
      } else {
        smallAcc += value;
      }

      // Đơn vị lớn (만/억/조)
      nxt = _skipSpace(text, pos);
      final bigUnit = nxt < text.length ? _koBigUnits[text[nxt]] : null;
      if (bigUnit != null) {
        total += smallAcc * bigUnit;
        smallAcc = 0.0;
        hasUnit = true;
        pos = nxt + 1;
        final nm = _digitRe.matchAsPrefix(text, _skipSpace(text, pos));
        if (nm != null) {
          current = nm.group(0)!;
          pos = nm.end;
          continue;
        }
      }
      break;
    }
    total += smallAcc;

    final values = hasUnit ? <double>{total} : parseDigitLiteral(literal);
    mentions.add(NumberMention(pyStrip(text.substring(start, pos)), start, pos, values));
  }
  return mentions;
}

List<NumberMention> _scanVietnamese(String text) => _scanWithWordUnits(text, _viUnitRe, _viUnits, _viHalfRe);

/// Tiếng Anh: "1.5 million", "3 billion 200 million", "2,500", "50k". (Không có trong bản Python.)
List<NumberMention> _scanEnglish(String text) => _scanWithWordUnits(text, _enUnitRe, _enUnits, null);

List<NumberMention> _scanWithWordUnits(String text, RegExp unitRe, Map<String, int> units, RegExp? halfRe) {
  final mentions = <NumberMention>[];
  var pos = 0;
  while (true) {
    final m = _searchFrom(_digitRe, text, pos);
    if (m == null) break;
    final start = m.start;
    pos = m.end;
    final literal = m.group(0)!;
    final groups = <(double, double)>[]; // (giá trị nhóm, hệ số nhân của nhóm)
    String? current = literal;
    while (current != null) {
      var multiplier = 1.0;
      while (true) {
        final u = unitRe.matchAsPrefix(text, pos);
        if (u == null) break;
        multiplier *= units[pyLower(u.group(1)!)]!;
        pos = u.end;
      }
      if (multiplier == 1.0 && groups.isNotEmpty) break; // số trần sau một nhóm có đơn vị → số khác
      final base = _maxOrUnparseable(parseDigitLiteral(current, preferThousands: multiplier > 1));
      var value = base * multiplier;
      final half = halfRe?.matchAsPrefix(text, pos);
      if (half != null && multiplier > 1) {
        value += 0.5 * multiplier;
        pos = half.end;
      }
      if (groups.isNotEmpty && multiplier >= groups.last.$2) break;
      groups.add((value, multiplier));
      if (multiplier == 1.0) break;
      final nm = _numberAfterSpaceRe.matchAsPrefix(text, pos);
      String? next;
      if (nm != null) {
        // Chỉ nối nhóm tiếp theo nếu nhóm đó có đơn vị nhỏ hơn (1 tỷ 200 triệu)
        final look = unitRe.matchAsPrefix(text, nm.end);
        if (look != null && units[pyLower(look.group(1)!)]! < multiplier) {
          next = nm.group(1)!;
          pos = nm.end;
        } else if (look == null && halfRe != null && _viGrouped.hasMatch(nm.group(1)!)) {
          // "1 triệu 322.400" = 1.322.400 (Soniox viết nửa chữ nửa số; không có trong bản Python)
          final rest = double.parse(nm.group(1)!.replaceAll('.', ''));
          if (rest < multiplier) {
            groups.add((rest, 1.0));
            pos = nm.end;
          }
        }
      }
      current = next;
    }

    final Set<double> values;
    if (groups.any((g) => g.$2 > 1)) {
      var sum = 0.0;
      for (final g in groups) {
        sum += g.$1;
      }
      values = {sum};
    } else {
      values = parseDigitLiteral(literal);
    }
    mentions.add(NumberMention(pyStrip(text.substring(start, pos)), start, pos, values));
  }
  return mentions;
}

/// Trích các con số trong câu theo ngôn ngữ ('ko', 'vi' hoặc 'en').
List<NumberMention> extractNumbers(String text, String lang) {
  if (text.isEmpty) return [];
  if (lang == 'ko') return _scanKorean(text);
  if (lang == 'en') return _scanEnglish(text);
  return _scanVietnamese(text);
}

bool _valuesMatch(Set<double> a, Set<double> b) {
  for (final x in a) {
    for (final y in b) {
      var scale = 1.0;
      if (x.abs() > scale) scale = x.abs();
      if (y.abs() > scale) scale = y.abs();
      if ((x - y).abs() <= 1e-9 * scale) return true;
    }
  }
  return false;
}

/// So khớp con số của câu gốc với bản dịch.
NumberCheckResult checkNumbers(
  String sourceText,
  String sourceLang,
  String targetText,
  String targetLang,
) {
  final sourceNumbers = extractNumbers(sourceText, sourceLang);
  final targetNumbers = extractNumbers(targetText, targetLang);

  final remaining = List<NumberMention>.of(targetNumbers);
  final missing = <NumberMention>[];
  for (final src in sourceNumbers) {
    final matchIndex = remaining.indexWhere((tgt) => _valuesMatch(src.values, tgt.values));
    if (matchIndex < 0) {
      missing.add(src);
    } else {
      remaining.removeAt(matchIndex);
    }
  }

  return NumberCheckResult(
    ok: missing.isEmpty,
    sourceNumbers: sourceNumbers,
    targetNumbers: targetNumbers,
    missingInTarget: missing,
    unmatchedTarget: missing.isNotEmpty ? remaining : [],
  );
}
