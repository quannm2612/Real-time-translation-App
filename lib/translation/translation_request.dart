/// Tạo yêu cầu dịch và kiểm tra bản dịch trả về.
///
/// Vấn đề: model nhỏ đôi khi "suy nghĩ thành tiếng" và trả cả phần suy nghĩ làm bản dịch
/// (ví dụ: "감사합니다 would be 합니다체, so avoid… I'll go with 네, 정말 감사해요."), app lại đọc hết.
/// Cách chặn:
/// 1. Yêu cầu model đặt bản dịch trong thẻ <dich>…</dich>; app chỉ lấy phần trong thẻ.
/// 2. Kiểm tra bản dịch: dài bất thường / có dấu hiệu lời giải thích → coi là lỗi, dịch lại bằng model khác.
library;

import 'package:translator_core/translator_core.dart';

import 'conversation_prompt.dart';

const String translationOpenTag = '<dich>';
const String translationCloseTag = '</dich>';

/// Thông điệp gửi model = thông điệp của translator_core (giống bản Windows) + xưng hô + ngữ cảnh + yêu cầu đặt trong
/// thẻ. [address] = '' thì không thêm dòng xưng hô. [knownNames]: tên người, nơi hay nhắc tới (Cài đặt).
String buildTranslationMessage(
  String text,
  String sourceLang,
  String targetLang, {
  List<GlossaryEntry> glossaryEntries = const [],
  String koreanRegister = 'haeyo',
  bool isIncomplete = false,
  String address = '',
  bool speakerIsHost = true,
  List<ContextLine> context = const [],
  String knownNames = '',
}) {
  var base = buildUserMessage(
    text,
    sourceLang,
    targetLang,
    glossaryEntries: glossaryEntries,
    koreanRegister: koreanRegister,
    isIncomplete: isIncomplete,
  );
  final rule = address.isEmpty
      ? null
      : addressRule(address,
          speakerIsHost: speakerIsHost, sourceLang: sourceLang, targetLang: targetLang, koreanRegister: koreanRegister);
  final ctx = contextBlock(context);
  final names = knownNamesRule(knownNames);
  final extra = [
    if (rule != null) rule,
    if (names.isNotEmpty) names,
    if (ctx.isNotEmpty) 'Các câu vừa nói trước đó (chỉ để hiểu ngữ cảnh, KHÔNG dịch):\n$ctx',
    if (ctx.isNotEmpty) 'Chỉ dịch câu sau:',
  ].join('\n');
  if (extra.isNotEmpty) base = base.replaceFirst('<text>\n', '$extra\n<text>\n');
  return '$base\n'
      'Trả lời đúng một lần, dạng $translationOpenTag bản dịch $translationCloseTag. '
      'Không viết suy nghĩ, giải thích, phương án khác hay bất cứ chữ nào ngoài thẻ.';
}

/// Lấy bản dịch trong thẻ <dich>. Model không dùng thẻ thì trả nguyên văn bản.
/// [partial] = true khi văn bản còn đang về dần: chưa thấy thẻ mở thì trả chuỗi rỗng (chưa hiện gì).
String extractTranslation(String raw, {bool partial = false}) {
  final open = raw.indexOf(translationOpenTag);
  if (open < 0) {
    if (partial) return '';
    return raw.replaceAll(translationCloseTag, '').trim();
  }
  final start = open + translationOpenTag.length;
  final close = raw.indexOf(translationCloseTag, start);
  var inner = close < 0 ? raw.substring(start) : raw.substring(start, close);
  if (partial && close < 0) {
    // Bỏ phần đầu của thẻ đóng đang về dở, ví dụ "</di"
    final cut = inner.lastIndexOf('<');
    if (cut >= 0 && translationCloseTag.startsWith(inner.substring(cut))) inner = inner.substring(0, cut);
  }
  return inner.trim();
}

final RegExp _metaWords = RegExp(
  r"\b(I'll|I will|I would|would be|translation|translate|literal(ly)?|should I|maybe|keep it|go with|"
  r'option(ally)?|alternatively|the source|the user|means)\b',
  caseSensitive: false,
);
/// Model đã viết khá nhiều mà chưa mở thẻ <dich> và trong đó có lời "suy nghĩ" (I'll…, translation…, maybe…):
/// coi như model đang lan man – nên chuyển model dự phòng ngay thay vì chờ hết giờ.
const int maxCharsBeforeTranslationTag = 300;
bool looksLikeRambling(String raw) =>
    raw.length > maxCharsBeforeTranslationTag && !raw.contains(translationOpenTag) && _metaWords.hasMatch(raw);

final RegExp _latin = RegExp(r'[A-Za-z]');
final RegExp _hangul = RegExp(r'[\uAC00-\uD7A3\u1100-\u11FF\u3130-\u318F]');

/// Lý do bản dịch bị coi là hỏng (null = dùng được).
/// [withContext]: yêu cầu có kèm các câu trước → giới hạn độ dài chặt hơn, để bắt lúc model dịch luôn cả các câu đó
/// (cả 1.063 câu trong nhật ký thật 29/11 đều nằm trong giới hạn này).
String? suspiciousTranslation(String source, String translated, String targetLang, {bool withContext = false}) {
  final t = translated.trim();
  if (t.isEmpty) return 'Bản dịch rỗng';
  if (t.length > source.trim().length * 4 + 60) {
    return 'Bản dịch dài bất thường (model kèm lời giải thích)';
  }
  if (withContext && t.length > source.trim().length * 5 + 25) {
    return 'Bản dịch dài bất thường (model dịch cả câu trước)';
  }
  if (_metaWords.hasMatch(t) && !_metaWords.hasMatch(source)) {
    return 'Model trả về lời giải thích thay vì chỉ bản dịch';
  }
  if (targetLang == 'ko') {
    final latin = _latin.allMatches(t).length;
    final hangul = _hangul.allMatches(t).length;
    final latinInSource = _latin.allMatches(source).length; // ví dụ tên riêng, "JLPT"
    if (latin > latinInSource + 20 && latin > hangul) {
      return 'Bản dịch tiếng Hàn lẫn nhiều chữ Latin (model kèm lời giải thích)';
    }
  }
  return null;
}
