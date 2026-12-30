/// Bộ não trên máy chủ: 2 luồng nhận dạng (người dùng máy chủ nói tiếng Việt, người dùng máy khách
/// nói tiếng Hàn), dịch bằng Claude/GPT, kiểm tra con số, tạo phụ đề và gửi sang máy khách.
///
/// Mỗi tai nghe chỉ phát một ngôn ngữ: tai người dùng máy chủ nghe tiếng Việt, tai người dùng
/// máy khách nghe tiếng Hàn. Cả hai đều được nói thêm tiếng Anh.
///
/// Quy tắc 1 – micro máy chủ chỉ dịch tiếng Việt + tiếng Anh (sang tiếng Hàn), micro máy khách chỉ
///   dịch tiếng Hàn + tiếng Anh (sang tiếng Việt). Ngôn ngữ khác lọt vào micro: nhận dạng, không dịch.
/// Quy tắc 2 – chống vọng: câu gần giống bản dịch vừa đọc vào tai chính người đó (tiếng loa lọt
///   ngược vào micro) thì không dịch.
/// Tiếng Anh hợp lệ ở cả hai micro, nên khi micro của người kia to hơn rõ rệt trong lúc câu tiếng Anh
///   được nói, câu đó là tiếng người kia lọt vào → không dịch.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show max, min;
import 'dart:typed_data';

import 'package:translator_core/translator_core.dart';

import '../link/protocol.dart' show pcmLevel;
import '../settings/app_settings.dart';
import '../stt/builtin_terms.dart';
import '../stt/ogg_opus.dart' show OpusChunk, opusLowBitrate, opusNormalBitrate;
import '../stt/soniox.dart';
import '../stt/stt_source.dart';
import '../translation/conversation_prompt.dart';
import '../translation/model_translators.dart';
import '../translation/number_words.dart';
import '../translation/translation_request.dart';
import '../translation/translation_router.dart';
import 'caption.dart';
import 'soniox_translation.dart';
import 'speaker_stream.dart';

int _nowMs() => DateTime.now().millisecondsSinceEpoch;

/// Ngôn ngữ mỗi micro được phép dịch, và ngôn ngữ đích (tai của người kia).
const Map<String, Set<String>> acceptedLanguages = {
  'host': {'vi', 'en'},
  'guest': {'ko', 'en'},
};
const Map<String, String> ownLanguageOf = {'host': 'vi', 'guest': 'ko'};
const Map<String, String> targetLanguageOf = {'host': 'ko', 'guest': 'vi'};

/// Độ giống nhau của hai câu (hệ số Dice trên cặp ký tự, bỏ dấu cách và dấu câu), 0..1.
double textSimilarity(String a, String b) {
  String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
  final x = norm(a);
  final y = norm(b);
  if (x.isEmpty || y.isEmpty) return 0;
  if (x == y) return 1;
  if (x.length < 2 || y.length < 2) return 0;
  final counts = <String, int>{};
  for (var i = 0; i < x.length - 1; i++) {
    final k = x.substring(i, i + 2);
    counts[k] = (counts[k] ?? 0) + 1;
  }
  var common = 0;
  for (var i = 0; i < y.length - 1; i++) {
    final k = y.substring(i, i + 2);
    final c = counts[k] ?? 0;
    if (c > 0) {
      common++;
      counts[k] = c - 1;
    }
  }
  return 2 * common / ((x.length - 1) + (y.length - 1));
}

class HostPipeline {
  final AppSettings settings;

  /// Gửi phụ đề / chữ đang nghe sang máy khách (JSON).
  final void Function(Caption caption) onCaption;
  final void Function(String speaker, String liveText) onLive;
  final void Function() onChanged;

  /// Thư mục lưu biên bản (null = không lưu).
  final String? logDir;

  /// Cho phép test thay Soniox bằng nguồn giả.
  final SttSource Function(String speaker, String ownLanguage)? sttFactory;
  final TranslationRouter? routerOverride;

  /// File từ khóa (glossary.csv): dùng cho nhận dạng (Soniox context) và bản dịch (bảng từ khóa trong prompt)
  final Glossary? glossary;

  /// Báo trạng thái cần hiện trên máy khách: (khóa, chữ tiếng Việt – máy khách tự đổi ngôn ngữ) – chữ null = xóa
  final void Function(String key, String? text)? onStatus;

  /// Có mạng mà không vào được internet: nhờ Android kiểm tra lại mạng (để tự chuyển sang 4G)
  final void Function()? onBadNetwork;

  /// Ghi một dòng vào nhật ký sự kiện của phiên (sóng yếu, chuyển âm thanh nhẹ…)
  final void Function(String line)? onEvent;

  /// Mỗi câu nhận được từ một micro ('host' | 'guest'): [droppedFor] = lý do bỏ (null = có dịch), để đo chất lượng micro.
  final void Function(String mic, String? droppedFor, double? confidence)? onHeard;

  /// Hai người dùng chung một máy, nói lần lượt (bấm nút mới nghe, micro không mở lúc đang đọc bản dịch): không có
  /// tiếng vọng hay tiếng người kia lọt vào, nên bỏ các quy tắc đó. Giữ lại thì câu chào đáp lại bị mất: "Xin chào" →
  /// "안녕하세요", người kia đáp "안녕하세요" giống hệt bản dịch vừa đọc → bị coi là tiếng vọng.
  final bool sharedPhone;

  /// Một micro cho CẢ HAI người (chế độ một máy, tự động): chỉ mở một luồng nhận dạng, câu tiếng Việt là của 'host',
  /// câu tiếng Hàn là của 'guest'.
  final bool autoLanguage;

  HostPipeline({
    required this.settings,
    required this.onCaption,
    required this.onLive,
    required this.onChanged,
    this.logDir,
    this.sttFactory,
    this.routerOverride,
    this.glossary,
    this.onStatus,
    this.onBadNetwork,
    this.onEvent,
    this.onHeard,
    this.sharedPhone = false,
    this.autoLanguage = false,
  });

  static const int maxConcurrentTranslations = 3;

  final CaptionList captions = CaptionList();
  final Map<String, String> sttStatus = {'host': '', 'guest': ''};
  final Map<String, String> live = {'host': '', 'guest': ''};
  final List<String> warnings = [];

  /// Thông báo trạng thái đang có hiệu lực (khóa → chữ), tự xóa khi hết
  final Map<String, String> status = {};

  /// Thông báo đang gửi cho máy khách – gửi lại khi máy khách nối lại.
  final Map<String, String> guestNotices = {};

  void _notifyGuest(String key, String? text) {
    if (text == null) {
      guestNotices.remove(key);
    } else {
      guestNotices[key] = text;
    }
    onStatus?.call(key, text);
  }
  bool internetOk = true;

