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

final RegExp _letter = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// Âm tiết Hàn một chữ ("이", "일", "네"…) có trong rất nhiều từ khác → chỉ nhận khi đứng đầu một từ và ngay sau nó là
/// từ đếm quen thuộc ("두 명", "세 시", "이 층").
final RegExp _koCounter = RegExp(r'^ ?(개|명|시|분|번|잔|병|장|권|살|달|일|월|층|호|원|인분|그릇|마리|대|주|년|가지|곳|사람|시간|번째|째)');

/// "두", "세" đứng riêng trước một danh từ gần như luôn là số ("두 기기"), khác với "한", "네", "이"…
const Set<String> _koOnlyNumber = {'두', '세'};
final RegExp _koNoun = RegExp('^ [가-힣]');

final RegExp _dotGroups = RegExp(r'(?<![\d.,])\d{1,3}(?:\.\d{3})+(?![\d]|[.,]\d)');

/// Số viết kiểu Việt trong bản tiếng Hàn → kiểu Hàn: "1.322.400" → "1,322,400" (người Hàn và giọng đọc hiểu dấu chấm là
/// thập phân). Chỉ một nhóm ("18.400") thì chỉ đổi khi câu gốc tiếng Việt viết y như vậy.
String localThousands(String text, String source, String targetLang) {
  if (targetLang != 'ko' || !text.contains('.')) return text;
  return text.replaceAllMapped(_dotGroups, (m) {
    final n = m.group(0)!;
    return '.'.allMatches(n).length > 1 || source.contains(n) ? n.replaceAll('.', ',') : n;
  });
}

bool _containsWord(String text, String word, String lang) {
  var from = 0;
  while (true) {
    final i = text.indexOf(word, from);
    if (i < 0) return false;
    final before = i == 0 || !_letter.hasMatch(text[i - 1]);
    final rest = text.substring(i + word.length);
    if (before) {
      if (lang == 'vi') {
        if (rest.isEmpty || !_letter.hasMatch(rest[0])) return true;
      } else if (word.length > 1 || _koCounter.hasMatch(rest) || (_koOnlyNumber.contains(word) && _koNoun.hasMatch(rest))) {
        return true;
      }
    }
    from = i + 1;
  }
}

/// Như [checkNumbers] nhưng số 1–99 viết bằng chữ trong bản dịch cũng tính là khớp.
NumberCheckResult checkNumbersSpoken(String sourceText, String sourceLang, String targetText, String targetLang) {
  final r = checkNumbers(sourceText, sourceLang, targetText, targetLang);
  if (r.ok || (targetLang != 'vi' && targetLang != 'ko')) return r;
  final target = targetText.toLowerCase();
  final missing = [
    for (final m in r.missingInTarget)
      if (!m.values.any((v) {
        if (!v.isFinite || v != v.roundToDouble()) return false;
        final words = targetLang == 'vi' ? vietnameseNumberWords(v.toInt()) : koreanNumberWords(v.toInt());
        return words.any((w) => _containsWord(target, w, targetLang));
      }))
        m,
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
