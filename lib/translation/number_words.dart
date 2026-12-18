/// Bớt báo nhầm "số không khớp" (bản 5.29).
///
/// checkNumbers của translator_core chỉ so chữ số với chữ số. Trong hội thoại, bản dịch hay viết số nhỏ bằng chữ:
/// "수프 2개" → "hai suất súp", "5 o'clock" → "다섯 시". Nhật ký thật 29/11: cả 4 lần báo lệch đều là báo nhầm kiểu này.
/// Chỉ bỏ báo khi bản dịch có ĐÚNG từ chỉ con số đó; số lớn (từ 100) vẫn phải là chữ số.
library;

import 'package:translator_core/translator_core.dart';

const List<String> _viOnes = ['', 'một', 'hai', 'ba', 'bốn', 'năm', 'sáu', 'bảy', 'tám', 'chín'];
const List<String> _koSino = ['', '일', '이', '삼', '사', '오', '육', '칠', '팔', '구'];
const List<String> _koNative = ['', '하나', '둘', '셋', '넷', '다섯', '여섯', '일곱', '여덟', '아홉'];
const List<String> _koNativeShort = ['', '한', '두', '세', '네', '다섯', '여섯', '일곱', '여덟', '아홉'];
const List<String> _koTens = ['', '열', '스물', '서른', '마흔', '쉰', '예순', '일흔', '여든', '아흔'];

/// Các cách viết số [n] (1–99) bằng chữ tiếng Việt.
Set<String> vietnameseNumberWords(int n) {
  if (n < 1 || n > 99) return const {};
  if (n < 10) return {_viOnes[n], if (n == 2) 'nhì', if (n == 4) 'tư'};
  final t = n ~/ 10;
  final o = n % 10;
  final head = t == 1 ? 'mười' : '${_viOnes[t]} mươi';
  if (o == 0) return {head};
  return {
    '$head ${_viOnes[o]}',
    if (o == 1 && t > 1) '$head mốt',
    if (o == 4 && t > 1) '$head tư',
    if (o == 5) '$head lăm',
    if (o == 5) '$head nhăm',
  };
}

/// Các cách viết số [n] (1–99) bằng chữ tiếng Hàn (Hán Hàn và thuần Hàn).
Set<String> koreanNumberWords(int n) {
  if (n < 1 || n > 99) return const {};
  final t = n ~/ 10;
  final o = n % 10;
  return {
    '${t == 0 ? '' : t == 1 ? '십' : '${_koSino[t]}십'}${_koSino[o]}',
    '${_koTens[t]}${_koNative[o]}',
    '${_koTens[t]}${_koNativeShort[o]}',
    if (n == 20) '스무',
  }..remove('');
}

final RegExp _token = RegExp(r'[\p{L}\p{N}]+', unicode: true);
final RegExp _digits = RegExp(r'^\p{N}+$', unicode: true);

/// Cách viết bằng chữ → con số (1–99), dựng một lần.
final Map<String, int> _viForms = {
  for (var n = 1; n <= 99; n++)
    for (final w in vietnameseNumberWords(n)) w: n,
};
final Map<String, int> _koForms = {
  for (var n = 1; n <= 99; n++)
    for (final w in koreanNumberWords(n)) w: n,
};

/// Từ đứng ngay sau thì số trước đó chỉ là một phần của số lớn hơn ("hai mươi", "hai trăm", "mười lăm").
const Set<String> _viContinues = {'mươi', 'mười', 'trăm', 'nghìn', 'ngàn', 'triệu', 'tỷ', 'tỉ', 'linh', 'lẻ', 'mốt', 'lăm', 'nhăm', 'rưỡi'};

/// "năm" đứng trước các từ này là "năm (thời gian)", không phải số 5: năm nay, năm sau…
const Set<String> _viYearWords = {'nay', 'ngoái', 'sau', 'trước', 'tới', 'qua', 'kia', 'rồi', 'học', 'mới', 'ấy', 'đó', 'này'};

