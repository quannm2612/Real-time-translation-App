/// Các hàm mô phỏng đúng hành vi của Python mà bản Windows đang dùng.
///
/// Dart và Python khác nhau ở vài chỗ nhỏ nhưng ảnh hưởng tới kết quả:
/// - Tập ký tự khoảng trắng của `str.split()` / `strip()` / `\s` trong Python khác với
///   `String.trim()` / `\s` của Dart (Python có 0x1C–0x1F và 0x85, không có 0xFEFF).
/// - `\w` và `\d` trong Python nhận toàn bộ chữ và số Unicode; trong Dart chỉ nhận ASCII.
/// - `json.dumps` và `repr(float)` của Python có định dạng riêng.
/// Gom hết vào đây để mọi module dùng chung một cách hiểu.
library;

/// Lớp ký tự khoảng trắng theo đúng `str.isspace()` của Python, dùng bên trong `[...]` của RegExp.
const String pyWhitespaceClass =
    r'\t\n\x0B\f\r\x1C-\x1F \x85\xA0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000';

bool isPyWhitespace(int c) =>
    (c >= 0x09 && c <= 0x0D) ||
    (c >= 0x1C && c <= 0x20) ||
    c == 0x85 ||
    c == 0xA0 ||
    c == 0x1680 ||
    (c >= 0x2000 && c <= 0x200A) ||
    c == 0x2028 ||
    c == 0x2029 ||
    c == 0x202F ||
    c == 0x205F ||
    c == 0x3000;

final RegExp _alnumCharRe = RegExp(r'^[\p{L}\p{N}]$', unicode: true);

/// `ch.isalnum()` của Python cho một code point.
bool isPyAlnum(int codePoint) => _alnumCharRe.hasMatch(String.fromCharCode(codePoint));

// ---------- str.lower() của Python ----------
// toLowerCase() của Dart khác Python ở 3 ký tự (đã kiểm tra bằng test đối chiếu):
// İ (U+0130) → Python "i̇" (2 ký tự); Σ cuối từ → Python "ς"; Ϳ (U+037F) Dart không đổi.
const Set<int> _midLetterChars = {
  0x27, 0x2E, 0x3A, 0xB7, 0x387, 0x55F, 0x5F4, 0x2018, 0x2019,
  0x2024, 0x2027, 0xFE13, 0xFE52, 0xFE55, 0xFF07, 0xFF0E, 0xFF1A,
};
final RegExp _caseIgnorableCatRe = RegExp(r'^[\p{Mn}\p{Me}\p{Cf}\p{Lm}\p{Sk}]$', unicode: true);
final RegExp _titlecaseRe = RegExp(r'^\p{Lt}$', unicode: true);

bool _isCaseIgnorable(int r) =>
    _midLetterChars.contains(r) || _caseIgnorableCatRe.hasMatch(String.fromCharCode(r));

bool _isCased(int r) {
  final c = String.fromCharCode(r);
  return c.toLowerCase() != c || c.toUpperCase() != c || _titlecaseRe.hasMatch(c);
}

/// Quy tắc Final_Sigma của Unicode, giống hàm handle_capital_sigma của CPython.
bool _isFinalSigma(List<int> runes, int i) {
  var j = i - 1;
  while (j >= 0 && _isCaseIgnorable(runes[j])) {
    j--;
  }
  if (j < 0 || !_isCased(runes[j])) return false;
  j = i + 1;
  while (j < runes.length && _isCaseIgnorable(runes[j])) {
    j++;
  }
  return j == runes.length || !_isCased(runes[j]);
}

