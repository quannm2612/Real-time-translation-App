/// SegmentBuilder: quyết định khi nào một đoạn lời nói đủ trọn vẹn để gửi đi dịch.
///
/// Chuyển nguyên từ src/pipeline/segment_builder.py, giữ nguyên từng quy tắc:
///
/// Một câu chỉ được gửi đi dịch khi:
/// 1. Văn bản đã được STT chốt (final), và
/// 2. Có dấu hiệu hết câu (token "<end>" của Soniox, dấu câu, hoặc đuôi câu tiếng Hàn), và
/// 3. Người nói đã im lặng đủ ngưỡng (silenceThresholdMs).
///
/// Quy tắc riêng theo ngôn ngữ:
/// - Tiếng Hàn: nhận diện đuôi câu (-습니다, -요, -다...) và KHÔNG ngắt khi câu dừng ở
///   liên từ nối vế (-는데, -고, -지만...), vì động từ chính và phủ định còn ở phía sau.
/// - Tiếng Việt: dựa vào "<end>" của Soniox và dấu câu (. ? !).
///
/// Khi nhận "<end>" và câu không dừng ở liên từ, câu được chốt NGAY, không chờ ngưỡng im lặng.
///
/// Chế độ [SegmentBuilder.trustSttEndpoint] (app Android 5.29, bản Python không có): đã có "<end>" thì câu một từ
/// ("배고파", "Ừ") và câu kết thúc bằng danh từ ("라면", "망고") được chốt ngay; liên từ thật ("밥 먹고") chỉ chờ
/// softEndpointWaitS thay vì abandonTimeoutS.
///
/// Chống kẹt câu:
/// - Câu dừng ở trạng thái chưa xong mà người nói im lặng quá abandonTimeoutS → vẫn gửi đi,
///   gắn cờ "chưa trọn câu".
/// - Người nói liên tục quá maxSentenceDurationS → cắt câu, gắn cờ tương tự.
///
/// Chế độ tự nhận diện ngôn ngữ ("auto"): ngôn ngữ của câu lấy theo đa số ký tự của token;
/// khi ngôn ngữ đổi giữa chừng, câu cũ được chốt trước.
library;

import '../py_compat.dart';
import '../stt/stt_token.dart';

enum SegmentState {
  /// Bộ đệm rỗng
  idle('IDLE'),

  /// Đang gom chữ, câu chưa xong
  accumulating('ACCUMULATING'),

  /// Có dấu hiệu hết câu, chờ đủ ngưỡng im lặng
  awaitingEndpoint('AWAITING_ENDPOINT');

  const SegmentState(this.value);

  /// Tên giống bản Python (dùng trong log và test đối chiếu).
  final String value;
}

class CompletedSentence {
  final String sentenceId;
  final int index;
  final String text;
  final int wordCount;
  final double durationS;
  final double timestamp;

  /// Bị cắt do quá dài hoặc bị bỏ dở → "chưa trọn câu"
  final bool isFallbackSplit;

  /// "ko", "vi" hoặc mã ngôn ngữ khác / "unknown"
  final String language;
  final String streamId;
  final String speaker;

  /// Thời điểm nhận chữ cuối cùng (≈ lúc người nói dừng)
  final double speechEndTime;

  const CompletedSentence({
    required this.sentenceId,
    required this.index,
    required this.text,
    required this.wordCount,
    required this.durationS,
    required this.timestamp,
    this.isFallbackSplit = false,
    this.language = 'ko',
    this.streamId = '',
    this.speaker = '',
    this.speechEndTime = 0.0,
  });

  @override
  String toString() => 'CompletedSentence(#$index, $language, "$text", fallback: $isFallbackSplit)';
}

const List<String> koreanTerminalEndings = [
  '습니다', '습니까', '니다', '니까', '십시오', '시오', '옵니다',
  '해요', '돼요', '세요', '어요', '아요', '지요', '죠', '네요', '군요', '예요', '에요',
  '답니다', '대요', '래요', '재요', '냬요',
  '한다', '된다', '았다', '었다', '겠다', '인다', '단다', '란다', '이다',
  '합시다', '하자', '치자',
];

