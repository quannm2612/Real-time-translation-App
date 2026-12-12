/// Chuỗi giao diện dùng trong phần lõi (chuyển từ src/i18n.py, chỉ các khóa phần lõi cần).
/// Chuỗi riêng của giao diện Android sẽ thêm ở Bước 6.
library;

const List<String> uiLanguages = ['vi', 'ko', 'en'];

String _current = 'vi';

void setUiLanguage(String lang) {
  _current = uiLanguages.contains(lang) ? lang : 'vi';
}

String getUiLanguage() => _current;

const Map<String, Map<String, String>> _strings = {
  'badge_number_mismatch': {'vi': '⚠ Con số không khớp', 'ko': '⚠ 숫자 불일치', 'en': '⚠ Numbers differ'},
  'badge_incomplete': {'vi': 'Chưa trọn câu', 'ko': '미완성 문장', 'en': 'Incomplete sentence'},
  'badge_unknown_lang': {'vi': 'Ngôn ngữ không hỗ trợ', 'ko': '지원하지 않는 언어', 'en': 'Unsupported language'},
  'badge_translation_error': {'vi': 'Chưa dịch', 'ko': '번역 실패', 'en': 'Not translated'},
  'badge_truncated': {'vi': 'Bản dịch bị cắt', 'ko': '번역 잘림', 'en': 'Translation cut off'},
  'md_title': {'vi': 'Hội thoại {time}', 'ko': '대화 {time}', 'en': 'Conversation {time}'},
};

final RegExp _placeholderRe = RegExp(r'\{(\w*)\}');

/// Lấy chuỗi theo ngôn ngữ đang chọn, thay `{tên}` bằng tham số.
String t(String key, [Map<String, String> args = const {}]) {
  final entry = _strings[key];
  if (entry == null) return key;
  var text = entry[_current];
  if (text == null || text.isEmpty) text = entry['vi'];
  if (text == null || text.isEmpty) text = key;
  if (args.isEmpty) return text;
  // Python: thiếu tham số → trả nguyên chuỗi chưa thay
  for (final m in _placeholderRe.allMatches(text)) {
    if (!args.containsKey(m.group(1))) return text;
  }
  return text.replaceAllMapped(_placeholderRe, (m) => args[m.group(1)]!);
}