/// `text.lower()` của Python.
String pyLower(String s) {
  var special = false;
  for (final cu in s.codeUnits) {
    if (cu == 0x0130 || cu == 0x03A3 || cu == 0x037F) {
      special = true;
      break;
    }
  }
  if (!special) return s.toLowerCase();
  final runes = s.runes.toList();
  final b = StringBuffer();
  for (var i = 0; i < runes.length; i++) {
    final r = runes[i];
    if (r == 0x0130) {
      b.write('i\u0307');
    } else if (r == 0x037F) {
      b.writeCharCode(0x03F3);
    } else if (r == 0x03A3) {
      b.writeCharCode(_isFinalSigma(runes, i) ? 0x03C2 : 0x03C3);
    } else {
      b.write(String.fromCharCode(r).toLowerCase());
    }
  }
  return b.toString();
}

/// `any(ch.isalnum() for ch in text)`
bool anyPyAlnum(String text) {
  for (final r in text.runes) {
    if (isPyAlnum(r)) return true;
  }
  return false;
}

/// `sum(ch.isalnum() for ch in text)`
int countPyAlnum(String text) {
  var n = 0;
  for (final r in text.runes) {
    if (isPyAlnum(r)) n++;
  }
  return n;
}

/// `text.split()` của Python (tách theo khoảng trắng, bỏ phần rỗng).
List<String> pySplit(String s) {
  final out = <String>[];
  int? start;
  for (var i = 0; i < s.length; i++) {
    if (isPyWhitespace(s.codeUnitAt(i))) {
      if (start != null) {
        out.add(s.substring(start, i));
        start = null;
      }
    } else {
      start ??= i;
    }
  }
  if (start != null) out.add(s.substring(start));
  return out;
}

/// `text.strip()` của Python.
String pyStrip(String s) {
  var a = 0;
  var b = s.length;
  while (a < b && isPyWhitespace(s.codeUnitAt(a))) {
    a++;
  }
  while (b > a && isPyWhitespace(s.codeUnitAt(b - 1))) {
    b--;
  }
  return s.substring(a, b);
}

/// `text.rstrip()` của Python.
String pyRstrip(String s) {
  var b = s.length;
  while (b > 0 && isPyWhitespace(s.codeUnitAt(b - 1))) {
    b--;
  }
  return s.substring(0, b);
}

/// `text.rstrip(chars)` của Python (chars chỉ gồm ký tự BMP).
String pyRstripChars(String s, String chars) {
  var b = s.length;
  while (b > 0 && chars.contains(s[b - 1])) {
    b--;
  }
  return s.substring(0, b);
}

/// `text.endswith((a, b, c))` của Python.
bool endsWithAny(String s, Iterable<String> suffixes) {
  for (final x in suffixes) {
    if (s.endsWith(x)) return true;
  }
  return false;
}

/// `repr(list_of_str)` của Python cho các chuỗi đơn giản, ví dụ `['ko', 'vi']`.
String pyStrListRepr(List<String> items) => '[${items.map((e) => "'$e'").join(', ')}]';

/// `repr(float)` của Python (ví dụ 1.0 → "1.0", 1e16 → "1e+16", 1.5e-05).
String pyFloatRepr(double v) {
  if (v.isNaN) return 'nan';
  if (v.isInfinite) return v > 0 ? 'inf' : '-inf';
  if (v == 0) return v.isNegative ? '-0.0' : '0.0';
  final sign = v.isNegative ? '-' : '';
  // toStringAsExponential() không tham số cho ra số chữ số ngắn nhất, giống repr của Python.
  final expStr = v.abs().toStringAsExponential();
  final eIndex = expStr.indexOf('e');
  final digits = expStr.substring(0, eIndex).replaceAll('.', '');
  final exponent = int.parse(expStr.substring(eIndex + 1));
  if (exponent < -4 || exponent >= 16) {
    final mantissa = digits.length > 1 ? '${digits[0]}.${digits.substring(1)}' : digits;
    final expAbs = exponent.abs().toString().padLeft(2, '0');
    final expSign = exponent < 0 ? '-' : '+';
    return '$sign${mantissa}e$expSign$expAbs';
  }
  if (exponent >= 0) {
    final intLen = exponent + 1;
    if (digits.length <= intLen) {
      return '$sign${digits.padRight(intLen, '0')}.0';
    }
    return '$sign${digits.substring(0, intLen)}.${digits.substring(intLen)}';
  }
  final zeros = '0' * (-exponent - 1);
  return '${sign}0.$zeros$digits';
}