  /// Câu dịch lỗi tạm thời (mất mạng...) → tự dịch lại khi có mạng, nếu câu chưa quá 60 giây
  /// (Wi-Fi hỏng mà Android vẫn báo có mạng: app mất ~10–20 giây mới nhận ra, 30 giây là quá ngắn)
  final Set<String> _retryable = {};
  static const int retryWindowMs = 60000;

  /// Dung lượng âm thanh đã gửi lên Soniox (byte)
  int get sonioxBytes {
    var total = _closedBytes;
    for (final st in [_host, _guest]) {
      final stt = st?.stt;
      if (stt is SonioxStream) total += stt.bytesSent;
    }
    return total;
  }

  SpeakerStream? _host;
  SpeakerStream? _guest;
  TranslationRouter? _router;
  TranscriptLogger? _transcript;
  IOSink? _metrics;
  int _order = 0;
  int _active = 0;
  final List<Caption> _queue = [];
  final Map<String, int> _lastPublish = {};
  bool _stopped = false;

  /// Độ lớn micro theo thời gian (mili giây, 0..1) trong 15 giây gần nhất, để so ai đang nói.
  final Map<String, List<(int, double)>> _levels = {'host': [], 'guest': []};

  /// Ngưỡng chênh lệch độ lớn (thang 0..1 ≈ 60 dB) để coi là tiếng người kia lọt vào: 0.1 ≈ 6 dB.
  static const double crosstalkMargin = 0.1;
  static const double echoSimilarity = 0.6;

  /// Hai câu ở hai micro dừng cách nhau không quá chừng này (và bắt đầu cách nhau không quá [sameSpeechStartMs]) là
  /// cùng một tiếng nói lọt vào cả hai. Máy thật 24/12: 18/20 câu của máy khách là như vậy, hầu hết lệch
  /// dưới 0,45 giây. Rộng hơn thì câu đáp rất nhanh ("OK") bị bỏ oan.
  static int sameSpeechMs = 500;
  static int sameSpeechStartMs = 1500;
  static const double foreignLouderMargin = 0.05;

  /// Các câu vừa nghe được ở mỗi micro (để tìm câu trùng ở micro kia).
  final Map<String, List<_Heard>> _heard = {'host': [], 'guest': []};

  Set<String> _accepted(String speaker) =>
      settings.englishFor(speaker) ? acceptedLanguages[speaker]! : {ownLanguageOf[speaker]!};

  /// Đã đủ cài đặt để dịch chưa.
  bool get ready => (_router != null || _sonioxTranslates) && _host != null;

  /// Soniox dịch thẳng từ giọng nói (Cài đặt: model chính = Soniox). Model chữ (nếu có) chỉ là dự phòng.
  bool get _sonioxTranslates => settings.sonioxTranslates && routerOverride == null;

  /// Bộ gán chữ dịch Soniox cho từng câu, theo micro và ngôn ngữ đích ('host|ko', 'guest|vi'…).
  final Map<String, SonioxTranslationCollector> _collectors = {};

  SonioxTranslationCollector _collector(String mic, String target) =>
      _collectors.putIfAbsent('$mic|$target', SonioxTranslationCollector.new);

  /// Chữ dịch của Soniox vào đúng bộ theo ngôn ngữ đích; token không ghi ngôn ngữ (hết đoạn, chữ đang nghe rỗng) vào
  /// mọi bộ của micro đó.
  void _addTranslation(String mic, SttToken t) {
    final lang = t.language;
    if (lang == 'vi' || lang == 'ko') return _collector(mic, lang!).add(t);
    for (final e in _collectors.entries) {
      if (e.key.startsWith('$mic|')) e.value.add(t);
    }
  }
  final Map<String, StreamSubscription<SttToken>> _translationSubs = {};

  /// Câu đang chờ chữ dịch của Soniox (id câu → bản dịch, null nếu Soniox không dịch kịp).
  final Map<String, Future<String?>> _sonioxClaims = {};

  SpeakerStream? streamOf(String speaker) => speaker == 'host' ? _host : _guest;

  void start() {
    final problem = settings.missingSetup;
    if (problem != null && sttFactory == null) {
      warnings.add('$problem Vào Cài đặt ở màn hình đầu.');
      onChanged();
      return;
    }
    _router = routerOverride ?? _buildRouter();
    _host = _buildStream('host', 'vi')..start();
    if (!autoLanguage) _guest = _buildStream('guest', 'ko')..start();
    _openLogs();
    _lastActivityMs = _nowMs();
    _sleepTimer = Timer.periodic(sleepCheckEvery, (_) {
      _checkSleep();
      _checkConnectivity();
      _checkWeakSignal();
    });
    onChanged();
  }

  /// Soniox dịch thẳng: chỉ có model dự phòng (null nếu không bật) – dùng khi Soniox không dịch kịp câu nào đó.
  TranslationRouter? _buildRouter() {
    final fallback = settings.fallbackUsable
        ? createTranslator(settings.fallbackProvider, settings.keyFor(settings.fallbackProvider), settings.fallbackModel,
            thinkingMode: settings.thinkingMode)
        : null;
    if (settings.sonioxTranslates && fallback == null) return null;
    final primary = settings.sonioxTranslates
        ? fallback!
        : createTranslator(settings.primaryProvider, settings.keyFor(settings.primaryProvider), settings.primaryModel,
            thinkingMode: settings.thinkingMode);
    return TranslationRouter(
      primary: primary,
      fallback: settings.sonioxTranslates ? null : fallback,
      firstTokenTimeout: Duration(seconds: settings.firstTokenTimeoutS),
      onFatal: (m) {
        warnings.add('Lỗi model dịch – $m');
        onChanged();
      },
    );
  }

  /// Chỉ gợi ý ngôn ngữ của người nói (+ tiếng Anh nếu bên đó chọn): gợi ý cả ngôn ngữ của người kia làm Soniox dễ nghe
  /// nhầm. Tiếng của người kia lọt vào micro vẫn được nhận diện đúng ngôn ngữ nhờ tự nhận diện ngôn ngữ.
  List<String> languageHintsFor(String speaker) => [
        ownLanguageOf[speaker]!,
        if (autoLanguage) targetLanguageOf[speaker]!,
        if (settings.englishFor(speaker)) 'en',
      ];

