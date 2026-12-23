/// Chấm một bản dịch theo nhãn trong data/labels.jsonl.
///
/// Nhãn mỗi câu:
/// - must_any: phải có ít nhất một chuỗi trong danh sách (không phân biệt hoa thường).
/// - must_not: không được có chuỗi nào trong danh sách.
/// - Chuỗi bắt đầu bằng "re:" là biểu thức chính quy; "@toi_ko" là nhóm mẫu dựng sẵn (xem [macros]).
/// Ngoài ra, mọi câu dịch sang tiếng Việt khi xưng hô cố định (anh_em / em_anh) bị kiểm tra đại từ sai cặp
/// (tôi, tớ, cậu, bạn, tao, mày), kể cả câu không thuộc nhóm "xung_ho".
library;

/// Tên nhóm trong báo cáo, theo thứ tự hiện.
const Map<String, String> categoryNames = {
  'xung_ho': 'Xưng hô (anh/em, 오빠, 나/너)',
  'stt_loi': 'Nhận dạng giọng nói sai (không bịa nghĩa)',
  'so_lieu': 'Con số, giờ, tiền',
  'ngan': 'Câu ngắn / câu đệm',
  'thuong': 'Câu thường',
};

/// "@toi_ko": câu tiếng Việt mà "em" là người nghe → bản tiếng Hàn không được có 나/내 (người nói).
const Map<String, List<String>> macros = {
  '@toi_ko': [r're:(^|[^가-힣])(나|난|내|내가|나는|날|나를|나한테|내게|나도|나랑)(?![가-힣])'],
};

class Label {
  final String id;
  final String cat;
  final List<String> mustAny;
  final List<String> mustNot;
  final String? note;

  Label(this.id, this.cat, this.mustAny, this.mustNot, this.note);

  factory Label.fromJson(Map<String, dynamic> j) => Label(
        j['id'] as String,
        j['cat'] as String,
        [for (final s in (j['must_any'] as List? ?? const [])) s as String],
        [for (final s in (j['must_not'] as List? ?? const [])) s as String],
        j['note'] as String?,
      );
}

bool _matches(String pattern, String text) {
  if (pattern.startsWith('re:')) return RegExp(pattern.substring(3), unicode: true).hasMatch(text);
  return text.toLowerCase().contains(pattern.toLowerCase());
}

List<String> _expand(List<String> patterns) => [for (final p in patterns) ...(macros[p] ?? [p])];

/// Đại từ tiếng Việt không thuộc cặp anh/em. "bạn gái", "bạn bè", "người bạn", "mấy bạn"… và "cậu ấy", "cậu bé" là danh từ /
/// người thứ ba.
final RegExp _wrongPronoun = RegExp(
  r'(?<!\p{L})(tôi|tớ|cậu(?!\s+(ấy|bé|ta|út))|(?<!(người|những|các|mấy|nhóm|hội)\s)bạn(?!\s+(gái|trai|bè|thân|học|cùng|đời|đồng))|tao|mày)(?!\p{L})',
  caseSensitive: false,
  unicode: true,
);

/// Lý do chưa đạt (rỗng = đạt).
List<String> score(Label label, String translation, {required String targetLang, required String address}) {
  final reasons = <String>[];
  if (targetLang == 'vi' && (address == 'anh_em' || address == 'em_anh')) {
    final m = _wrongPronoun.firstMatch(translation);
    if (m != null) reasons.add('xưng hô: có "${m.group(1)}"');
  }
  final any = _expand(label.mustAny);
  if (any.isNotEmpty && !any.any((p) => _matches(p, translation))) {
    reasons.add('thiếu: ${label.mustAny.join(' / ')}');
  }
  for (final p in label.mustNot) {
    if ((macros[p] ?? [p]).any((q) => _matches(q, translation))) reasons.add('không được có: $p');
  }
  return reasons;
}

/// Phân vị: phần tử thứ floor(p·n) của danh sách đã sắp xếp.
int percentile(List<int> sorted, double p) {
  if (sorted.isEmpty) return 0;
  final i = (p * sorted.length).floor();
  return sorted[i.clamp(0, sorted.length - 1)];
}
