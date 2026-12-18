/// Một dòng phụ đề trong cuộc hội thoại, gửi từ máy chủ sang máy khách dạng JSON.
library;

/// Câu tai nghe đọc thay bản dịch còn đáng ngờ (5.33), theo ngôn ngữ người nghe.
const Map<String, String> doubtNotice = {
  'vi': 'Câu này có thể chưa đúng, xem trên màn hình.',
  'ko': '이 문장은 틀릴 수 있어요. 화면을 확인해 주세요.',
};

class Caption {
  /// Mã câu (duy nhất trong phiên)
  final String id;

  /// Thứ tự hiển thị chung cho cả hai người
  final int order;

  /// 'host' (người dùng máy chủ) | 'guest' (người dùng máy khách)
  final String speaker;
  final String sourceLang;
  String? targetLang;
  String sourceText;
  String translatedText;

  /// false khi bản dịch đang hiện dần
  bool isFinal;

  /// Câu bị bỏ qua, nhận dạng nhưng không dịch
  bool ignored;

  /// Lý do bỏ qua: 'other_language' (ngôn ngữ của người kia), 'echo' (tiếng bản dịch vọng lại),
  /// 'crosstalk' (tiếng Anh của người kia lọt vào micro)
  String? ignoreReason;

  /// number_mismatch, incomplete, translation_error, truncated
  final List<String> flags;
  String? error;
  String? modelName;
  bool usedFallback;

  /// Mốc thời gian (mili giây, đồng hồ máy chủ)
  final int speechEndMs;
  int? translatedMs;
  int? firstTokenMs;

  /// Vị trí con số không khớp (để tô đỏ)
  List<List<int>> sourceHighlights;
  List<List<int>> targetHighlights;

  Caption({
    required this.id,
    required this.order,
    required this.speaker,
    required this.sourceLang,
    required this.sourceText,
    required this.speechEndMs,
    this.targetLang,
    this.translatedText = '',
    this.isFinal = false,
    this.ignored = false,
    this.ignoreReason,
    List<String>? flags,
    this.error,
    this.modelName,
    this.usedFallback = false,
    this.translatedMs,
    this.firstTokenMs,
    List<List<int>>? sourceHighlights,
    List<List<int>>? targetHighlights,
  })  : flags = flags ?? <String>[],
        sourceHighlights = sourceHighlights ?? <List<int>>[],
        targetHighlights = targetHighlights ?? <List<int>>[];

  /// Bản dịch vẫn đáng ngờ sau khi đã dịch lại (con số lệch, bị cắt): tai nghe không đọc nội dung, chỉ đọc câu báo.
  bool get doubtful => flags.contains('number_mismatch') || flags.contains('truncated');

  /// Chữ tai nghe đọc cho câu này.
  String get spokenText => doubtful ? (doubtNotice[targetLang] ?? translatedText) : translatedText;

  /// Từ lúc người nói dừng tới khi dịch xong (mili giây).
  int? get totalLatencyMs => translatedMs == null ? null : translatedMs! - speechEndMs;

  Map<String, Object?> toJson() => {
        'id': id,
        'order': order,
        'speaker': speaker,
        'src_lang': sourceLang,
        'tgt_lang': targetLang,
        'src': sourceText,
        'tr': translatedText,
        'final': isFinal,
        'ignored': ignored,
        'ignore_reason': ignoreReason,
        'flags': flags,
        'error': error,
        'model': modelName,
        'fallback': usedFallback,
        'speech_end_ms': speechEndMs,
        'translated_ms': translatedMs,
        'first_token_ms': firstTokenMs,
        'src_hl': sourceHighlights,
        'tgt_hl': targetHighlights,
      };

  static List<List<int>> _ranges(Object? v) => [
        if (v is List)
          for (final r in v)
            if (r is List && r.length == 2) [(r[0] as num).toInt(), (r[1] as num).toInt()],
      ];

  factory Caption.fromJson(Map<String, dynamic> m) => Caption(
        id: '${m['id']}',
        order: (m['order'] as num?)?.toInt() ?? 0,
        speaker: '${m['speaker']}',
        sourceLang: '${m['src_lang']}',
        targetLang: m['tgt_lang'] as String?,
        sourceText: (m['src'] as String?) ?? '',
        translatedText: (m['tr'] as String?) ?? '',
        isFinal: m['final'] == true,
        ignored: m['ignored'] == true,
        ignoreReason: m['ignore_reason'] as String?,
        flags: [for (final f in (m['flags'] as List?) ?? const []) '$f'],
        error: m['error'] as String?,
        modelName: m['model'] as String?,
        usedFallback: m['fallback'] == true,
        speechEndMs: (m['speech_end_ms'] as num?)?.toInt() ?? 0,
        translatedMs: (m['translated_ms'] as num?)?.toInt(),
        firstTokenMs: (m['first_token_ms'] as num?)?.toInt(),
        sourceHighlights: _ranges(m['src_hl']),
        targetHighlights: _ranges(m['tgt_hl']),
      );
}

/// Danh sách phụ đề sắp theo thứ tự, cập nhật theo id.
class CaptionList {
  final Map<String, Caption> _byId = {};
  static const int maxItems = 200;

  void upsert(Caption c) {
    _byId[c.id] = c;
    if (_byId.length > maxItems) {
      final oldest = (_byId.values.toList()..sort((a, b) => a.order.compareTo(b.order))).first;
      _byId.remove(oldest.id);
    }
  }

  Caption? operator [](String id) => _byId[id];

  List<Caption> get items => _byId.values.toList()..sort((a, b) => a.order.compareTo(b.order));

  int get length => _byId.length;

  void clear() => _byId.clear();
}
