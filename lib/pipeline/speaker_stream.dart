/// Nhận dạng giọng nói cho MỘT người (một micro) và cắt thành câu.
///
/// - Soniox được gợi ý cả hai ngôn ngữ và tự nhận diện ngôn ngữ từng chữ; SegmentBuilder
///   (chế độ "auto", giống bản Windows) tách câu khi ngôn ngữ đổi.
/// - Câu đúng ngôn ngữ của người này mới được dịch; câu bằng ngôn ngữ kia (tiếng người kia lọt vào micro)
///   vẫn được báo ra nhưng đánh dấu để không dịch – việc đó do HostPipeline quyết định.
/// - Chế độ "Giữ để nói": chỉ gửi âm thanh khi đang giữ nút. Buông nút → gửi thêm 300 ms rồi
///   lệnh finalize; khi Soniox trả "<fin>" thì chốt toàn bộ câu ngay.
/// - Tiếng Anh: từ tiếng Anh chen giữa câu tiếng Việt/Hàn ("Tôi có meeting lúc 3 giờ") được giữ
///   trong câu đó (gắn lại nhãn ngôn ngữ của câu), không làm câu bị cắt. Câu mở đầu bằng tiếng Anh
///   được giữ chờ: nếu ngay sau đó là tiếng Việt/Hàn và tiếng Anh mới chỉ 1–2 từ thì gộp vào câu đó,
///   còn từ 3 từ tiếng Anh trở lên thì coi là một câu tiếng Anh.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:translator_core/translator_core.dart';

import '../stt/ogg_opus.dart' show OpusChunk;
import '../stt/stt_source.dart';

class SpeakerStream {
  /// 'host' | 'guest'
  final String speaker;

  /// Ngôn ngữ người này nói ('vi' hoặc 'ko')
  final String ownLanguage;

  /// Một micro cho hai người (một máy, tự động): ngôn ngữ của người thứ hai. null = micro của một người.
  final String? otherOwnLanguage;

  bool _isOwn(String? lang) => lang != null && (lang == ownLanguage || lang == otherOwnLanguage);

  /// Ngôn ngữ micro này được dịch (dòng chữ đang nghe chỉ hiện các ngôn ngữ này)
  final Set<String> acceptedLanguages;
  final SttSource stt;
  final void Function(CompletedSentence sentence) onSentence;

  /// Chữ đang nghe được (chưa thành câu), để hiện trực tiếp
  final void Function(String liveText) onLive;
  final void Function(String status) onStatus;
  final Duration pttTail;

  SpeakerStream({
    required this.speaker,
    required this.ownLanguage,
    this.otherOwnLanguage,
    Set<String>? acceptedLanguages,
    required this.stt,
    required this.onSentence,
    required this.onLive,
    required this.onStatus,
    this.pttTail = const Duration(milliseconds: 300),
  })  : acceptedLanguages = acceptedLanguages ?? {ownLanguage, 'en'},
        _segments = SegmentBuilder(
          language: 'auto',
          silenceThresholdMs: 700,
          maxSentenceDurationS: 20.0,
          abandonTimeoutS: 4.0,
          minWordsForEndpoint: 2,
          trustSttEndpoint: true,
          streamId: speaker,
          speaker: speaker,
        );

  final SegmentBuilder _segments;
  final List<StreamSubscription<Object?>> _subs = [];
  Timer? _silenceTimer;
  Timer? _tailTimer;
  String _partial = '';
  String? _partialLanguage;

  bool _pushToTalk = false;
  bool _pressed = false;
  bool _inTail = false;
  bool _awaitingFin = false;

  /// Token tiếng Anh ở đầu câu đang chờ xem câu là tiếng Anh hay tiếng Việt/Hàn
  final List<SttToken> _pendingEn = [];
  static const int englishSentenceMinWords = 3;

  bool get pushToTalk => _pushToTalk;
  bool get pressed => _pressed;

  void start() {
    _subs.add(stt.tokens.listen(_onToken));
    _subs.add(stt.status.listen(_onSttStatus));
    stt.start();
  }

