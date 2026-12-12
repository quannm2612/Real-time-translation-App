/// Giao diện trừu tượng TranslatorProvider và kết quả dịch (chuyển từ src/translation/base.py).
/// Bản cài đặt gọi Claude sẽ làm ở Bước 3.
library;

import '../glossary.dart';

/// Lỗi khi gọi dịch vụ dịch.
/// fatal == false: lỗi tạm thời (mạng, quá tải, timeout) → hàng đợi thử lại 1 lần.
/// fatal == true: lỗi không tự hết (sai key, hết tiền, sai tên model) → không thử lại, app tạm dừng.
class TranslationError implements Exception {
  final String message;
  final bool fatal;

  TranslationError(this.message, {this.fatal = false});

  @override
  String toString() => message;
}

class TranslationOutput {
  final String text;
  final double latencyMs;

  /// Bản dịch bị cắt do vượt max_tokens
  final bool truncated;

  const TranslationOutput({required this.text, required this.latencyMs, this.truncated = false});
}

abstract class TranslatorProvider {
  /// Dịch MỘT câu hoàn chỉnh. Ném [TranslationError] nếu thất bại.
  /// [onPartial] nếu có, được gọi liên tục với phần bản dịch đã nhận (dịch dạng streaming).
  Future<TranslationOutput> translate(
    String text,
    String sourceLang,
    String targetLang, {
    List<GlossaryEntry> glossaryEntries = const [],
    bool isIncomplete = false,
    void Function(String partial)? onPartial,
  });

  /// Giải phóng tài nguyên (nếu có).
  Future<void> close() async {}
}