/// Chữ số Hàn đứng ngay sau thì số trước đó là một phần của số lớn hơn ("이십만", "스물다섯" đã khớp dài hơn).
const String _koBigUnits = '백천만억조';

/// Các con số 1–99 viết bằng chữ trong [text] (một số có thể lặp lại). Đọc trọn cụm số: "hai mươi" là 20, không phải 2;
/// "năm" sau một con số ("một năm") hoặc trước "nay/sau…" là danh từ, không phải 5.
List<int> spokenNumbers(String text, String lang) {
  final lower = text.toLowerCase();
  if (lang == 'vi') {
    final words = [for (final m in _token.allMatches(lower)) m.group(0)!];
    final out = <int>[];
    for (var i = 0; i < words.length; i++) {
      for (var len = 1; len <= 3 && i + len <= words.length; len++) {
        final n = _viForms[words.sublist(i, i + len).join(' ')];
        if (n == null) continue;
        final next = i + len < words.length ? words[i + len] : null;
        if (next != null && _viContinues.contains(next)) continue;
        if (len == 1 && words[i] == 'năm') {
          final prev = i > 0 ? words[i - 1] : null;
          if (prev != null && (_digits.hasMatch(prev) || _viForms.containsKey(prev) || _viContinues.contains(prev))) continue;
          if (next != null && _viYearWords.contains(next)) continue;
        }
        out.add(n);
      }
    }
    return out;
  }
  if (lang != 'ko') return const [];
  final out = <int>[];
  for (var i = 0; i < lower.length; i++) {
    if (i > 0 && _letterOrDigit.hasMatch(lower[i - 1])) continue;
    // Cách viết dài nhất bắt đầu ở đây ("스물다섯" chứ không phải "스물")
    String? best;
    for (final w in _koForms.keys) {
      if (lower.startsWith(w, i) && (best == null || w.length > best.length)) best = w;
    }
    if (best == null) continue;
    final rest = lower.substring(i + best.length);
    if (rest.isNotEmpty && _koBigUnits.contains(rest[0])) continue;
    // Âm tiết Hàn một chữ ("이", "일", "네"…) có trong rất nhiều từ khác → chỉ nhận khi ngay sau là từ đếm quen thuộc
    if (best.length == 1 && !_koCounter.hasMatch(rest)) continue;
    out.add(_koForms[best]!);
  }
  return out;
}

final RegExp _letterOrDigit = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// Âm tiết Hàn một chữ ("이", "일", "네"…) có trong rất nhiều từ khác → chỉ nhận khi đứng đầu một từ và ngay sau nó là
/// từ đếm quen thuộc ("두 명", "세 시", "이 층").
final RegExp _koCounter = RegExp(r'^ ?(개|명|시|분|번|잔|병|장|권|살|달|일|월|층|호|원|인분|그릇|마리|대|주|년|가지|곳|사람|시간|번째|째)');

/// Như [checkNumbers] nhưng số 1–99 viết bằng chữ trong bản dịch cũng tính là khớp. Mỗi số viết bằng chữ chỉ khớp
/// với một con số ở câu gốc.
NumberCheckResult checkNumbersSpoken(String sourceText, String sourceLang, String targetText, String targetLang) {
  final r = checkNumbers(sourceText, sourceLang, targetText, targetLang);
  if (r.ok || (targetLang != 'vi' && targetLang != 'ko')) return r;
  final spoken = spokenNumbers(targetText, targetLang);
  final missing = [
    for (final m in r.missingInTarget)
      if (!m.values.any((v) => v.isFinite && v == v.roundToDouble() && spoken.remove(v.toInt()))) m,
  ];
  if (missing.length == r.missingInTarget.length) return r;
  return NumberCheckResult(
    ok: missing.isEmpty,
    sourceNumbers: r.sourceNumbers,
    targetNumbers: r.targetNumbers,
    missingInTarget: missing,
    unmatchedTarget: missing.isEmpty ? const [] : r.unmatchedTarget,
  );
}