const List<String> koreanClauseConnectors = [
  '는데', '지만', '아서', '어서', '으면', '면서', '거나', '도록', '려고', '므로', '거든', '더니',
  '고', '면',
];

/// Từ kết thúc bằng '고' / '면' / '지만'… nhưng là danh từ, hoặc là đuôi trích dẫn / thân mật thường đứng cuối câu:
/// không phải liên từ nối vế. (Chỉ dùng trong chế độ trustSttEndpoint.)
const List<String> koreanNotConnectors = [
  '라면', '냉면', '쫄면', '당면', '화면', '장면', '정면', '표면', '측면', '도면', '겉면', '후면', '전면', '양면',
  '망고', '사고', '창고', '냉장고', '광고', '최고', '신고', '경고', '충고', '참고', '재고', '금고', '중고', '로고', '레고',
  '다고', '냐고', '라고', '자고', '거든',
];

const List<String> sentencePunctuation = ['.', '?', '!', '。', '？', '！'];

class SegmentBuilder {
  /// "ko", "vi" hoặc "auto"
  String language;
  bool finalizeOnSttEndpoint;
  double silenceThresholdS;
  double maxSentenceDurationS;
  double abandonTimeoutS;
  int minWordsForEndpoint;

  /// Tin dấu "<end>" của Soniox hơn các quy tắc số từ / liên từ (xem đầu file).
  final bool trustSttEndpoint;

  /// Đã có "<end>" mà câu trông như còn dở: chờ thêm chừng này rồi gửi đi (gắn cờ chưa trọn câu).
  final double softEndpointWaitS;
  String streamId;
  String speaker;

  SegmentState state = SegmentState.idle;

  String _rawText = '';
  // Map mặc định của Dart giữ thứ tự thêm vào, giống Counter của Python khi hòa số phiếu.
  Map<String, int> _languageChars = <String, int>{};
  bool _endpointSeen = false;
  int _sentenceCounter = 0;
  double? _segmentStartTime;
  double? _lastTokenTime;

  SegmentBuilder({
    this.language = 'ko',
    num silenceThresholdMs = 700,
    this.maxSentenceDurationS = 20.0,
    this.abandonTimeoutS = 4.0,
    this.minWordsForEndpoint = 2,
    this.streamId = '',
    this.speaker = '',
    this.finalizeOnSttEndpoint = true,
    this.trustSttEndpoint = false,
    this.softEndpointWaitS = 1.2,
  }) : silenceThresholdS = silenceThresholdMs / 1000.0;

  /// Đổi ngưỡng khi đang chạy (từ màn hình cài đặt).
  void applyConfig({
    num? silenceThresholdMs,
    double? maxSentenceDurationS,
    double? abandonTimeoutS,
    int? minWordsForEndpoint,
    bool? finalizeOnSttEndpoint,
  }) {
    if (finalizeOnSttEndpoint != null) this.finalizeOnSttEndpoint = finalizeOnSttEndpoint;
    if (silenceThresholdMs != null) silenceThresholdS = silenceThresholdMs / 1000.0;
    if (maxSentenceDurationS != null) this.maxSentenceDurationS = maxSentenceDurationS;
    if (abandonTimeoutS != null) this.abandonTimeoutS = abandonTimeoutS;
    if (minWordsForEndpoint != null) this.minWordsForEndpoint = minWordsForEndpoint;
  }

  // ---------- Thông tin bộ đệm ----------
  String get currentText => pySplit(_rawText).join(' ');

  int get wordCount => pySplit(_rawText).length;

  String currentLanguage() {
    if (language != 'auto') return language;
    if (_languageChars.isEmpty) return 'unknown';
    String? best;
    var bestCount = -1;
    _languageChars.forEach((lang, count) {
      if (count > bestCount) {
        best = lang;
        bestCount = count;
      }
    });
    return best!;
  }