  /// Chỉ hẹn giờ khi đang có câu dở (5.40): bản cũ kiểm tra 20 lần mỗi giây cả khi không ai nói, CPU không được nghỉ.
  void _watchSilence() {
    if (_stopped || _segments.state == SegmentState.idle || (_silenceTimer?.isActive ?? false)) return;
    _silenceTimer = Timer.periodic(const Duration(milliseconds: 50), (t) {
      final done = _segments.checkSilenceTimeout();
      if (done != null) _emit(done);
      if (_segments.state == SegmentState.idle) t.cancel();
    });
  }

  bool _stopped = false;

  bool _sttConnected = false;

  void _onSttStatus(String st) {
    final wasConnected = _sttConnected;
    _sttConnected = st == 'connected';
    if (wasConnected && !_sttConnected) {
      // Soniox rớt giữa câu: chữ "đang nghe" của phiên cũ không bao giờ được chốt nữa → chốt phần đã có
      // thành câu ngay (để dịch), xóa chữ tạm, bỏ chờ "<fin>" (phiên mới không gửi lại).
      _awaitingFin = false;
      _partial = '';
      _partialLanguage = null;
      try {
        flush();
      } catch (_) {}
      _publishLive();
    }
    onStatus(st);
  }

  void addAudio(Uint8List pcm) {
    if (_muted) return;
    if (!_pushToTalk || _pressed || _inTail) stt.sendAudio(pcm);
  }

  /// Âm thanh máy khách đã nén sẵn (5.40), cùng quy tắc với [addAudio].
  void addOpus(OpusChunk chunk) {
    final sink = stt;
    if (_muted || sink is! OpusAudioSink) return;
    if (!_pushToTalk || _pressed || _inTail) (sink as OpusAudioSink).sendOpus(chunk);
  }

  bool _muted = false;

  /// Ngừng gửi âm thanh và chốt câu đang nói dở (Soniox trả "<fin>"), hoặc gửi lại.
  void setMuted(bool on) {
    if (_muted == on) return;
    _muted = on;
    if (!on) return;
    _awaitingFin = true;
    stt.finalize();
  }

  void setPushToTalk(bool on) {
    if (_pushToTalk == on) return;
    _pushToTalk = on;
    _pressed = false;
    _inTail = false;
    _tailTimer?.cancel();
  }

  void press() {
    if (!_pushToTalk) return;
    _tailTimer?.cancel();
    _pressed = true;
    _inTail = false;
  }

  void release() {
    if (!_pushToTalk || !_pressed) return;
    _pressed = false;
    _inTail = true;
    _tailTimer?.cancel();
    _tailTimer = Timer(pttTail, () {
      _inTail = false;
      _awaitingFin = true;
      stt.finalize();
    });
  }

  void _onToken(SttToken token) {
    final now = nowSeconds();
    if (!token.isFinal) {
      _partial = token.text;
      _partialLanguage = token.language;
      _publishLive();
      return;
    }
    final chars = token.text.trim().length;
    _confidenceSum += token.confidence * chars;
    _confidenceChars += chars;
    if (token.isEndpoint) _flushPendingEnglish('en', now);
    if (token.isEndpoint && _awaitingFin) {
      // Buông nút "Giữ để nói": mọi chữ đã nói là một câu trọn vẹn
      _awaitingFin = false;
      _partial = '';
      final first = _segments.addToken(token, currentTime: now);
      if (first != null) _emit(first);
      final rest = _segments.flush(currentTime: now);
      if (rest != null) _emit(_asComplete(rest));
      _publishLive();
      return;
    }
    if (!token.isEndpoint && token.language == 'en') {
      final bufferLang = _segments.currentText.isEmpty ? null : _segments.currentLanguage();
      if (_pendingEn.isEmpty && (_isOwn(bufferLang) || bufferLang == 'en')) {
        // Từ tiếng Anh trong câu đang nói (hoặc câu tiếng Anh đang tiếp tục)
        _feed(_isOwn(bufferLang) ? _relabel(token, bufferLang!) : token, now);
      } else {
        _pendingEn.add(token);
        if (_pendingWords() >= englishSentenceMinWords) _flushPendingEnglish('en', now);
      }
      _publishLive();
      return;
    }
    if (_pendingEn.isNotEmpty && !token.isEndpoint) {
      final mergeIntoOwn = _isOwn(token.language) && _pendingWords() < englishSentenceMinWords;
      _flushPendingEnglish(mergeIntoOwn ? token.language! : 'en', now);
    }
    _feed(token, now);
    _publishLive();
  }