  SpeakerStream _buildStream(String speaker, String own) {
    final other = own == 'vi' ? 'ko' : 'vi';
    final hints = languageHintsFor(speaker);
    final ladder = buildSonioxRequestLadder(
      languageHints: hints,
      endpointPreset: settings.endpointPreset,
      contextTerms: withBuiltinPlaces([...knownNameTerms(settings.knownNames), ...?glossary?.sttTerms([own, other])]),
      koreanRegister: settings.koreanRegister,
      vietnameseAddress: settings.vietnameseAddress,
      translation: settings.sonioxTranslates ? sonioxTranslationConfig(target: autoLanguage ? null : other) : null,
    );
    final stt = sttFactory?.call(speaker, own) ??
        SonioxStream(
          apiKey: settings.sonioxKey,
          label: speaker,
          // Soniox từ chối cấu hình (lỗi 400) → lùi nấc: v6 + bối cảnh → v6 không bối cảnh → v5; hai micro chung nấc
          startRequest: ladder.first,
          fallbackRequests: ladder.sublist(1),
          tierLabels: sonioxTierLabels,
          tier: _sonioxTier,
          compress: settings.compressAudio,
          onEvent: (line) => onEvent?.call(line),
        );
    for (final k in [..._collectors.keys.where((k) => k.startsWith('$speaker|'))]) {
      _collectors.remove(k)!.close();
    }
    unawaited(_translationSubs.remove(speaker)?.cancel());
    if (settings.sonioxTranslates && stt is SttTranslationSource) {
      for (final target in autoLanguage ? const ['vi', 'ko'] : [other]) {
        _collector(speaker, target);
      }
      _translationSubs[speaker] = (stt as SttTranslationSource).translations.listen((t) => _addTranslation(speaker, t));
    }
    return SpeakerStream(
      speaker: speaker,
      ownLanguage: own,
      otherOwnLanguage: autoLanguage ? other : null,
      acceptedLanguages: autoLanguage ? {own, other} : _accepted(speaker),
      stt: stt,
      onSentence: (s) => _onSentence(s, speaker, own),
      onLive: (text) {
        if (autoLanguage) return _onAutoLive(text);
        // Chỉ tính khi chữ đổi (chữ cũ được hiện lại liên tục không phải là có người đang nói)
        if (text.isNotEmpty && text != live[speaker]) _lastActivityMs = _nowMs();
        live[speaker] = text;
        onLive(speaker, text);
        onChanged();
      },
      onStatus: (st) {
        sttStatus[speaker] = st;
        if (st.startsWith('fatal:')) warnings.add('Nhận dạng giọng nói dừng: ${st.substring(6).trim()}');
        onChanged();
      },
    );
  }

  /// Chữ đang nghe của micro chung: hiện ở phía người nói ngôn ngữ đó (chưa rõ ngôn ngữ thì giữ phía đang hiện).
  void _onAutoLive(String text) {
    final lang = _host?.liveLanguage;
    final speaker = lang == 'vi' ? 'host' : (lang == 'ko' ? 'guest' : (live['guest']!.isNotEmpty ? 'guest' : 'host'));
    final other = speaker == 'host' ? 'guest' : 'host';
    if (live[speaker] == text && live[other]!.isEmpty) return;
    if (text.isNotEmpty) _lastActivityMs = _nowMs();
    live[speaker] = text;
    live[other] = '';
    onLive(speaker, text);
    onChanged();
  }

  /// Một máy, tự động: ngừng / lại gửi micro cho nhận dạng (lúc loa đang đọc bản dịch). Ngừng thì chốt luôn câu đang
  /// nghe dở – không còn âm thanh nên Soniox sẽ không tự báo hết câu.
  void setMuted(bool on) => _host?.setMuted(on);

  /// Micro đang thu tiếng nói (to hơn tiếng ồn nền) ngay lúc này – biết sớm hơn chữ của Soniox khoảng nửa giây.
  bool get voiceNow => _isVoice('host');

  void addHostAudio(Uint8List pcm) {
    _recordLevel('host', pcm);
    if (sleeping) return _sleepAudio('host', pcm);
    _host?.addAudio(pcm);
  }

  /// Soniox của micro này đang chậm bao nhiêu so với âm thanh đã nhận (null = không đo được / chưa nối).
  int? sttLagMs(String speaker) {
    final stt = (speaker == 'host' ? _host : _guest)?.stt;
    if (stt is! SonioxStream || !stt.connected || !stt.hasLag) return null;
    return stt.lagMs;
  }

  /// Nấc cấu hình Soniox chung cho hai micro (xem [SonioxTier]).
  final SonioxTier _sonioxTier = SonioxTier();

  void addGuestAudio(Uint8List pcm) {
    _recordLevel('guest', pcm);
    if (sleeping) return _sleepAudio('guest', pcm);
    _guest?.addAudio(pcm);
  }

  /// Âm thanh máy khách đã nén sẵn (5.40): không giải nén, chỉ dùng độ to đi kèm.
  void addGuestOpus(OpusChunk chunk) {
    _noteLevel('guest', chunk.level);
    if (sleeping) return _sleepAudio('guest', chunk);
    _guest?.addOpus(chunk);
  }

  /// Máy khách nên gửi âm thanh kiểu nào: 0 = gốc, còn lại = Opus chừng này kbps; null = chưa biết (đang tạm dừng / tự
  /// nghỉ, giữ như cũ).
  int? get guestOpusKbps {
    final stt = _guest?.stt;
    if (stt == null) return null;
    if (stt is! OpusAudioSink || !(stt as OpusAudioSink).acceptsOpus) return 0;
    return (stt is SonioxStream && stt.lowBandwidthWanted ? opusLowBitrate : opusNormalBitrate) ~/ 1000;
  }

  /// Sắp nhận [ms] âm thanh máy khách gửi bù dồn một lượt.
  void expectGuestCatchUp(int ms) {
    final stt = _guest?.stt;
    if (stt is SonioxStream) stt.expectCatchUp(ms);
  }

  void _recordLevel(String speaker, Uint8List pcm) => _noteLevel(speaker, pcmLevel(pcm));

  void _noteLevel(String speaker, double level) {
    final list = _levels[speaker]!;
    final now = _nowMs();
    list.add((now, level));
    while (list.isNotEmpty && now - list.first.$1 > 15000) {
      list.removeAt(0);
    }
  }

  double? _meanLevel(String speaker, int fromMs, int toMs) {
    var sum = 0.0;
    var n = 0;
    for (final (t, level) in _levels[speaker]!) {
      if (t >= fromMs && t <= toMs) {
        sum += level;
        n++;
      }
    }
    return n == 0 ? null : sum / n;
  }

  // ---------------------------------------------------------------- tiếng đọc lọt vào micro

  /// Lúc mỗi máy đang đọc bản dịch vào tai nghe ('host' = máy chủ, 'guest' = máy khách) – tiếng đọc lọt ngược vào
  /// micro của CHÍNH máy đó. Máy khách báo qua gói điều khiển {'tts': 'start' | 'done'}.
  final Map<String, List<_Playback>> _playback = {'host': [], 'guest': []};

  /// Sau khi đọc xong vẫn coi là "vừa đọc" thêm chừng này (Soniox chốt chữ chậm hơn tiếng ~1 giây).
  static int playbackTailMs = 1000;

  /// Câu "ngắn" (dễ là tiếng đọc bị nghe nhầm): tối đa chừng này từ và chữ cái.
  static int phantomMaxWords = 3;
  static int phantomMaxLetters = 15;