  // ---------- Nạp token ----------
  /// Nạp một token FINAL (hoặc token endpoint). Token tạm thời bị bỏ qua.
  CompletedSentence? addToken(SttToken token, {double? currentTime}) {
    if (!token.isFinal) return null;
    final now = currentTime ?? nowSeconds();
    CompletedSentence? completed;

    final text = token.text != '<end>' ? token.text : '';
    final isEndpoint = token.isEndpoint || token.text == '<end>';
    final tokenLang = token.language;
    final hasTokenLang = tokenLang != null && tokenLang.isNotEmpty;

    // Chế độ tự nhận diện: đổi ngôn ngữ giữa chừng → chốt câu cũ trước
    if (language == 'auto' &&
        pyStrip(text).isNotEmpty &&
        hasTokenLang &&
        _languageChars.isNotEmpty &&
        tokenLang != currentLanguage() &&
        anyPyAlnum(text)) {
      coreLog('DEBUG', '[$streamId] Ngôn ngữ đổi sang $tokenLang → chốt câu trước đó.');
      completed = _finalizeSentence(now, isFallback: false);
    }

    if (text.isNotEmpty) {
      _segmentStartTime ??= now;
      _rawText += text;
      if (language == 'auto' && tokenLang != null && tokenLang.isNotEmpty && anyPyAlnum(text)) {
        _languageChars[tokenLang] = (_languageChars[tokenLang] ?? 0) + countPyAlnum(text);
      }
      _endpointSeen = false;
      _lastTokenTime = now;
    }
    if (isEndpoint && pyStrip(_rawText).isNotEmpty) {
      _endpointSeen = true;
      _lastTokenTime = now;
    }

    if (pyStrip(_rawText).isEmpty) {
      state = SegmentState.idle;
      return completed;
    }

    _updateState();

    // Soniox đã báo hết lượt nói và câu không dừng ở liên từ → chốt ngay, không chờ thêm
    if (completed == null &&
        isEndpoint &&
        finalizeOnSttEndpoint &&
        state == SegmentState.awaitingEndpoint) {
      return _finalizeSentence(now, isFallback: false);
    }

    // Người nói liên tục quá lâu → cắt câu (gắn cờ chưa trọn câu)
    final start = _segmentStartTime;
    if (completed == null && start != null && now - start >= maxSentenceDurationS) {
      coreLog('INFO', '[$streamId] Câu dài quá ${maxSentenceDurationS}s → cắt câu an toàn.');
      completed = _finalizeSentence(now, isFallback: true);
    }

    return completed;
  }

  /// Câu trông như còn nói tiếp dù đã có "<end>": dừng ở dấu phẩy / gạch, chỉ một chữ cái Latin, hoặc liên từ thật.
  bool _looksUnfinished() {
    final text = pyRstrip(_rawText);
    if (endsWithAny(text, const [',', '-', '–', '—', '…'])) return true;
    if (RegExp(r'^\s*[A-Za-z]$').hasMatch(text)) return true;
    return currentLanguage() == 'ko' && _endsWithClauseConnector() && !endsWithAny(_lastWord(), koreanNotConnectors);
  }

  bool get _softEnd => trustSttEndpoint && _endpointSeen && state == SegmentState.accumulating;

  void _updateState() {
    if (trustSttEndpoint && _endpointSeen && !_endsWithPunctuation()) {
      state = _looksUnfinished() ? SegmentState.accumulating : SegmentState.awaitingEndpoint;
      return;
    }
    if (wordCount < minWordsForEndpoint && !_endsWithPunctuation()) {
      state = SegmentState.accumulating;
      return;
    }
    if (currentLanguage() == 'ko') {
      if (_endsWithClauseConnector()) {
        state = SegmentState.accumulating;
      } else if (_endpointSeen || _endsWithPunctuation() || _hasKoreanEnding()) {
        state = SegmentState.awaitingEndpoint;
      } else {
        state = SegmentState.accumulating;
      }
    } else {
      if (_endpointSeen || _endsWithPunctuation()) {
        state = SegmentState.awaitingEndpoint;
      } else {
        state = SegmentState.accumulating;
      }
    }
  }

