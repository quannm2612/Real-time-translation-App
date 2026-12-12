/// SubtitleItem: một dòng phụ đề hoàn chỉnh (câu gốc + bản dịch + cờ cảnh báo),
/// được gửi tới giao diện và ghi vào log hội thoại. Chuyển từ src/pipeline/subtitle_item.py.
library;

class SubtitleItem {
  String sentenceId;

  /// Thứ tự hiển thị chung cho cả hai luồng
  int order;
  String streamId;
  String speaker;

  /// "ko" | "vi" | mã khác
  String sourceLang;

  /// null khi không dịch (ngôn ngữ không hỗ trợ)
  String? targetLang;
  String sourceText;
  String translatedText;
  double latencyMs;
  double timestamp;

  /// number_mismatch, incomplete, unknown_lang, translation_error, truncated
  List<String> flags;
  String? errorMessage;

  /// false khi bản dịch đang hiện dần (streaming)
  bool isFinal;

  /// Lúc người nói dừng (≈ chữ cuối cùng)
  double speechEndTime;

  /// Từ lúc người nói dừng đến khi dịch xong
  double totalLatencyMs;

  /// Vị trí (start, end) các con số cần tô đỏ
  List<(int, int)> sourceHighlights;
  List<(int, int)> targetHighlights;

  SubtitleItem({
    required this.sentenceId,
    required this.order,
    required this.streamId,
    required this.speaker,
    required this.sourceLang,
    required this.targetLang,
    required this.sourceText,
    this.translatedText = '',
    this.latencyMs = 0.0,
    this.timestamp = 0.0,
    List<String>? flags,
    this.errorMessage,
    this.isFinal = true,
    this.speechEndTime = 0.0,
    this.totalLatencyMs = 0.0,
    List<(int, int)>? sourceHighlights,
    List<(int, int)>? targetHighlights,
  })  : flags = flags ?? <String>[],
        sourceHighlights = sourceHighlights ?? <(int, int)>[],
        targetHighlights = targetHighlights ?? <(int, int)>[];

  /// Giống `dataclasses.asdict`, giữ đúng thứ tự và tên trường của bản Python
  /// để file log .jsonl của hai bản đọc được bằng cùng một công cụ.
  Map<String, Object?> toDict() => <String, Object?>{
        'sentence_id': sentenceId,
        'order': order,
        'stream_id': streamId,
        'speaker': speaker,
        'source_lang': sourceLang,
        'target_lang': targetLang,
        'source_text': sourceText,
        'translated_text': translatedText,
        'latency_ms': latencyMs,
        'timestamp': timestamp,
        'flags': List<String>.of(flags),
        'error_message': errorMessage,
        'is_final': isFinal,
        'speech_end_time': speechEndTime,
        'total_latency_ms': totalLatencyMs,
        'source_highlights': [for (final h in sourceHighlights) [h.$1, h.$2]],
        'target_highlights': [for (final h in targetHighlights) [h.$1, h.$2]],
      };

  /// Bản sao để gửi sang giao diện trong khi bản gốc vẫn đang được cập nhật.
  SubtitleItem snapshot() => SubtitleItem(
        sentenceId: sentenceId,
        order: order,
        streamId: streamId,
        speaker: speaker,
        sourceLang: sourceLang,
        targetLang: targetLang,
        sourceText: sourceText,
        translatedText: translatedText,
        latencyMs: latencyMs,
        timestamp: timestamp,
        flags: List<String>.of(flags),
        errorMessage: errorMessage,
        isFinal: isFinal,
        speechEndTime: speechEndTime,
        totalLatencyMs: totalLatencyMs,
        sourceHighlights: List<(int, int)>.of(sourceHighlights),
        targetHighlights: List<(int, int)>.of(targetHighlights),
      );
}