  /// [speaker] = máy đang đọc ('host' / 'guest'); [captionId] = câu đang đọc (để so chữ).
  void notePlayback(String speaker, {required bool playing, String? captionId}) {
    final list = _playback[speaker];
    if (list == null) return;
    final now = _nowMs();
    if (list.isNotEmpty && list.last.endMs == null) list.last.endMs = now;
    if (playing) {
      var text = '';
      if (captionId != null) {
        for (final c in captions.items.reversed) {
          if (c.id == captionId) {
            text = c.translatedText;
            break;
          }
        }
      }
      list.add(_Playback(now, text));
    }
    while (list.length > 10) {
      list.removeAt(0);
    }
  }

  /// Chữ của lần đọc trùng khoảng [fromMs]..[toMs] trên máy [speaker] (null = không đọc gì lúc đó).
  String? _playedDuring(String speaker, int fromMs, int toMs) {
    final now = _nowMs();
    for (final p in (_playback[speaker] ?? const <_Playback>[]).reversed) {
      final end = (p.endMs ?? now) + playbackTailMs;
      if (fromMs <= end && toMs >= p.startMs - 200) return p.text;
    }
    return null;
  }

  static bool _isShort(CompletedSentence s) {
    final letters = s.text.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '').length;
    final words = s.text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
    return words <= phantomMaxWords && letters <= phantomMaxLetters;
  }

  /// Lý do không dịch câu này (null = dịch).
  String? _ignoreReason(CompletedSentence s, String speaker) {
    // Câu không có chữ / số nào (chỉ còn ký tự lỗi, dấu câu, "<end>" sót lại…): không gửi đi dịch ra "[?]"
    final core = s.text.replaceAll(RegExp(r'<(end|fin)>'), '');
    if (!RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(core)) return 'noise';
    // Micro chung: câu hoàn toàn bằng tiếng Anh không biết là của ai nên không dịch
    if (autoLanguage && s.language == 'en') return 'other_language';
    if (!_accepted(speaker).contains(s.language)) return 'other_language';
    if (sharedPhone) return null;
    // Quy tắc 2: câu gần giống bản dịch vừa đọc vào tai chính người này
    final now = _nowMs();
    for (final c in captions.items.reversed) {
      if (c.speaker == speaker || !c.isFinal || c.ignored || c.translatedMs == null) continue;
      final windowMs = 6000 + 120 * c.translatedText.length;
      if (now - c.translatedMs! > windowMs) continue;
      if (textSimilarity(s.text, c.translatedText) >= echoSimilarity) return 'echo';
    }
    // Quy tắc 2b: câu RẤT NGẮN nói đúng lúc máy này đang đọc bản dịch vào tai nghe → gần như chắc là tiếng đọc lọt
    // vào micro bị nghe nhầm (máy thật: sau mỗi câu "Đừng lo lắng" đọc vào Galaxy Buds lại hiện "Hi." → "안녕").
    // Chỉ khi câu là tiếng Anh (không phải tiếng của người dùng micro này) hoặc giống một phần câu đang đọc;
    // câu dài hơn / nói tiếng mình bình thường trong lúc đang đọc vẫn được dịch.
    if (_isShort(s)) {
      final from = ((s.timestamp - s.durationS) * 1000).round() - 800;
      final to = (s.speechEndTime * 1000).round() - 300;
      final played = _playedDuring(speaker, from, to < from ? from : to);
      if (played != null &&
          (s.language != ownLanguageOf[speaker] || (played.isNotEmpty && textSimilarity(s.text, played) >= 0.3))) {
        return 'echo';
      }
    }
    if (s.language == 'en') {
      final other = speaker == 'host' ? 'guest' : 'host';
      final end = (s.speechEndTime * 1000).round();
      final start = ((s.timestamp - s.durationS) * 1000).round() - 800;
      final mine = _meanLevel(speaker, start, end);
      final theirs = _meanLevel(other, start, end);
      if (mine != null && theirs != null && theirs - mine > crosstalkMargin) return 'crosstalk';
    }
    return null;
  }

  /// Quy tắc 3 – một tiếng nói lọt vào cả hai micro: chỉ giữ một câu. Trước 5.38 cả hai cùng được dịch và đọc, câu ở
  /// micro nghe lọt còn hay sai hẳn ("안녕하세요" → "I know I see you").
  /// - Nhỏ hơn rõ rệt (6 dB) → câu lọt. Hai câu rất ngắn, mỗi người nói tiếng của mình ("Ừ" / "네") thì giữ cả hai.
  /// - To ngang nhau (tiếng Anh không to hơn 3 dB): giữ câu đúng tiếng của người dùng micro đó, bỏ câu tiếng Anh; hoặc một trong hai câu giống nhau.
  /// - Còn lại (hai người thật sự nói cùng lúc) → giữ cả hai.
  /// Trả về true nếu bỏ câu mới [c]; câu cũ ở micro kia thua thì được rút lại (thường chưa dịch xong).
  bool _dropDuplicate(Caption c, CompletedSentence s, String speaker) {
    final me = _Heard(((s.timestamp - s.durationS) * 1000).round(), (s.speechEndTime * 1000).round(), _isShort(s), c);
    final mine = _heard[speaker]!..add(me);
    if (mine.length > 6) mine.removeAt(0);
    final other = speaker == 'host' ? 'guest' : 'host';
    for (final o in _heard[other]!.reversed) {
      if (o.caption.ignored || (o.end - me.end).abs() > sameSpeechMs || (o.start - me.start).abs() > sameSpeechStartMs) {
        continue;
      }
      final from = min(o.start, me.start) - 800;
      final to = max(o.end, me.end);
      final a = _meanLevel(speaker, from, to);
      final b = _meanLevel(other, from, to);
      final louder = a == null || b == null ? 0.0 : a - b;
      final own = s.language == ownLanguageOf[speaker];
      final otherOwn = o.caption.sourceLang == ownLanguageOf[other];
      final bool dropMe;
      if (own && otherOwn) {
        if (louder.abs() <= crosstalkMargin || (me.short && o.short)) continue;
        dropMe = louder < 0;
      } else if (louder.abs() > crosstalkMargin) {
        dropMe = louder < 0;
      } else if (own != otherOwn) {
        // Người dùng cũng hay nói hẳn bằng tiếng Anh: micro nghe tiếng Anh to hơn (3 dB) thì đó là người nói thật, câu
        // tiếng Hàn / Việt ở micro kia mới là nghe nhầm.
        final foreignLouder = own ? -louder : louder;
        dropMe = foreignLouder > foreignLouderMargin ? own : !own;
      } else if (textSimilarity(s.text, o.caption.sourceText) >= echoSimilarity) {
        dropMe = louder <= 0;
      } else {
        continue;
      }
      final tooLate = !dropMe && o.caption.isFinal; // câu kia đã dịch xong, có thể đang đọc: không rút được nữa
      if (tooLate && !own) return true; // đã đọc một câu rồi, đừng đọc thêm câu nghe nhầm
      if (tooLate) continue;
      onEvent?.call('Một tiếng nói lọt vào cả hai micro → bỏ câu ở micro '
          '${(dropMe ? speaker : other) == 'host' ? 'Tôi' : 'Đối tác'} (chênh ${(louder.abs() * 60).round()} dB)');
      if (dropMe) return true;
      _queue.remove(o.caption);
      o.caption
        ..ignored = true
        ..ignoreReason = 'crosstalk'
        ..isFinal = true;
      _publish(o.caption, force: true);
      return false;
    }
    return false;
  }

  // ---------------------------------------------------------------- câu → dịch

  void _onSentence(CompletedSentence s, String speaker, String own) {
    if (_stopped) return;
    final micOf = speaker;
    if (autoLanguage) speaker = s.language == 'ko' ? 'guest' : 'host';
    _lastActivityMs = _nowMs();
    final caption = Caption(
      id: s.sentenceId,
      order: ++_order,
      speaker: speaker,
      sourceLang: s.language,
      sourceText: s.text,
      speechEndMs: (s.speechEndTime * 1000).round(),
      flags: [if (s.isFallbackSplit) 'incomplete'],
      confidence: streamOf(micOf)?.sentenceConfidence,
    );
    var reason = _ignoreReason(s, speaker);
    if (reason == null && !sharedPhone && !autoLanguage && _dropDuplicate(caption, s, speaker)) reason = 'crosstalk';
    onHeard?.call(micOf, reason, caption.confidence);
    if (reason != null && reason != 'crosstalk') {
      onEvent?.call('Bỏ một câu ở micro ${micOf == 'host' ? 'Tôi' : 'Đối tác'}: $reason (${s.language}, ${s.wordCount} chữ)');
    }
    // Soniox dịch thẳng: câu nào cũng "nhận" phần chữ dịch của nó (câu bỏ qua cũng nhận, để chữ dịch không bị gán
    // nhầm sang câu sau)
    final collector = _collectors['$micOf|${targetLanguageOf[speaker]}'];
    if (collector != null) {
      final stream = micOf == 'host' ? _host : _guest;
      final claim = collector.claim(
        moreComing: () => stream?.hasPendingSpeech ?? false,
        ignored: reason != null,
        onProgress: reason != null
            ? null
            : (text) {
                if (text.isEmpty || caption.isFinal) return;
                caption
                  ..translatedText = text
                  ..modelName = 'Soniox';
                _publish(caption);
              },
      );
      if (reason == null) {
        _sonioxClaims[caption.id] = claim;
      } else {
        unawaited(claim.then((_) {}, onError: (Object _) {}));
      }
    }
    if (reason != null) {
      caption
        ..ignored = true
        ..ignoreReason = reason
        ..isFinal = true;
      _publish(caption, force: true);
      return;
    }
    caption.targetLang = targetLanguageOf[speaker];
    _publish(caption, force: true);
    _queue.add(caption);
    _pump();
  }

  void _pump() {
    while (!_stopped && _active < maxConcurrentTranslations && _queue.isNotEmpty) {
      final c = _queue.removeAt(0);
      _active++;
      unawaited(_translate(c).whenComplete(() {
        _active--;
        _pump();
      }));
    }
  }

  /// Các câu ngay trước [c] (cả hai người, tối đa [maxContextLines] câu trong 3 phút) để model hiểu đang nói về ai, cái gì. Chỉ dùng câu gốc đã
  /// chốt; bỏ câu không dịch (tiếng vọng, nhiễu) và câu có ký tự hỏng. Không chờ câu trước dịch xong.
  List<ContextLine> contextFor(Caption c) {
    final out = <ContextLine>[];
    for (final p in captions.items.reversed) {
      if (p.order >= c.order) continue;
      if (c.speechEndMs - p.speechEndMs > contextWindowMs || out.length >= maxContextLines) break;
      if (p.ignored || p.sourceText.contains('\uFFFD') || p.sourceText.contains('<end>')) continue;
      out.add(ContextLine(sameSpeaker: p.speaker == c.speaker, text: p.sourceText));
    }
    return out.reversed.toList();
  }

  /// Soniox dịch thẳng: chờ chữ dịch của câu này. true = đã có bản dịch (xong); false = Soniox không dịch kịp → dùng
  /// model dự phòng (nếu có).
  Future<bool> _translateWithSoniox(Caption c, Future<String?> claim) async {
    final started = _nowMs();
    String? text;
    try {
      text = await claim;
    } catch (_) {}
    if (_stopped || c.ignored) return true;
    final problem = text == null ? 'Soniox không trả bản dịch' : suspiciousTranslation(c.sourceText, text, c.targetLang!);
    if (problem == null) {
      c
        ..translatedText = localThousands(text!, c.sourceText, c.targetLang!)
        ..modelName = 'Soniox'
        ..firstTokenMs = _nowMs() - started;
      _checkNumbers(c);
      _finish(c);
      return true;
    }
    onEvent?.call('Soniox chưa dịch được một câu ($problem)${_router == null ? '' : ' – dùng model dự phòng'}');
    if (_router != null) return false;
    c.flags.add('translation_error');
    c.error = '$problem. Bật model dự phòng trong Cài đặt để dịch bù những câu này.';
    _finish(c);
    return true;
  }

  void _checkNumbers(Caption c) {
    final check = checkNumbersSpoken(c.sourceText, c.sourceLang, c.translatedText, c.targetLang!);
    if (!check.ok) {
      c.flags.add('number_mismatch');
      c.sourceHighlights = [for (final m in check.missingInTarget) [m.start, m.end]];
      c.targetHighlights = [for (final m in check.unmatchedTarget) [m.start, m.end]];
    }
  }

  void _finish(Caption c) {
    c
      ..isFinal = true
      ..translatedMs = _nowMs();
    _publish(c, force: true);
    _log(c);
  }

  Future<void> _translate(Caption c) async {
    final claim = _sonioxClaims.remove(c.id);
    if (claim != null && await _translateWithSoniox(c, claim)) return;
    final router = _router;
    if (router == null) return;
    final viaSoniox = claim != null;
    final g = glossary;
    final entries = (g == null || c.sourceLang == 'en') ? const <GlossaryEntry>[] : g.findInText(c.sourceText, c.sourceLang);
    final context = settings.useContext ? contextFor(c) : const <ContextLine>[];
    final message = buildTranslationMessage(
      c.sourceText,
      c.sourceLang,
      c.targetLang!,
      glossaryEntries: entries,
      koreanRegister: settings.koreanRegister,
      isIncomplete: c.flags.contains('incomplete'),
      address: settings.vietnameseAddress,
      speakerIsHost: c.speaker == 'host',
      context: context,
      knownNames: settings.knownNames,
    );
    try {
      final r = await router.translate(
        message,
        onPartial: (text, model) {
          if (c.ignored) return;
          c.translatedText = localThousands(text, c.sourceText, c.targetLang!);
          c.modelName = model;
          _publish(c);
        },
        validate: (text) =>
            suspiciousTranslation(c.sourceText, text, c.targetLang!, withContext: context.isNotEmpty),
      );
      if (c.ignored) return; // trong lúc dịch mới biết là tiếng người kia lọt vào micro
      c
        ..translatedText = localThousands(r.text, c.sourceText, c.targetLang!)
        ..modelName = r.modelName
        ..usedFallback = r.usedFallback || viaSoniox
        ..firstTokenMs = r.firstTokenMs;
      if (r.truncated) c.flags.add('truncated');
      _checkNumbers(c);
    } on TranslationError catch (e) {
      if (c.ignored) return;
      c.flags.add('translation_error');
      c.error = e.message;
      if (!e.fatal) _retryable.add(c.id);
    } catch (e) {
      if (c.ignored) return;
      c.flags.add('translation_error');
      c.error = '$e';
    }
    _finish(c);
  }

  /// Gửi cập nhật phụ đề; bản dịch đang hiện dần thì tối đa ~8 lần/giây.
  void _publish(Caption c, {bool force = false}) {
    if (_stopped) return;
    final now = _nowMs();
    if (!force && now - (_lastPublish[c.id] ?? 0) < 120) return;
    _lastPublish[c.id] = now;
    captions.upsert(c);
    onCaption(c);
    onChanged();
  }

  // ---------------------------------------------------------------- mất / có lại internet

  void setInternet(bool ok) {
    if (ok == internetOk) return;
    internetOk = ok;
    // Android vừa báo đổi trạng thái: tính lại từ đầu việc "có mạng mà không vào được internet"
    noInternetSeen = false;
    _sttDownSinceMs = null;
    if (!ok) {
      status['internet'] = 'Máy chủ mất internet – chưa nhận dạng và dịch được. Có mạng lại sẽ tự chạy tiếp.';
      _notifyGuest('internet', 'Mất internet nên tạm ngừng dịch. Có mạng lại sẽ tự chạy tiếp.');
    } else {
      status.remove('internet');
      _notifyGuest('internet', null);
      retryRecentFailures();
    }
    onChanged();
  }

  /// Dịch lại các câu vừa lỗi tạm thời (trong 30 giây gần nhất).
  void retryRecentFailures() {
    final now = _nowMs();
    for (final c in captions.items) {
      if (!_retryable.remove(c.id)) continue;
      if (now - c.speechEndMs > retryWindowMs) continue;
      c.flags.remove('translation_error');
      c
        ..error = null
        ..isFinal = false
        ..translatedMs = null
        ..translatedText = '';
      _publish(c, force: true);
      _queue.add(c);
    }
    _pump();
  }

  // ---------------------------------------------------------------- có mạng mà không vào được internet

  /// Soniox nối mãi không được trong chừng này thời gian (dù Android báo có internet) → coi như không có internet.
  static Duration internetTroubleAfter = const Duration(seconds: 8);

  /// Android báo có internet nhưng app không vào được (Wi-Fi quán đứt đường truyền, đi xa router sóng còn 1 vạch,
  /// Wi-Fi bắt đăng nhập…). Android có thể mất cả phút mới tự nhận ra và chuyển sang 4G.
  bool noInternetSeen = false;
  int? _sttDownSinceMs;
  int _lastBadNetworkReportMs = 0;

  void _checkConnectivity() {
    if (_stopped || paused || _host == null) {
      _sttDownSinceMs = null;
      return;
    }
    final st = sttStatus.values;
    if (st.any((s) => s.startsWith('fatal'))) return; // sai key / hết tiền: không phải chuyện mạng
    final now = _nowMs();
    if (st.any((s) => s == 'connected')) {
      _sttDownSinceMs = null;
      if (noInternetSeen) {
        noInternetSeen = false;
        status.remove('internet');
        _notifyGuest('internet', null);
        retryRecentFailures();
        onChanged();
      }
      return;
    }
    if (!internetOk) return; // Android đã báo mất internet → đã có thông báo
    final since = _sttDownSinceMs ??= now;
    if (now - since < internetTroubleAfter.inMilliseconds) return;
    if (!noInternetSeen) {
      noInternetSeen = true;
      status['internet'] = 'Máy chủ có mạng nhưng không vào được internet (Wi-Fi không có internet / sóng Wi-Fi quá yếu?) '
          '– đang thử lại. Nếu lâu không được: tắt Wi-Fi để dùng 4G.';
      _notifyGuest('internet', 'Mất internet nên tạm ngừng dịch. Có mạng lại sẽ tự chạy tiếp.');
      onChanged();
    }
    // Nhờ Android kiểm tra lại mạng ngay (mạng hỏng → Android chuyển sang 4G), lặp lại mỗi 20 giây khi vẫn chưa được
    if (now - _lastBadNetworkReportMs >= 20000) {
      _lastBadNetworkReportMs = now;
      onBadNetwork?.call();
    }
  }

  /// Sóng yếu: mạng gửi lên không theo kịp âm thanh. Soniox tự chuyển sang âm thanh nén (nhẹ hơn 4 lần).
  /// - Câu dịch đang chậm (hoặc vừa chuyển âm thanh nén): báo cả hai máy; ổn lại 10 giây mới tắt (không nhấp nháy).
  /// - Đang dùng âm thanh nén mà không chậm: chỉ ghi trên máy chủ (để biết vì sao nhận dạng có thể kém hơn).
  bool weakSignal = false;
  int _weakOkSinceMs = 0;
  int _weakSinceMs = 0;
  int _lowSwitchesSeen = 0;
  int _lowSwitchAtMs = 0;
  bool _wasLow = false;

  /// Tốc độ gửi âm thanh lên Soniox (byte/giây, trung bình ~5 giây gần nhất) – ghi vào nhật ký khi báo sóng yếu
  final List<(int, int)> _sentSamples = [];

  int get uploadBytesPerSec {
    if (_sentSamples.length < 2) return 0;
    final (t0, b0) = _sentSamples.first;
    final (t1, b1) = _sentSamples.last;
    return t1 > t0 ? ((b1 - b0) * 1000 / (t1 - t0)).round() : 0;
  }

  static String _who(String speaker) => speaker == 'host' ? 'Tôi' : 'Đối tác';

  void _checkWeakSignal() {
    var low = false;
    var lag = 0;
    var switches = 0;
    var slowStream = false;
    final slowWho = <String>[];
    final lowWho = <String>[];
    if (!_stopped && !paused) {
      for (final st in [_host, _guest]) {
        final stt = st?.stt;
        if (stt is SonioxStream) {
          switches += stt.lowBandwidthSwitches;
          if (!stt.connected) {
            // Đang nối lại giữa lúc dùng âm thanh nhẹ: phiên mới vẫn là âm thanh nhẹ, không báo "trở lại" (5.34)
            if (_wasLow && stt.lowBandwidthWanted) {
              low = true;
              lowWho.add(_who(st!.speaker));
            }
            continue;
          }
          if (stt.lowBandwidth) {
            low = true;
            lowWho.add(_who(st!.speaker));
          }
          if (stt.lagMs > lag) lag = stt.lagMs;
          if (stt.slowNow) {
            slowStream = true;
            slowWho.add('${_who(st!.speaker)} trễ ${(stt.lagMs / 1000).toStringAsFixed(1)} giây');
          }
        }
      }
    }
    final now = _nowMs();
    _sentSamples.add((now, sonioxBytes));
    while (_sentSamples.length > 6) {
      _sentSamples.removeAt(0);
    }
    if (switches > _lowSwitchesSeen) _lowSwitchAtMs = now;
    _lowSwitchesSeen = switches;
    // Chậm thật: trễ cao LIÊN TỤC vài giây (xem [SonioxStream.slowNow]), hoặc vừa phải chuyển âm thanh nhẹ.
    // Một lần đo cao thoáng qua (Soniox trả chậm một nhịp, vừa nối lại gửi dồn âm thanh) không tính.
    final slow = slowStream || (_lowSwitchAtMs > 0 && now - _lowSwitchAtMs < 5000);
    final kbps = (uploadBytesPerSec / 1024).round();
    var changed = false;
    if (slow) {
      _weakOkSinceMs = 0;
      if (!weakSignal) {
        weakSignal = true;
        _weakSinceMs = now;
        onEvent?.call('Mạng gửi lên chậm: ${slowWho.isEmpty ? 'vừa chuyển âm thanh nhẹ' : slowWho.join(', ')}'
            ' · đang gửi $kbps KB/s (hai micro cần ~${settings.compressAudio ? 16 : 64} KB/s, âm thanh nhẹ ~8–16 KB/s)');
        _notifyGuest('weak', 'Sóng yếu nên bản dịch có thể hơi chậm.');
        changed = true;
      }
    } else if (weakSignal) {
      if (_weakOkSinceMs == 0) _weakOkSinceMs = now;
      if (now - _weakOkSinceMs >= 10000) {
        weakSignal = false;
        onEvent?.call('Mạng gửi lên ổn lại (chậm khoảng ${((_weakOkSinceMs - _weakSinceMs) / 1000).round()} giây)');
        _notifyGuest('weak', null);
        changed = true;
      }
    }
    if (low != _wasLow && !paused && !_stopped) {
      _wasLow = low;
      onEvent?.call(low
          ? 'Chuyển sang âm thanh nhẹ (tiết kiệm mạng): micro ${lowWho.join(', ')} · đang gửi $kbps KB/s'
          : 'Trở lại âm thanh thường');
    }
    final String? text;
    if (low) {
      text = 'Sóng yếu: đã chuyển sang âm thanh nhẹ (tiết kiệm mạng) – nhận dạng có thể kém hơn một chút'
          '${weakSignal ? ', câu dịch có thể chậm vài giây' : ''}. Sóng tốt lại sẽ tự trở về bình thường.';
    } else if (weakSignal) {
      text = 'Sóng yếu: mạng gửi lên chậm${lag > 1000 ? ' – câu dịch đang chậm khoảng ${(lag / 1000).round()} giây' : ''}.';
    } else {
      text = null;
    }
    if (status['weak'] != text) {
      if (text == null) {
        status.remove('weak');
      } else {
        status['weak'] = text;
      }
      changed = true;
    }
    if (changed) onChanged();
  }

  // ---------------------------------------------------------------- tạm dừng

  /// Đang tạm dừng: không nhận dạng (đóng cả hai phiên Soniox), không dịch câu mới – đỡ tốn pin và dữ liệu.
  bool paused = false;
  bool _hostPtt = false;
  bool _guestPtt = false;

  /// Tạm dừng: câu đang nói dở được chốt và dịch nốt; sau đó không nghe gì nữa cho tới [resume].
  Future<void> pause({bool auto = false}) async {
    if (_stopped) return;
    if (paused) {
      // Đang tự nghỉ mà người dùng bấm Tạm dừng: thành tạm dừng thật (không tự chạy lại khi có tiếng nói)
      if (!auto && sleeping) _clearSleep();
      return;
    }
    if (_host == null) return;
    paused = true;
    if (auto) {
      sleeping = true;
      final minutes = ((autoSleepAfter?.inSeconds ?? 0) / 60).ceil();
      status['sleep'] = 'Không ai nói $minutes phút – tạm nghỉ nhận dạng cho đỡ tốn pin và dữ liệu. '
          'Cứ nói là tự chạy lại (câu đầu chậm hơn 1–2 giây).';
      _notifyGuest('sleep', 'Lâu không ai nói nên phần dịch đang nghỉ. Cứ nói là tự chạy lại.');
    }
    final streams = [_host, _guest];
    _hostPtt = _host?.pushToTalk ?? false;
    _guestPtt = _guest?.pushToTalk ?? false;
    for (final st in streams) {
      final stt = st?.stt;
      if (stt is SonioxStream) {
        _closedBytes += stt.bytesSent;
        _closedHandovers += stt.handovers;
      }
    }
    _host = null;
    _guest = null;
    for (final st in streams) {
      try {
        st?.flush();
      } catch (_) {}
    }
    live['host'] = '';
    live['guest'] = '';
    onLive('host', '');
    onLive('guest', '');
    onChanged();
    for (final st in streams) {
      try {
        await st?.stop();
      } catch (_) {}
    }
  }

  /// Chạy lại sau [pause]: mở lại hai phiên nhận dạng (mất ~1–2 giây để nối Soniox).
  void resume() {
    if (!paused || _stopped) return;
    final wasSleeping = sleeping;
    final preroll = {for (final e in _preroll.entries) e.key: List<Object>.of(e.value)};
    if (sleeping) _clearSleep();
    paused = false;
    _lastActivityMs = _nowMs();
    _host = _buildStream('host', 'vi')
      ..setPushToTalk(_hostPtt)
      ..start();
    if (!autoLanguage) {
      _guest = _buildStream('guest', 'ko')
        ..setPushToTalk(_guestPtt)
        ..start();
    }
    if (wasSleeping) {
      // Tiếng nói vừa đánh thức (khoảng 1 giây trước) được gửi bù – không mất chữ đầu câu
      for (final (stream, chunks) in [(_host, preroll['host']!), (_guest, preroll['guest']!)]) {
        for (final chunk in chunks) {
          chunk is OpusChunk ? stream?.addOpus(chunk) : stream?.addAudio(chunk as Uint8List);
        }
      }
    }
    onChanged();
  }

  // ---------------------------------------------------------------- tự nghỉ khi im lặng lâu

  /// Đang tự nghỉ: không ai nói một lúc lâu → đóng Soniox (micro vẫn mở để nghe), có tiếng nói → tự chạy lại.
  /// Khác "Tạm dừng" (người dùng bấm): tạm dừng tắt cả micro và chỉ chạy lại khi bấm Tiếp tục.
  bool sleeping = false;
  int _lastActivityMs = 0;
  Timer? _sleepTimer;
  static Duration sleepCheckEvery = const Duration(seconds: 1);

  /// Test đặt thời gian ngắn hơn; null = theo cài đặt.
  static Duration? debugAutoSleepAfter;

  Duration? get autoSleepAfter =>
      debugAutoSleepAfter ?? (settings.autoSleepMin > 0 ? Duration(minutes: settings.autoSleepMin) : null);

  /// Giữ ~1 giây âm thanh gần nhất lúc nghỉ, để gửi bù khi tự chạy lại.
  final Map<String, List<Object>> _preroll = {'host': [], 'guest': []};
  static const int prerollChunks = 10;

  /// Tiếng nói để đánh thức: to hơn tiếng ồn nền [wakeMargin] (≈ 9 dB) và tối thiểu [wakeMinLevel] (≈ -39 dBFS),
  /// liền [wakeChunks] gói (300 ms) – tiếng động ngắn (cửa đóng, ly chạm bàn) không đánh thức.
  static const double wakeMinLevel = 0.35;
  static const double wakeMargin = 0.15;
  static const int wakeChunks = 3;

  /// Số lần tự nghỉ / tự chạy lại (để xem trong mục chẩn đoán)
  int sleeps = 0;
  int wakes = 0;

  void _checkSleep() {
    if (_stopped || paused || sleeping || _host == null) return;
    final after = autoSleepAfter;
    if (after == null) return;
    // "Giữ để nói": người dùng tự bấm khi nói, không cần nghỉ
    if ((_host?.pushToTalk ?? false) || (_guest?.pushToTalk ?? false)) return;
    if (_active > 0 || _queue.isNotEmpty) return;
    if (_nowMs() - _lastActivityMs < after.inMilliseconds) return;
    sleeps++;
    unawaited(pause(auto: true));
  }

  void _clearSleep() {
    sleeping = false;
    status.remove('sleep');
    _notifyGuest('sleep', null);
    for (final b in _preroll.values) {
      b.clear();
    }
  }

  void _sleepAudio(String speaker, Object pcm) {
    final buf = _preroll[speaker]!..add(pcm);
    while (buf.length > prerollChunks) {
      buf.removeAt(0);
    }
    if (_isVoice(speaker)) wake();
  }

  bool _isVoice(String speaker) {
    final list = _levels[speaker]!;
    if (list.length < wakeChunks) return false;
    final now = _nowMs();
    final recent = [
      for (final (t, l) in list)
        if (now - t <= 10000) l
    ]..sort();
    // Tiếng ồn nền: mức thấp thứ 20% trong 10 giây gần nhất
    final floor = recent.length >= 10 ? recent[(recent.length * 0.2).floor()] : 0.0;
    final need = max(wakeMinLevel, floor + wakeMargin);
    for (var i = list.length - wakeChunks; i < list.length; i++) {
      if (list[i].$2 < need) return false;
    }
    return true;
  }

  /// Có tiếng nói / người dùng đổi chế độ nói trong lúc tự nghỉ → chạy lại.
  void wake() {
    if (!sleeping || _stopped) return;
    wakes++;
    resume();
  }

  // ---------------------------------------------------------------- đổi mạng (Wi-Fi ↔ 4G)

  /// Điện thoại vừa đổi mạng internet: chuyển hai phiên Soniox và kết nối dịch sang mạng mới.
  void networkChanged() {
    translatorsNetworkChanged();
    for (final st in [_host, _guest]) {
      final stt = st?.stt;
      if (stt is SonioxStream) stt.networkChanged();
    }
  }

  /// Dung lượng / số lần chuyển mạng của các phiên Soniox đã đóng (tạm dừng, tự nghỉ)
  int _closedBytes = 0;
  int _closedHandovers = 0;

  /// Số lần đã chuyển phiên Soniox sang mạng mới mà không ngắt
  int get sonioxHandovers {
    var n = _closedHandovers;
    for (final st in [_host, _guest]) {
      final stt = st?.stt;
      if (stt is SonioxStream) n += stt.handovers;
    }
    return n;
  }

  // ---------------------------------------------------------------- chế độ nói

  void setPushToTalk(String speaker, bool on) {
    if (paused) {
      // Ghi nhớ để áp dụng khi tiếp tục
      if (speaker == 'host') {
        _hostPtt = on;
      } else {
        _guestPtt = on;
      }
    }
    streamOf(speaker)?.setPushToTalk(on);
    if (on && sleeping) wake();
    onChanged();
  }

  void press(String speaker) {
    _lastActivityMs = _nowMs();
    if (sleeping) wake();
    streamOf(speaker)?.press();
  }

  void release(String speaker) => streamOf(speaker)?.release();

  // ---------------------------------------------------------------- biên bản

  void _openLogs() {
    final dir = logDir;
    if (dir == null) return;
    try {
      _transcript = TranscriptLogger(dir);
      final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
      _metrics = File('$dir${Platform.pathSeparator}metrics_$stamp.jsonl').openWrite(mode: FileMode.append);
    } catch (_) {}
  }

  void _log(Caption c) {
    try {
      _metrics?.writeln(jsonEncode(c.toJson()));
      _transcript?.write(SubtitleItem(
        sentenceId: c.id,
        order: c.order,
        streamId: c.speaker,
        speaker: c.speaker == 'host' ? 'Tôi' : 'Đối tác',
        sourceLang: c.sourceLang,
        targetLang: c.targetLang,
        sourceText: c.sourceText,
        translatedText: c.translatedText,
        latencyMs: (c.totalLatencyMs ?? 0).toDouble(),
        timestamp: c.speechEndMs / 1000,
        flags: List<String>.of(c.flags),
        errorMessage: c.error,
        speechEndTime: c.speechEndMs / 1000,
        totalLatencyMs: (c.totalLatencyMs ?? 0).toDouble(),
      ));
    } catch (_) {}
  }

  Future<void> stop() async {
    if (_stopped) return;
    _sleepTimer?.cancel();
    _host?.flush();
    _guest?.flush();
    _stopped = true;
    for (final c in _collectors.values) {
      c.close();
    }
    for (final s in _translationSubs.values) {
      unawaited(s.cancel());
    }
    await _host?.stop();
    await _guest?.stop();
    _router?.close();
    try {
      await _metrics?.flush();
      await _metrics?.close();
      _transcript?.close();
    } catch (_) {}
  }
}

class _Playback {
  final int startMs;
  int? endMs;
  final String text;
  _Playback(this.startMs, this.text);
}

/// Một câu vừa nghe được ở một micro.
class _Heard {
  final int start;
  final int end;
  final bool short;
  final Caption caption;

  const _Heard(this.start, this.end, this.short, this.caption);
}