  // ---------- Kiểm tra theo thời gian ----------
  /// Gọi định kỳ (mỗi 50 ms) để chốt câu khi đã im lặng đủ lâu.
  CompletedSentence? checkSilenceTimeout({double? currentTime}) {
    final last = _lastTokenTime;
    if (state == SegmentState.idle || last == null) return null;
    final now = currentTime ?? nowSeconds();
    final silence = now - last;

    if (state == SegmentState.awaitingEndpoint && silence >= silenceThresholdS) {
      return _finalizeSentence(now, isFallback: false);
    }
    if (state == SegmentState.accumulating && silence >= (_softEnd ? softEndpointWaitS : abandonTimeoutS)) {
      coreLog('INFO', '[$streamId] Im lặng ${silence}s khi câu chưa xong → gửi đi, gắn cờ chưa trọn câu.');
      return _finalizeSentence(now, isFallback: true);
    }
    return null;
  }

  /// Chốt ngay phần còn trong bộ đệm (dùng khi đổi ngôn ngữ hoặc dừng luồng).
  CompletedSentence? flush({double? currentTime}) {
    if (pyStrip(_rawText).isEmpty) {
      reset();
      return null;
    }
    final now = currentTime ?? nowSeconds();
    final incomplete = state != SegmentState.awaitingEndpoint;
    return _finalizeSentence(now, isFallback: incomplete);
  }

  // ---------- Quy tắc ngôn ngữ ----------
  String _lastWord() {
    final words = pySplit(_rawText);
    return words.isEmpty ? '' : words.last;
  }

  bool _endsWithPunctuation() => endsWithAny(pyRstrip(_rawText), sentencePunctuation);

  bool _hasKoreanEnding() {
    final last = pyRstripChars(_lastWord(), '.,?!~');
    return endsWithAny(last, koreanTerminalEndings);
  }

  bool _endsWithClauseConnector() {
    final rawLast = _lastWord();
    // Có dấu chấm/hỏi/than ở cuối thì STT đã coi là hết câu
    if (endsWithAny(rawLast, const ['.', '?', '!'])) return false;
    final last = pyRstripChars(rawLast, ',~');
    if (_hasKoreanEnding()) return false;
    return endsWithAny(last, koreanClauseConnectors);
  }

  // ---------- Chốt câu ----------
  CompletedSentence? _finalizeSentence(double now, {required bool isFallback}) {
    final text = currentText;
    if (text.isEmpty) {
      reset();
      return null;
    }
    _sentenceCounter++;
    // Python: `self._segment_start_time or now` (0.0 cũng bị coi là không có)
    final segStart = _segmentStartTime;
    final start = (segStart == null || segStart == 0) ? now : segStart;
    final lastTok = _lastTokenTime;
    final speechEnd = (lastTok == null || lastTok == 0) ? now : lastTok;
    final id = streamId.isEmpty ? 'stream' : streamId;
    final completed = CompletedSentence(
      sentenceId: '${id}_${(now * 1000).truncate()}_$_sentenceCounter',
      index: _sentenceCounter,
      text: text,
      wordCount: wordCount,
      durationS: now - start,
      timestamp: now,
      isFallbackSplit: isFallback,
      language: currentLanguage(),
      streamId: streamId,
      speaker: speaker,
      speechEndTime: speechEnd,
    );
    coreLog(
      'INFO',
      '[$streamId] Chốt câu #${completed.index} (ngôn ngữ=${completed.language}, '
          'chưa trọn câu=$isFallback, ${completed.wordCount} từ)',
    );
    reset();
    return completed;
  }

  void reset() {
    state = SegmentState.idle;
    _rawText = '';
    _languageChars = <String, int>{};
    _endpointSeen = false;
    _segmentStartTime = null;
    _lastTokenTime = null;
  }
}