  void _feed(SttToken token, double now) {
    final done = _segments.addToken(token, currentTime: now);
    if (token.text.isNotEmpty) _partial = '';
    if (done != null) _emit(done);
    _watchSilence();
  }

  int _pendingWords() => pySplit(_pendingEn.map((t) => t.text).join()).length;

  void _flushPendingEnglish(String asLanguage, double now) {
    if (_pendingEn.isEmpty) return;
    final tokens = List<SttToken>.of(_pendingEn);
    _pendingEn.clear();
    for (final t in tokens) {
      _feed(asLanguage == 'en' ? t : _relabel(t, asLanguage), now);
    }
  }

  SttToken _relabel(SttToken t, String language) => SttToken(
        text: t.text,
        isFinal: t.isFinal,
        startMs: t.startMs,
        durationMs: t.durationMs,
        confidence: t.confidence,
        isEndpoint: t.isEndpoint,
        language: language,
      );

  CompletedSentence _asComplete(CompletedSentence s) => CompletedSentence(
        sentenceId: s.sentenceId,
        index: s.index,
        text: s.text,
        wordCount: s.wordCount,
        durationS: s.durationS,
        timestamp: s.timestamp,
        isFallbackSplit: false,
        language: s.language,
        streamId: s.streamId,
        speaker: s.speaker,
        speechEndTime: s.speechEndTime,
      );

  /// Độ chắc trung bình (0..1, theo Soniox) của các chữ từ câu trước tới câu đang báo ở [onSentence].
  double? sentenceConfidence;
  double _confidenceSum = 0;
  int _confidenceChars = 0;

  void _emit(CompletedSentence s) {
    sentenceConfidence = _confidenceChars == 0 ? null : _confidenceSum / _confidenceChars;
    _confidenceSum = 0;
    _confidenceChars = 0;
    onSentence(s);
    _publishLive();
  }

  /// Còn chữ chưa thành câu (đang nói tiếp).
  bool get hasPendingSpeech => _segments.currentText.trim().isNotEmpty || _partial.trim().isNotEmpty;

  /// Ngôn ngữ của chữ đang nghe ('unknown' / null = chưa rõ).
  String? get liveLanguage => _partial.trim().isNotEmpty && _isOwn(_partialLanguage)
      ? _partialLanguage
      : (_segments.currentText.isEmpty ? _partialLanguage : _segments.currentLanguage());

  void _publishLive() {
    // Chỉ hiện chữ thuộc ngôn ngữ micro này được dịch: tiếng người kia lọt vào micro không hiện
    final committedRaw = _segments.currentText;
    final committed =
        committedRaw.isEmpty || acceptedLanguages.contains(_segments.currentLanguage()) ? committedRaw : '';
    final partialLang = _partialLanguage;
    final showPartial = partialLang == null || acceptedLanguages.contains(partialLang);
    final pending = pySplit(_pendingEn.map((t) => t.text).join()).join(' ');
    final live = [
      if (committed.isNotEmpty) committed,
      if (pending.isNotEmpty) pending,
      if (showPartial && _partial.trim().isNotEmpty) _partial.trim(),
    ].join(' ');
    onLive(live);
  }

  /// Chốt phần còn lại khi kết thúc phiên.
  void flush() {
    _flushPendingEnglish('en', nowSeconds());
    final rest = _segments.flush();
    if (rest != null) _emit(rest);
  }

  Future<void> stop() async {
    _stopped = true;
    _silenceTimer?.cancel();
    _tailTimer?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await stt.stop();
  }
}
