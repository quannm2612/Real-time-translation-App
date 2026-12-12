/// Một mảnh văn bản do STT trả về (tương ứng `STTToken` trong src/stt/base.py).
///
/// - Token final: văn bản đã chốt, không đổi nữa.
/// - Token non-final (`isFinal == false`): phần văn bản tạm thời, chỉ dùng để hiển thị,
///   không bao giờ đem đi dịch.
/// - Token endpoint (`isEndpoint == true`, `text == ''`): STT báo người nói đã ngừng.
class SttToken {
  final String text;
  final bool isFinal;
  final int startMs;
  final int durationMs;
  final double confidence;
  final bool isEndpoint;

  /// Ngôn ngữ của token (khi bật tự nhận diện), ví dụ "ko", "vi".
  final String? language;

  const SttToken({
    required this.text,
    required this.isFinal,
    this.startMs = 0,
    this.durationMs = 0,
    this.confidence = 1.0,
    this.isEndpoint = false,
    this.language,
  });

  @override
  String toString() =>
      'SttToken(text: "$text", isFinal: $isFinal, isEndpoint: $isEndpoint, language: $language)';
}