/// Chuỗi JSON theo `json.dumps(s, ensure_ascii=False)` của Python.
String pyJsonString(String s) {
  final b = StringBuffer('"');
  for (final cu in s.codeUnits) {
    if (cu == 0x22) {
      b.write(r'\"');
    } else if (cu == 0x5C) {
      b.write(r'\\');
    } else if (cu == 0x0A) {
      b.write(r'\n');
    } else if (cu == 0x0D) {
      b.write(r'\r');
    } else if (cu == 0x09) {
      b.write(r'\t');
    } else if (cu == 0x08) {
      b.write(r'\b');
    } else if (cu == 0x0C) {
      b.write(r'\f');
    } else if (cu < 0x20) {
      b.write(r'\u');
      b.write(cu.toRadixString(16).padLeft(4, '0'));
    } else {
      b.writeCharCode(cu);
    }
  }
  b.write('"');
  return b.toString();
}

/// `json.dumps(value, ensure_ascii=False)` của Python (dấu phân cách ", " và ": ").
String pyJsonDumps(Object? value) {
  if (value == null) return 'null';
  if (value is bool) return value ? 'true' : 'false';
  if (value is int) return value.toString();
  if (value is double) {
    if (value.isNaN) return 'NaN';
    if (value.isInfinite) return value > 0 ? 'Infinity' : '-Infinity';
    return pyFloatRepr(value);
  }
  if (value is String) return pyJsonString(value);
  if (value is List) return '[${value.map(pyJsonDumps).join(', ')}]';
  if (value is Map) {
    final parts = <String>[];
    value.forEach((k, v) => parts.add('${pyJsonString(k.toString())}: ${pyJsonDumps(v)}'));
    return '{${parts.join(', ')}}';
  }
  throw ArgumentError('Không chuyển được sang JSON: ${value.runtimeType}');
}

/// `time.time()` của Python: số giây (thực) kể từ 1970.
double nowSeconds() => DateTime.now().microsecondsSinceEpoch / 1e6;

/// Đổi mốc thời gian (giây) sang DateTime. Mặc định theo giờ máy; test truyền giờ UTC.
typedef DateTimeConverter = DateTime Function(double ts);

/// `time.localtime(ts)`: Python làm tròn xuống tới giây.
DateTime localDateTime(double ts) => DateTime.fromMillisecondsSinceEpoch(ts.floor() * 1000);

/// Như [localDateTime] nhưng theo giờ UTC (dùng trong test).
DateTime utcDateTime(double ts) =>
    DateTime.fromMillisecondsSinceEpoch(ts.floor() * 1000, isUtc: true);

String _p2(int n) => n.toString().padLeft(2, '0');

/// strftime với các mẫu đang dùng: %Y %m %d %H %M %S.
String pyStrftime(String pattern, DateTime t) {
  final b = StringBuffer();
  var i = 0;
  while (i < pattern.length) {
    final c = pattern[i];
    if (c != '%' || i + 1 >= pattern.length) {
      b.write(c);
      i++;
      continue;
    }
    final code = pattern[i + 1];
    i += 2;
    if (code == 'Y') {
      b.write(t.year.toString().padLeft(4, '0'));
    } else if (code == 'm') {
      b.write(_p2(t.month));
    } else if (code == 'd') {
      b.write(_p2(t.day));
    } else if (code == 'H') {
      b.write(_p2(t.hour));
    } else if (code == 'M') {
      b.write(_p2(t.minute));
    } else if (code == 'S') {
      b.write(_p2(t.second));
    } else if (code == '%') {
      b.write('%');
    } else {
      b.write('%$code');
    }
  }
  return b.toString();
}

/// Nơi nhận log kỹ thuật của phần lõi. App gán hàm này để đưa log vào logcat hoặc file.
void Function(String level, String message) coreLog = (level, message) {};
