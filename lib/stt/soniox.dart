/// Soniox STT qua WebSocket (chuyển từ src/stt/soniox_provider.py của bản Windows).
///
/// - API key gửi trong header "Authorization: Bearer <key>".
/// - Kết thúc phiên bằng một khung VĂN BẢN rỗng.
/// - Token "<end>" (tự phát hiện hết câu) và "<fin>" (sau lệnh finalize – chế độ "Giữ để nói")
///   đều được đổi thành token endpoint.
/// - Lỗi 400/401/402/403 không thử lại; lỗi khác (mạng, 408, 413, 429, 5xx) tự nối lại.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:translator_core/translator_core.dart';

import '../link/protocol.dart' show pcmLevel;
import 'ogg_opus.dart';
import 'stt_source.dart';

const String sonioxUrl = 'wss://stt-rt.soniox.com/transcribe-websocket';
const Set<int> sonioxNonRetryableCodes = {400, 401, 402, 403};

/// Bộ thông số chốt câu, giống bản Windows (ENDPOINT_PRESETS).
const Map<String, Map<String, num>> endpointPresets = {
  'accurate': {'endpoint_latency_adjustment_level': 0, 'endpoint_sensitivity': 0.0, 'max_endpoint_delay_ms': 2000},
  'balanced': {'endpoint_latency_adjustment_level': 1, 'endpoint_sensitivity': 0.0, 'max_endpoint_delay_ms': 1500},
  'fast': {'endpoint_latency_adjustment_level': 2, 'endpoint_sensitivity': 0.3, 'max_endpoint_delay_ms': 1500},
};

class SonioxMessage {
  final List<SttToken> finalTokens;
  final SttToken? partialToken;
  final String? errorMessage;
  final int? errorCode;
  final bool finished;

  /// Soniox đã xử lý tới mili giây âm thanh thứ mấy của phiên (null nếu tin nhắn không ghi)
  final int? totalAudioProcMs;

  /// Bật dịch: chữ dịch đã chốt (có thể kèm token hết đoạn isEndpoint) và chữ dịch đang nghe (null = không có).
  final List<SttToken> translationFinals;
  final SttToken? translationPartial;

  const SonioxMessage({
    this.finalTokens = const [],
    this.partialToken,
    this.translationFinals = const [],
    this.translationPartial,
    this.errorMessage,
    this.errorCode,
    this.finished = false,
    this.totalAudioProcMs,
  });
}

int _int(Object? v, int fallback) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return fallback;
}

/// Tách một tin nhắn JSON của Soniox (hàm thuần để kiểm thử).
SonioxMessage parseSonioxMessage(Map<String, dynamic> data) {
  if (data.containsKey('error_code') || data.containsKey('error_type')) {
    final code = data['error_code'];
    return SonioxMessage(
      errorMessage: '[${code ?? '?'} ${data['error_type'] ?? ''}] ${data['error_message'] ?? 'Lỗi không rõ'}',
      errorCode: code is num ? code.toInt() : int.tryParse('$code'),
    );
  }
  final finals = <SttToken>[];
  final partial = StringBuffer();
  String? partialLanguage;
  final trFinals = <SttToken>[];
  final trPartial = StringBuffer();
  String? trLanguage;
  final tokens = data['tokens'];
  if (tokens is List) {
    for (final t in tokens) {
      if (t is! Map) continue;
      // Chữ dịch (translation_status "translation") đi riêng: không được lẫn vào chữ gốc để chốt câu
      if (t['translation_status'] == 'translation') {
        var text = ((t['text'] as String?) ?? '').replaceAll('\uFFFD', '');
        var end = false;
        for (final marker in const ['<end>', '<fin>']) {
          if (text.trimRight().endsWith(marker)) {
            end = true;
            text = text.trimRight();
            text = text.substring(0, text.length - marker.length);
          }
        }
        final lang = t['language'] as String?;
        if (t['is_final'] == false) {
          trPartial.write(text);
          trLanguage = lang ?? trLanguage;
        } else {
          if (text.isNotEmpty) trFinals.add(SttToken(text: text, isFinal: true, language: lang));
          if (end) trFinals.add(const SttToken(text: '', isFinal: true, isEndpoint: true));
        }
        continue;
      }
      // Máy thật (29/11, tiếng Hàn): Soniox đôi khi trả token hỏng dạng "�<end>" (mảnh ký tự lỗi dính vào dấu
      // hết câu). So sánh chính xác "<end>" thì trượt → câu "�<end>" bị chốt kiểu dự phòng, dịch ra "[?]".
      // Giờ bỏ ký tự lỗi (U+FFFD) và tách dấu hết câu ở cuối token.
      var text = ((t['text'] as String?) ?? '').replaceAll('�', '');
      if (text.isEmpty) continue;
      final startMs = _int(t['start_ms'], 0);
      final endMs = _int(t['end_ms'], startMs);
      var isEndMarker = false;
      for (final marker in const ['<end>', '<fin>']) {
        if (text.trimRight().endsWith(marker)) {
          isEndMarker = true;
          text = text.trimRight();
          text = text.substring(0, text.length - marker.length);
          break;
        }
      }
      if (isEndMarker && text.trim().isEmpty) text = '';
      if (t['is_final'] == true) {
        if (isEndMarker) {
          if (text.isNotEmpty) {
            finals.add(SttToken(
              text: text,
              isFinal: true,
              startMs: startMs,
              confidence: (t['confidence'] as num?)?.toDouble() ?? 1.0,
              language: t['language'] as String?,
            ));
          }
          finals.add(SttToken(text: '', isFinal: true, isEndpoint: true, startMs: startMs));
        } else {
          finals.add(SttToken(
            text: text,
            isFinal: true,
            startMs: startMs,
            durationMs: endMs > startMs ? endMs - startMs : 0,
            confidence: (t['confidence'] as num?)?.toDouble() ?? 1.0,
            language: t['language'] as String?,
          ));
        }
      } else if (text.isNotEmpty) {
        partial.write(text);
        partialLanguage = (t['language'] as String?) ?? partialLanguage;
      }
    }
  }
  return SonioxMessage(
    finalTokens: finals,
    partialToken: partial.isEmpty ? null : SttToken(text: partial.toString(), isFinal: false, language: partialLanguage),
    finished: data['finished'] == true,
    translationFinals: trFinals,
    translationPartial: tokens is List ? SttToken(text: trPartial.toString(), isFinal: false, language: trLanguage) : null,
    totalAudioProcMs: data['total_audio_proc_ms'] is num ? (data['total_audio_proc_ms'] as num).toInt() : null,
  );
}

/// Chế độ tiết kiệm (sóng yếu): đổi gói cấu hình sang âm thanh 8 kHz nén mu-law (64 kbps thay vì 256 kbps).
/// [opus]: Opus 16 kHz trong vỏ Ogg (~32 kbps, 5.33) – Soniox tự nhận dạng ("auto"), không khai báo tần số mẫu.
Map<String, Object?> lowBandwidthRequest(Map<String, Object?> request, {bool opus = false}) => opus
    ? ({...request, 'audio_format': 'auto'}
      ..remove('sample_rate')
      ..remove('num_channels'))
    : {
        ...request,
        'audio_format': 'mulaw',
        'sample_rate': 8000,
        'num_channels': 1,
      };

/// Gửi một phiên Soniox ở dạng Ogg/Opus: mã hóa bất đồng bộ (bộ mã hóa của Android) nên mọi thứ gửi vào phiên này –
/// âm thanh lẫn lệnh văn bản ("chốt câu", kết thúc) – đi qua một hàng đợi, giữ đúng thứ tự.
class _OpusSink {
  final WebSocket ws;
  final Future<OpusEncoder?> encoder;
  final OggOpusWriter ogg = OggOpusWriter();
  final void Function(int bytes) onSent;
  final void Function(String why) onFail;
  Future<void> _tail = Future<void>.value();
  bool _failed = false;
  bool _closed = false;

  _OpusSink(this.ws, this.encoder, {required this.onSent, required this.onFail});

  void addPcm(Uint8List pcm) => _then(() async {
        if (_failed) return;
        final enc = await encoder;
        if (enc == null) return _fail('không mở được bộ mã hóa Opus');
        final packets = await enc.encode(pcm);
        if (packets == null) return _fail('bộ mã hóa Opus báo lỗi');
        _write(packets);
      });

  /// Gói máy khách đã nén sẵn: chỉ đóng vỏ Ogg rồi gửi.
  void addPackets(List<Uint8List> packets) => _then(() async {
        if (!_failed) _write(packets);
      });

  void _write(List<Uint8List> packets) {
    if (_closed || packets.isEmpty) return;
    final out = BytesBuilder(copy: false);
    if (!ogg.headerSent) out.add(ogg.header());
    out.add(ogg.pages(packets));
    final bytes = out.takeBytes();
    ws.add(bytes);
    onSent(bytes.length);
  }

  void addText(String text) => _then(() async {
        if (!_closed) ws.add(text);
      });

  /// Kết thúc phiên: xả phần âm thanh còn trong bộ mã hóa, đóng luồng Ogg, rồi gửi lệnh kết thúc của Soniox (5.34).
  /// Bộ mã hóa trục trặc / chậm thì bỏ phần xả, lệnh kết thúc vẫn đi.
  void addEnd() => _then(() async {
        if (_closed) return;
        if (!_failed) {
          try {
            final enc = await encoder;
            final rest = await enc?.flush().timeout(flushLimit) ?? const <Uint8List>[];
            if (_closed) return;
            if (ogg.headerSent) {
              final bytes = ogg.end(rest);
              ws.add(bytes);
              onSent(bytes.length);
            }
          } catch (_) {}
        }
        if (!_closed) ws.add('');
      });

  static const Duration flushLimit = Duration(milliseconds: 300);

  /// Mọi thứ đã xếp hàng đã gửi đi.
  Future<void> get done => _tail;

  void _then(Future<void> Function() step) {
    _tail = _tail.then((_) => step()).catchError((Object _) {});
  }

  void _fail(String why) {
    if (_failed) return;
    _failed = true;
    onFail(why);
  }

  void close() {
    _closed = true;
    unawaited(encoder.then((e) => e?.close(), onError: (Object _) {}));
  }
}

/// Mã hóa mu-law (G.711) một mẫu 16 bit.
int linearToMulaw(int sample) {
  const bias = 0x84;
  const clip = 32635;
  var sign = 0;
  if (sample < 0) {
    sign = 0x80;
    sample = -sample;
  }
  if (sample > clip) sample = clip;
  sample += bias;
  var exponent = 7;
  for (var mask = 0x4000; (sample & mask) == 0 && exponent > 0; mask >>= 1) {
    exponent--;
  }
  final mantissa = (sample >> (exponent + 3)) & 0x0F;
  return ~(sign | (exponent << 4) | mantissa) & 0xFF;
}

/// 16 kHz PCM 16 bit → 8 kHz mu-law. Lọc thông thấp (1 4 6 4 1)/16 trước khi bỏ một nửa số mẫu để tiếng xì
/// (trên 4 kHz) không dội xuống thành tiếng rè. Giữ trạng thái giữa các gói (âm thanh liền mạch).
class MulawDownsampler {
  final List<int> _hist = [0, 0, 0, 0];
  bool _odd = false;

  Uint8List convert(Uint8List pcm16) {
    final n = pcm16.length ~/ 2;
    final bd = ByteData.sublistView(pcm16);
    final out = BytesBuilder(copy: false);
    final buf = Uint8List(n ~/ 2 + 1);
    var k = 0;
    for (var i = 0; i < n; i++) {
      final x = bd.getInt16(i * 2, Endian.little);
      final y = (_hist[0] + 4 * _hist[1] + 6 * _hist[2] + 4 * _hist[3] + x) >> 4;
      _hist[0] = _hist[1];
      _hist[1] = _hist[2];
      _hist[2] = _hist[3];
      _hist[3] = x;
      if (_odd) buf[k++] = linearToMulaw(y);
      _odd = !_odd;
    }
    out.add(Uint8List.sublistView(buf, 0, k));
    return out.takeBytes();
  }
}

/// Model nhận dạng hiện hành. stt-rt-v5 đã bị Soniox xếp "ngừng hỗ trợ" (gỡ hẳn 1/2/2027); v6 nhận dạng tốt
/// hơn và dùng bối cảnh ([conversationContext]) hiệu quả hơn.
const String sonioxModel = 'stt-rt-v6';

/// Model + cấu hình của bản 5.21 – dùng lại nếu Soniox từ chối cấu hình mới (lỗi 400). Từ 1/2/2027 Soniox tự chuyển
/// yêu cầu dùng v5 sang v6 (trang Models của Soniox, xem 23/12/2026) nên nấc này vẫn chạy được.
const String sonioxLegacyModel = 'stt-rt-v5';

/// Bối cảnh cho Soniox: app dùng cho hội thoại đời thường giữa một người Việt và một người Hàn (đi chơi, ăn uống,
/// mua sắm, hẹn hò), không phải văn bản trang trọng. Soniox khuyên 2–8 cặp ngắn ở "general" và một đoạn mô tả ở
/// "text" (tối đa ~10.000 ký tự cho cả bối cảnh).
///
/// [koreanRegister], [vietnameseAddress]: theo Cài đặt, để nhận dạng và dịch cùng một giả định về văn phong.
Map<String, Object?> conversationContext(
  List<String> languageHints, {
  String koreanRegister = 'banmal',
  String vietnameseAddress = 'anh_em',
}) {
  final korean = switch (koreanRegister) {
    'banmal' => 'Korean is mostly banmal (informal speech, e.g. 오빠, 응, 진짜?, 뭐 먹을래?). ',
    'hamnida' => 'Korean is mostly polite formal speech (e.g. 안녕하십니까, 감사합니다, 괜찮습니다). ',
    _ => 'Korean is mostly polite everyday speech (e.g. 네, 진짜요?, 뭐 먹을래요?), sometimes banmal. ',
  };
  final vietnamese = switch (vietnameseAddress) {
    'anh_em' || 'em_anh' => 'with anh/em (e.g. ừ, thế à, đi đâu đấy, em ăn gì chưa).',
    'minh_ban' => 'with mình/bạn (e.g. ừ, thế à, bạn ăn gì chưa).',
    'to_cau' => 'with tớ/cậu (e.g. ừ, thế à, cậu ăn gì chưa).',
    'tao_may' => 'with tao/mày (e.g. ừ, thế à, mày ăn gì chưa).',
    _ => '(e.g. ừ, thế à, đi đâu đấy, ăn gì chưa).',
  };
  final langs = <String>[
    if (languageHints.contains('vi')) 'Vietnamese',
    if (languageHints.contains('ko')) 'Korean',
    if (languageHints.contains('en')) 'some English',
  ].join(', ');
  return {
    'general': [
      {'key': 'domain', 'value': 'Everyday casual conversation'},
      {'key': 'setting', 'value': 'Face-to-face chat while travelling, eating out, shopping'},
      {'key': 'speakers', 'value': 'A Vietnamese person and a Korean person, close friends or a couple'},
      {'key': 'style', 'value': 'Informal spoken language, short sentences, slang, fillers'},
      if (langs.isNotEmpty) {'key': 'languages', 'value': langs},
    ],
    'text': 'Two people talk through a live interpreter app with earbuds. Speech is casual and spontaneous: '
        'short questions and answers, greetings, jokes, plans for the day, food and drink orders, directions, '
        'prices, times and dates. ${korean}Vietnamese is everyday Northern speech $vietnamese',
  };
}

/// Nấc cấu hình Soniox đang dùng, CHUNG cho cả hai micro của một phiên: micro này bị Soniox từ chối (lỗi 400)
/// và lùi nấc thì micro kia dùng luôn nấc đó, không phải chịu thêm một lần lỗi.
class SonioxTier {
  int level = 0;

  /// Soniox đã trả lỗi 400 cho âm thanh Opus: các phiên sau (cả micro kia, cả sau khi tự nghỉ) dùng mu-law luôn.
  bool opusRejected = false;
}

/// Các nấc cấu hình, từ mới nhất tới an toàn nhất (bản 5.24):
/// 0. stt-rt-v6 + bối cảnh hội thoại + từ riêng
/// 1. stt-rt-v6, chỉ từ riêng (Soniox không nhận phần bối cảnh)
/// 2. stt-rt-v5, chỉ từ riêng (đúng cấu hình bản 5.21; v5 bị Soniox gỡ 1/2/2027, sau đó tự chuyển sang v6)
const List<String> sonioxTierLabels = ['v6 + bối cảnh', 'v6 không bối cảnh', 'v5 (cấu hình cũ)'];

List<Map<String, Object?>> buildSonioxRequestLadder({
  required List<String> languageHints,
  String endpointPreset = 'balanced',
  List<String> contextTerms = const [],
  String koreanRegister = 'banmal',
  String vietnameseAddress = 'anh_em',
  Map<String, Object?>? translation,
}) =>
    [
      buildSonioxStartRequest(
          languageHints: languageHints,
          endpointPreset: endpointPreset,
          contextTerms: contextTerms,
          koreanRegister: koreanRegister,
          vietnameseAddress: vietnameseAddress,
          translation: translation),
      buildSonioxStartRequest(
          languageHints: languageHints,
          endpointPreset: endpointPreset,
          contextTerms: contextTerms,
          withContext: false,
          translation: translation),
      buildSonioxStartRequest(
          model: sonioxLegacyModel,
          languageHints: languageHints,
          endpointPreset: endpointPreset,
          contextTerms: contextTerms,
          withContext: false,
          translation: translation),
    ];

/// Cấu hình dịch thẳng của Soniox: micro của một người → dịch một chiều sang [target]; micro chung của hai người
/// (một máy, tự động) → dịch hai chiều Việt ↔ Hàn.
Map<String, Object?> sonioxTranslationConfig({String? target}) => target == null
    ? const {'type': 'two_way', 'language_a': 'vi', 'language_b': 'ko'}
    : {'type': 'one_way', 'target_language': target};

/// Gói cấu hình đầu phiên.
/// Quy tắc "mỗi micro một ngôn ngữ": gợi ý cả hai ngôn ngữ và bật tự nhận diện, để câu nói
/// bằng ngôn ngữ kia vẫn được nhận dạng đúng (rồi bỏ qua, không dịch) thay vì bị ép thành chữ sai.
/// [withContext] = false: cấu hình cũ (chỉ có danh sách từ riêng) – dùng khi Soniox từ chối cấu hình mới.
Map<String, Object?> buildSonioxStartRequest({
  String model = sonioxModel,
  int sampleRate = 16000,
  List<String> languageHints = const ['vi', 'ko'],
  bool identifyLanguage = true,
  List<String> contextTerms = const [],
  String endpointPreset = 'balanced',
  bool withContext = true,
  String koreanRegister = 'banmal',
  String vietnameseAddress = 'anh_em',
  Map<String, Object?>? translation,
}) {
  final preset = endpointPresets[endpointPreset] ?? endpointPresets['balanced']!;
  final context = <String, Object?>{
    if (withContext)
      ...conversationContext(languageHints, koreanRegister: koreanRegister, vietnameseAddress: vietnameseAddress),
    if (contextTerms.isNotEmpty) 'terms': contextTerms,
  };
  return {
    'model': model,
    'audio_format': 'pcm_s16le',
    'sample_rate': sampleRate,
    'num_channels': 1,
    'enable_endpoint_detection': true,
    'language_hints': languageHints,
    if (identifyLanguage) 'enable_language_identification': true,
    if (context.isNotEmpty) 'context': context,
    'max_endpoint_delay_ms': preset['max_endpoint_delay_ms']!.toInt(),
    'endpoint_sensitivity': preset['endpoint_sensitivity']!.toDouble(),
    if (preset['endpoint_latency_adjustment_level']!.toInt() > 0)
      'endpoint_latency_adjustment_level': preset['endpoint_latency_adjustment_level']!.toInt(),
    if (translation != null) 'translation': translation,
  };
}

/// Nhận ra lúc Soniox bị kẹt lặp một câu (5.34). Thử với Soniox thật 23/12, micro chung + dịch thẳng, có tiếng gió:
/// 2 trong 6 phiên trả "안녕하세요." liên tục, mỗi 0,6–0,8 giây một lần (có lần hơn 30 giây), bỏ mất lời nói thật.
/// Phiên mới mở trên cùng đoạn âm thanh thì không kẹt.
class RepeatGuard {
  /// Cùng một câu chừng này lần liền, câu sau cách câu trước không quá [maxGapMs] → kẹt.
  static int limit = 4;
  static int maxGapMs = 1200;

  final StringBuffer _text = StringBuffer();
  int? _startMs;
  String _last = '';
  int _lastStartMs = 0;
  int _count = 0;

  /// Một token chữ gốc đã chốt. Trả về câu bị lặp nếu vừa phát hiện kẹt.
  String? add(SttToken t) {
    if (!t.isEndpoint) {
      if (t.text.trim().isNotEmpty) _startMs ??= t.startMs;
      _text.write(t.text);
      return null;
    }
    final text = _text.toString().trim();
    final start = _startMs ?? t.startMs;
    _text.clear();
    _startMs = null;
    if (text.isEmpty) return null;
    _count = text == _last && start - _lastStartMs <= maxGapMs ? _count + 1 : 1;
    _last = text;
    _lastStartMs = start;
    return _count >= limit ? text : null;
  }
}

/// Nhận ra lúc micro có tiếng nói mà Soniox không ra chữ nào (5.44). Đo với Soniox thật 27/12, file nhiều gió: phiên mở
/// từ đầu im từ giây 34 tới hết (170 giây) dù người vẫn nói; phiên mới mở ở giây 95 ra chữ lại, còn mở ở giây 45 và 62
/// (đang gió to) thì cũng im. Nên phải mở lại vài lần, thưa dần để không tốn tiền khi chỉ có tiếng ồn.
///
/// Thời gian tính theo âm thanh đã gửi, không theo đồng hồ.
class SilentGuard {
  /// Tiếng nói ít nhất chừng này trong [windowMs] gần nhất mà không ra chữ → coi là kẹt.
  static int voiceNeedMs = 4000;
  static int windowMs = 15000;

  /// Chờ ít nhất chừng này từ chữ cuối cùng; mỗi lần mở lại mà vẫn không ra chữ thì chờ gấp đôi, tối đa [maxWaitMs].
  static int firstWaitMs = 10000;
  static int maxWaitMs = 60000;

  /// Tiếng nói: to hơn tiếng ồn nền (mức thấp thứ 20% trong 10 giây) ít nhất [margin] (6 dB), tối thiểu [minLevel]
  /// (-45 dBFS: máy khách hay nói nhỏ).
  static double margin = 0.1;
  static double minLevel = 0.25;

  /// Gió to liên tục làm "tiếng ồn nền" cao nên không tách được tiếng nói: gần như cả [windowMs] đều to hơn mức này mà
  /// quá [loudWaitMs] không ra chữ thì cũng mở lại.
  static double loudLevel = 0.5;
  static double loudShare = 0.8;
  static int loudWaitMs = 20000;

  final List<(int ms, double level, bool voice)> _recent = [];
  int _recentMs = 0;
  int _sinceMs = 0;
  int _waitMs = firstWaitMs;

  /// Âm thanh đã gửi từ chữ cuối cùng (hoặc lần mở lại gần nhất).
  int get silentMs => _sinceMs;

  /// Tiếng nói trong [windowMs] gần nhất, chỉ tính sau chữ cuối cùng.
  int get voiceMs => _recent.fold(0, (a, x) => a + (x.$3 ? x.$1 : 0));

  /// Soniox vừa trả chữ: đang chạy tốt.
  void words() {
    _sinceMs = 0;
    _waitMs = firstWaitMs;
    for (var i = 0; i < _recent.length; i++) {
      if (_recent[i].$3) _recent[i] = (_recent[i].$1, _recent[i].$2, false);
    }
  }

  /// Vừa mở phiên mới.
  void restarted() {
    final next = _waitMs * 2;
    words();
    _waitMs = next > maxWaitMs ? maxWaitMs : next;
  }

  /// Thêm một mẩu âm thanh; true = nên mở phiên mới.
  bool add(int ms, double level) {
    var from = _recent.length;
    for (var t = 0; from > 0 && t < 10000; from--) {
      t += _recent[from - 1].$1;
    }
    final levels = [for (final x in _recent.skip(from)) x.$2]..sort();
    final floor = levels.length >= 10 ? levels[(levels.length * 0.2).floor()] : 1.0;
    _recent.add((ms, level, level >= max(minLevel, floor + margin)));
    _recentMs += ms;
    while (_recentMs - _recent.first.$1 >= windowMs) {
      _recentMs -= _recent.removeAt(0).$1;
    }
    _sinceMs += ms;
    if (_sinceMs < _waitMs) return false;
    if (voiceMs >= voiceNeedMs) return true;
    if (_sinceMs < loudWaitMs || _recentMs < windowMs) return false;
    final loud = _recent.fold(0, (a, x) => a + (x.$2 >= loudLevel ? x.$1 : 0));
    return loud >= _recentMs * loudShare;
  }
}

/// Một phiên Soniox chạy liên tục cho MỘT micro, tự nối lại khi rớt.
class SonioxStream implements SttSource, SttTranslationSource, OpusAudioSink {
  final String apiKey;
  final String label;
  final Map<String, Object?> startRequest;

  /// Các cấu hình dự phòng, lần lượt dùng khi Soniox từ chối cấu hình đang dùng (lỗi 400). Nấc 0 = [startRequest].
  final List<Map<String, Object?>> fallbackRequests;

  /// Tên từng nấc (để ghi nhật ký); thiếu thì ghi "nấc N".
  final List<String> tierLabels;

  /// Nấc đang dùng – có thể chung với micro kia ([SonioxTier]).
  final SonioxTier tier;

  /// Ghi một dòng vào nhật ký sự kiện của phiên (lùi nấc, cấu hình đã chạy được, tắt âm thanh nhẹ…).
  final void Function(String line)? onEvent;

  int get _maxTier => fallbackRequests.length;
  int get _tierNow => tier.level.clamp(0, _maxTier);

  /// Nấc của phiên đang mở (lúc gửi gói cấu hình) và nấc đã ghi "đang dùng" vào nhật ký.
  int _sentTier = 0;
  int? _confirmedTier;

  /// Đang dùng một cấu hình dự phòng (Soniox đã từ chối cấu hình chính).
  bool get usingFallbackRequest => _tierNow > 0;

  String _tierName(int t) => t < tierLabels.length ? tierLabels[t] : 'nấc $t';

  Map<String, Object?> get _base {
    final t = _tierNow;
    return t == 0 ? startRequest : fallbackRequests[t - 1];
  }

  String _who() => switch (label) { 'host' => 'micro Tôi', 'guest' => 'micro Đối tác', _ => label };

  /// Địa chỉ máy chủ Soniox (test thay bằng máy chủ giả trên máy).
  final String url;

  /// Kiểm tra kết nối (ping/pong) – xem [pingInterval].
  final Duration pingEvery;

  SonioxStream({
    required this.apiKey,
    required this.label,
    required this.startRequest,
    this.fallbackRequests = const [],
    this.tierLabels = const [],
    SonioxTier? tier,
    this.onEvent,
    this.url = sonioxUrl,
    this.pingEvery = pingInterval,
    this.compress = false,
  }) : tier = tier ?? SonioxTier();

  final StreamController<SttToken> _tokens = StreamController<SttToken>.broadcast();
  final StreamController<String> _status = StreamController<String>.broadcast();

  /// Token final (gồm token endpoint) và token tạm thời (isFinal = false).
  @override
  Stream<SttToken> get tokens => _tokens.stream;

  final StreamController<SttToken> _translations = StreamController<SttToken>.broadcast();

  /// Chữ dịch của Soniox (khi cấu hình có 'translation').
  @override
  Stream<SttToken> get translations => _translations.stream;

  /// 'connecting' | 'connected' | 'reconnecting: <lý do>' | 'fatal: <lý do>'
  @override
  Stream<String> get status => _status.stream;

  WebSocket? _ws;
  bool _running = false;
  bool _connected = false;
  String? lastError;
  int _failures = 0;
  DateTime _lastSent = DateTime.now();
  Timer? _keepalive;

  /// Âm thanh chờ gửi trong lúc đang nối lại (tối đa ~3 giây, bỏ phần cũ nhất).
  final List<Object> _backlog = [];
  static const int _maxBacklogChunks = 30;

  /// "Chốt câu" được gọi lúc chưa nối xong mà đang có âm thanh chờ (bấm nói một câu ngắn rồi buông khi Soniox còn
  /// đang nối): gửi ngay sau phần âm thanh đó. Thiếu nó thì câu không bao giờ được chốt.
  bool _finalizeBacklog = false;

  bool get connected => _connected;

  /// Tổng số byte âm thanh đã gửi lên Soniox (để biết dung lượng dữ liệu di động đã dùng)
  int bytesSent = 0;

  // ---------------------------------------------------------------- sóng yếu

  /// Độ trễ (ms) để coi là "mạng gửi lên không theo kịp": hai lần kiểm tra liền nhau (mỗi giây) đều quá mức này
  /// → chuyển sang chế độ tiết kiệm. Phải sớm hơn lúc kiểm tra kết nối (ping, ~10 giây) coi mạng là chết.
  static int weakLagMs = 3000;

  /// Ở chế độ tiết kiệm bao lâu thì thử lại chất lượng thường (gấp đôi mỗi lần thử mà lại yếu, tối đa 16 phút)
  static Duration normalRetryAfter = const Duration(minutes: 2);

  /// Phiên đang dùng âm thanh nén (8 kHz mu-law)
  final Set<WebSocket> _lowSockets = {};

  /// Phiên nén đã nhận được trả lời của Soniox (chứng tỏ Soniox nhận định dạng này)
  final Set<WebSocket> _lowAnswered = {};
  int _lowRejects = 0;

  /// Phiên tới sẽ dùng chế độ tiết kiệm
  bool _lowWanted = false;

  /// Soniox không nhận âm thanh nén (lỗi khi đang ở chế độ tiết kiệm) → không dùng nữa
  bool lowBandwidthDisabled = false;

  /// Bộ mã hóa Opus của máy (5.33). null = không có (máy tính chạy test, hoặc app chưa gán) → âm thanh nhẹ là mu-law.
  static Future<OpusEncoder?> Function(int bitrate)? opusFactory;

  /// Kết quả thử bộ mã hóa, dùng chung cho cả app (5.34): bản cũ mở thử hai bộ mã hóa mỗi lần bắt đầu / thức dậy.
  /// Chỉ nhớ câu trả lời chắc chắn (có / không có); lỗi thoáng qua thì lần sau thử lại.
  static Future<bool>? _opusProbe;
  static Object? _opusProbeOf;

  /// Đã thử: máy mã hóa được Opus
  bool _opusReady = false;

  /// Opus bị Soniox từ chối / bộ mã hóa hỏng → âm thanh nhẹ dùng mu-law 8 kHz như bản cũ
  bool opusDisabled = false;

  /// Mức Opus đã ghi nhật ký gần nhất (true = nhẹ, false = thường, null = chưa ghi).
  bool? _opusLogged;

  /// Cài đặt "Nén âm thanh" (5.40): gửi Opus cả khi mạng tốt – đỡ dữ liệu 4G và pin.
  final bool compress;

  /// Phiên Opus thường (không phải mạng yếu) bị đóng mà chưa trả lời gì, liền nhau
  int _opusSilentCloses = 0;

  /// Thôi Opus chỉ vì phiên cứ đóng im lặng (có thể do mạng) → đổi mạng thì thử lại.
  bool _opusOffByGuess = false;
  final Map<WebSocket, _OpusSink> _opusSinks = {};

  bool get _useOpus => _opusReady && !opusDisabled && !tier.opusRejected && opusFactory != null;

  /// Phiên tới gửi Opus: luôn khi bật "Nén âm thanh" ([compress], 5.40), hoặc khi mạng gửi lên yếu.
  bool get _nextOpus => _useOpus && (compress || lowBandwidthWanted);

  /// Đang nối: phiên này có vỏ Ogg. Chưa nối: phiên tới sẽ có.
  @override
  bool get acceptsOpus => compress && (_ws == null ? _nextOpus : opusNow);

  /// Phiên hiện tại gửi Opus
  bool get opusNow {
    final ws = _ws;
    return ws != null && _opusSinks.containsKey(ws);
  }

  Future<void>? _probing;

  Future<void> _probeOpus() async {
    final f = opusFactory;
    if (f == null) return;
    var probe = _opusProbe;
    if (probe == null || !identical(_opusProbeOf, f)) {
      probe = _opusProbe = _tryOpus(f);
      _opusProbeOf = f;
    }
    try {
      _opusReady = await probe;
      if (!_opusReady) onEvent?.call('Máy không mã hóa được Opus – âm thanh nhẹ dùng 8 kHz');
    } catch (e) {
      if (identical(_opusProbe, probe)) _opusProbe = null;
      onEvent?.call('Không thử được bộ mã hóa Opus ($e) – âm thanh nhẹ dùng 8 kHz');
    }
  }

  static Future<bool> _tryOpus(Future<OpusEncoder?> Function(int) factory) async {
    final enc = await factory(opusNormalBitrate).timeout(const Duration(seconds: 3));
    if (enc == null) return false;
    try {
      final ok = await enc.encode(Uint8List(3200)).timeout(const Duration(seconds: 3));
      if (ok == null) throw StateError('bộ mã hóa báo lỗi');
      return true;
    } finally {
      enc.close();
    }
  }

  void _dropOpusSink(WebSocket ws) => _opusSinks.remove(ws)?.close();

  /// Gửi chữ vào một phiên (qua hàng đợi Opus nếu phiên đó gửi Opus).
  void _wsText(WebSocket ws, String text) {
    final sink = _opusSinks[ws];
    if (sink != null) {
      sink.addText(text);
    } else {
      ws.add(text);
    }
  }

  /// Báo Soniox hết âm thanh của một phiên (khung văn bản rỗng).
  void _wsEnd(WebSocket ws) {
    final sink = _opusSinks[ws];
    if (sink != null) {
      sink.addEnd();
    } else {
      ws.add('');
    }
  }

  int lowBandwidthSwitches = 0;
  final MulawDownsampler _down = MulawDownsampler();

  /// Âm thanh đã gửi vào phiên hiện tại (ms) và Soniox đã xử lý tới đâu
  int _sessionSentMs = 0;
  int? _procMs;
  int _procAtMs = 0;
  int _sessionStartMs = 0;

  // ---------------------------------------------------------------- nhịp gửi
  /// Âm thanh "đang trên đường" (đã gửi mà Soniox chưa xử lý) tối đa chừng này; phần sau giữ lại trong app.
  /// Mạng tốt: ~0,2–0,5 giây lúc nói, tới ~2 giây lúc im. Sóng yếu: không nhồi thêm vào đường truyền đang tắc
  /// (dữ liệu đã giao cho Android thì Android gửi cho hết, kể cả khi app bỏ kết nối – nhồi nhiều thì chuyển âm
  /// thanh nhẹ / nối lại cũng không đỡ được, kiểm tra kết nối kẹt sau đống âm thanh và bị coi là chết).
  ///
  /// Soniox chỉ báo tiến độ khi NHẬN thêm âm thanh, lúc im lặng thì gom ~1,1 giây mới báo một lần (đo 23/12) – mức
  /// 1500 thấp hơn nhịp đó: app ngừng gửi để chờ báo, Soniox không báo vì không nhận thêm → tự khóa nhau 3 giây một,
  /// tưởng mạng chậm, bỏ âm thanh và mất chữ đầu câu nói sau lúc im (nhật ký 23/12: 8 lần, đều 11–16 giây sau khi nối).
  /// Nên đoạn im lặng được đi trước nhiều hơn; đang nói thì Soniox báo dày, giữ mức cũ để sóng yếu không bị dồn.
  static int maxInFlightMs = 1500;
  static int maxInFlightQuietMs = 3000;

  /// Đang giữ lại để chờ mà lâu chừng này chưa gửi gì: vẫn gửi một gói để Soniox có dịp báo tiến độ.
  static int probeEveryMs = 500;
  int _audioSentAtMs = 0;

  /// Dưới mức này (RMS) coi là im lặng: phải bỏ bớt âm thanh thì bỏ những gói này trước, giữ tiếng nói.
  static double quietRms = 180; // ≈ -45 dBFS

  static bool _isQuiet(Uint8List pcm) {
    final d = ByteData.sublistView(pcm);
    var sum = 0.0;
    var n = 0;
    for (var i = 0; i + 1 < pcm.length; i += 8) {
      final v = d.getInt16(i, Endian.little);
      sum += v * v;
      n++;
    }
    return n == 0 || sum / n < quietRms * quietRms;
  }

  static int _itemMs(Object x) => x is OpusChunk ? x.ms : (x as Uint8List).length ~/ 32; // 16 kHz × 2 byte

  /// Độ to của gói nén: 0,25 ≈ -45 dBFS (cùng mức với [quietRms]).
  static bool _quietItem(Object x) => x is OpusChunk ? x.level < 0.25 : _isQuiet(x as Uint8List);

  /// Âm thanh giữ lại trong app tối đa chừng này: cũ hơn thì bỏ (âm thanh trễ vài giây không còn ích cho hội thoại).
  /// Đang dùng âm thanh nhẹ (đường truyền yếu, gần hết sức): chỉ giữ 1 giây – giữ nhiều thì phải rất lâu mới gửi
  /// kịp, câu dịch trễ cả chục giây.
  static int maxHeldMs = 3000;
  static int maxHeldLowMs = 1000;

  /// Âm thanh gửi bù của máy khách (5.35) tới dồn một lượt: đổ thẳng cho Soniox, không bỏ bớt, không coi là mạng
  /// chậm, cho tới khi theo kịp hoặc hết [catchUpFor] (không để câu dịch trễ mãi). Thử với Soniox thật 23/12: gửi theo
  /// nhịp [maxInFlightMs] thì Soniox im 3 giây mới báo lại, app tưởng mạng chậm; đổ thẳng thì 9–10 giây âm thanh theo
  /// kịp sau ~4 giây.
  int _catchUpMs = 0;
  int _catchUpUntil = 0;
  bool _catchUpBehind = false;
  static Duration catchUpFor = const Duration(seconds: 10);
  int get _extraHeldMs => _nowMs() < _catchUpUntil ? _catchUpMs : 0;

  void expectCatchUp(int ms) {
    if (ms <= 0) return;
    _catchUpMs = ms;
    _catchUpUntil = _nowMs() + catchUpFor.inMilliseconds;
    _catchUpBehind = false;
  }

  /// Chờ gửi, đúng thứ tự: Uint8List (âm thanh 16 kHz), [OpusChunk] (đã nén) hoặc String (lệnh như "chốt câu")
  final List<Object> _held = [];
  int _heldMs = 0;

  /// Âm thanh đang giữ trong app, chưa gửi được (ms)
  int get heldMs => _heldMs;

  /// Âm thanh đã bỏ vì sóng quá yếu (ms)
  int droppedMs = 0;

  /// Soniox đã xử lý tới đâu (để giới hạn âm thanh đang trên đường). null = không biết (Soniox không báo gần đây)
  /// → gửi tự do như bình thường.
  int? get _knownProc {
    final now = _nowMs();
    final p = _procMs;
    if (p != null) return now - _procAtMs < 3000 ? p : null;
    return now - _sessionStartMs < 3000 ? 0 : null; // phiên mới: chưa báo gì thì cũng không nhồi quá mức
  }

  void _pump() {
    final ws = _ws;
    if (!_connected || ws == null) return;
    while (_held.isNotEmpty) {
      final item = _held.first;
      if (item is! String) {
        final proc = _knownProc;
        if (proc != null &&
            _sessionSentMs - proc > (_quietItem(item) ? maxInFlightQuietMs : maxInFlightMs) + _extraHeldMs &&
            _nowMs() - _audioSentAtMs < probeEveryMs) {
          break;
        }
        _held.removeAt(0);
        _heldMs -= _itemMs(item);
        _addAudio(ws, item);
      } else {
        _held.removeAt(0);
        _sendTextNow(item);
      }
    }
    final limit = (lowBandwidth ? maxHeldLowMs : maxHeldMs) + _extraHeldMs;
    while (_heldMs > limit) {
      var i = _held.indexWhere((x) => x is! String && _quietItem(x));
      if (i < 0) i = _held.indexWhere((x) => x is! String);
      if (i < 0) break;
      final ms = _itemMs(_held.removeAt(i));
      _heldMs -= ms;
      droppedMs += ms;
    }
  }

  /// Độ trễ đo được lần gần nhất: âm thanh đã gửi trừ âm thanh Soniox đã xử lý, lúc nhận tin nhắn của Soniox
  int lagMs = 0;

  /// Phiên hiện tại đã nhận được ít nhất một số liệu total_audio_proc_ms chưa (tránh nhầm giá trị khởi tạo 0).
  bool get hasLag => _procMs != null;

  /// "Mạng gửi lên chậm" phải thấy LIÊN TỤC chừng này (nhiều lần đo MỚI, không lần nào dưới mức) mới tính.
  /// Bản cũ: hai lần kiểm tra mỗi giây đọc cùng MỘT số đo cũ (Soniox chưa gửi tin mới) → một lần chậm thoáng qua
  /// cũng bị coi là sóng yếu.
  static int slowConfirmMs = 2000;

  /// Vài giây đầu mỗi phiên (vừa nối / nối lại / tiếp tục sau tạm dừng): âm thanh dồn trong lúc nối được gửi một
  /// lượt nên số đo trễ cao giả – không tính.
  static int startGraceMs = 4000;
  int? _highSinceMs;
  int _lastHighMs = 0;

  /// Đang chậm thật: trễ quá [weakLagMs] liên tục ít nhất [slowConfirmMs], số đo còn mới (5 giây gần đây).
  bool get slowNow {
    final since = _highSinceMs;
    return since != null && _lastHighMs - since >= slowConfirmMs && _nowMs() - _lastHighMs < 5000;
  }

  void _noteLag(int now) {
    if (now < _catchUpUntil) {
      if (lagMs > 1500) _catchUpBehind = true;
      if (_catchUpBehind && lagMs < 1000) _catchUpUntil = 0; // đã theo kịp
      return;
    }
    if (now - _sessionStartMs < startGraceMs) return;
    if (lagMs > weakLagMs) {
      _highSinceMs ??= now;
      _lastHighMs = now;
    } else if (lagMs < weakLagMs - 1000) {
      _highSinceMs = null;
    }
  }
  int? _lowSinceMs;
  int? _normalTriedAtMs;
  Duration _retryAfter = normalRetryAfter;
  Timer? _quality;

  /// Phiên hiện tại đang ở chế độ tiết kiệm
  bool get lowBandwidth {
    final ws = _ws;
    return ws != null && _lowSockets.contains(ws);
  }

  /// Phiên kế tiếp (đang nối lại) sẽ dùng chế độ tiết kiệm
  bool get lowBandwidthWanted => _lowWanted && !lowBandwidthDisabled;

  static int _nowMs() => DateTime.now().millisecondsSinceEpoch;

  Map<String, Object?> get _request =>
      lowBandwidthWanted || _nextOpus ? lowBandwidthRequest(_base, opus: _useOpus) : _base;

  /// Sóng yếu: gói kiểm tra kết nối (ping) đi chung đường với âm thanh nên tới chậm – cho thêm thời gian (15 giây
  /// thay vì 5) để không đóng nhầm một kết nối chỉ đang chậm. Mất mạng hẳn vẫn được nhận ra (chậm hơn chút).
  static Duration lowPingInterval = const Duration(seconds: 15);

  void _newSession(WebSocket ws) {
    final low = lowBandwidthWanted;
    if (low) {
      _lowSockets.add(ws);
      ws.pingInterval = pingEvery > lowPingInterval ? pingEvery : lowPingInterval;
    } else {
      _lowSockets.remove(ws);
      ws.pingInterval = pingEvery;
    }
    if (_nextOpus) {
      _opusSinks[ws] = _OpusSink(
        ws,
        opusFactory!(low ? opusLowBitrate : opusNormalBitrate),
        onSent: (n) {
          bytesSent += n;
          _lastSent = DateTime.now();
        },
        onFail: (why) {
          // Bộ mã hóa hỏng giữa chừng: thôi Opus, đóng phiên này → nối lại bằng âm thanh gốc (mạng yếu: mu-law 8 kHz)
          opusDisabled = true;
          onEvent?.call('Soniox (${_who()}): $why – ${low ? 'âm thanh nhẹ chuyển về 8 kHz' : 'gửi âm thanh không nén'}');
          unawaited(_closeHard(ws));
        },
      );
      if (_opusLogged != low) {
        _opusLogged = low;
        onEvent?.call(low
            ? 'Soniox (${_who()}): âm thanh nhẹ dùng Opus 16 kHz (~32 kbps)'
            : 'Soniox (${_who()}): gửi âm thanh nén Opus 16 kHz (~64 kbps)');
      }
    }
    _sessionSentMs = 0;
    _procMs = null;
    _sessionStartMs = _nowMs();
    lagMs = 0;
    _highSinceMs = null;
  }

  void _checkQuality() {
    if (_running && _connected) _pump(); // Soniox lâu không báo → hết giới hạn nhịp, gửi nốt phần đang giữ
    if (!_running || !_connected || _handingOver || _draining) return;
    final now = _nowMs();
    if (!lowBandwidth) {
      if (slowNow && !lowBandwidthDisabled) {
        // Vừa thử lại chất lượng thường mà lại yếu ngay → lần sau chờ lâu gấp đôi
        final tried = _normalTriedAtMs;
        if (tried != null && now - tried < 90000) {
          final next = _retryAfter * 2;
          _retryAfter = next > const Duration(minutes: 16) ? const Duration(minutes: 16) : next;
        }
        _switchMode(true);
      }
    } else {
      final since = _lowSinceMs ?? now;
      if (now - since >= _retryAfter.inMilliseconds && lagMs < 1000) {
        _normalTriedAtMs = now;
        _switchMode(false);
      }
    }
  }

  void _switchMode(bool low) {
    _lowWanted = low;
    _lowSinceMs = low ? _nowMs() : null;
    _highSinceMs = null;
    if (low) lowBandwidthSwitches++;
    _rotate(); // mở phiên mới theo chế độ mới, chuyển âm thanh sang, rồi đóng phiên cũ – không ngắt
  }

  @override
  void start() {
    if (_running) return;
    _running = true;
    _keepalive = Timer.periodic(const Duration(seconds: 3), (_) {
      if (_connected && _held.isEmpty && DateTime.now().difference(_lastSent) > const Duration(seconds: 5)) {
        _sendText(jsonEncode({'type': 'keepalive'}));
      }
    });
    _quality = Timer.periodic(const Duration(seconds: 1), (_) => _checkQuality());
    _probing = _probeOpus();
    unawaited(_loop());
  }

  /// Đánh thức vòng nối lại đang chờ (khi điện thoại vừa có mạng mới thì nối ngay, không chờ hết giờ).
  Completer<void>? _wake;

  /// Mạng đổi đúng lúc đang thử nối dở (chưa tới đoạn chờ): lần thử này hỏng thì thử lại ngay, không chờ 4–8 giây.
  bool _retryNow = false;

  Future<void> _loop() async {
    while (_running) {
      _emitStatus(_failures == 0 ? 'connecting' : 'reconnecting: ${lastError ?? ''}');
      final ok = await _connectOnce();
      if (!_running) break;
      // Chỉ coi là "đã ổn" khi Soniox thật sự trả lời hoặc phiên sống đủ lâu. Bản cũ tính ngay lúc mở được WebSocket:
      // Soniox nhận rồi đóng liền (429 / 503) thì app nối lại mỗi giây mãi.
      if (ok && _sessionHealthy) _failures = 0;
      final err = lastError;
      if (err != null && err.startsWith('fatal:') && err.contains('[400')) {
        // Soniox không nhận cấu hình (model / bối cảnh) → lùi một nấc, KHÔNG dừng nhận dạng. Micro kia đã lùi sẵn
        // (nấc chung lớn hơn nấc vừa gửi) thì chỉ cần nối lại bằng nấc đó.
        if (_tierNow > _sentTier) {
          lastError = err.substring(7);
          continue;
        }
        if (_sentTier < _maxTier) {
          tier.level = _sentTier + 1;
          lastError = '${err.substring(7)} (Soniox không nhận cấu hình mới – dùng cấu hình cũ hơn)';
          onEvent?.call('Soniox (${_who()}) không nhận cấu hình "${_tierName(_sentTier)}" → dùng '
              '"${_tierName(_tierNow)}" (${err.substring(7)})');
          continue;
        }
      }
      if (lastError != null && lastError!.startsWith('fatal:')) {
        _emitStatus(lastError!);
        _running = false;
        break;
      }
      _failures++;
      if (_retryNow) {
        _retryNow = false;
        continue;
      }
      if ((lastError ?? '').contains('[429') && _failures < 3) _failures = 3; // quá nhiều yêu cầu: chờ lâu ngay từ đầu
      final delayS = _failures <= 1 ? 1 : (_failures == 2 ? 2 : (_failures == 3 ? 4 : 8));
      // Thêm ngẫu nhiên tới 20% để hai micro không cùng nối lại một lúc
      final delay = Duration(milliseconds: delayS * 1000 + (_failures > 1 ? _rnd.nextInt(delayS * 200) : 0));
      final wake = _wake = Completer<void>();
      await Future.any([Future<void>.delayed(delay), wake.future]);
      _wake = null;
    }
  }

  /// Mở một kết nối và chạy tới khi nó đóng. Trả về true nếu đã nối được.
  /// Kiểm tra kết nối mỗi 5 giây (ping/pong của WebSocket): mạng di động rớt mà không báo lỗi thì sau
  /// ~10 giây kết nối bị đóng và nối lại. Bản cũ 15 giây → tới 30 giây "nói vào khoảng không".
  static const Duration pingInterval = Duration(seconds: 5);

  /// Phiên cũ sau khi chuyển mạng: chờ tối đa chừng này để Soniox trả nốt chữ của câu đang nói dở.
  static Duration drainTimeout = const Duration(seconds: 3);

  /// Nếu phiên cũ đang KHÔNG có câu nói dở / có câu nói dở mà im lặng chừng này → coi như mạng cũ đã chết, thôi chờ
  /// (máy thật: rời Wi-Fi sang 4G, bản cũ luôn đứng chờ đủ [drainTimeout]). Còn trả chữ thì vẫn chờ tới [drainTimeout].
  static Duration drainIdle = const Duration(milliseconds: 500);
  static Duration drainIdleMidSentence = const Duration(milliseconds: 1500);

  /// Phiên vừa rồi có chạy được thật không (xem [_loop]).
  bool _sessionHealthy = false;
  static const int _healthyAfterMs = 10000;

  Future<bool> _connectOnce() async {
    _sessionHealthy = false;
    final ws = await _openSocket();
    if (ws == null) return false;
    if (!_running) {
      // Đã bấm dừng trong lúc đang nối: đóng ngay, không để phiên Soniox mở (tốn tiền) không ai dùng
      await _closeHard(ws);
      return false;
    }
    // Luôn nén: biết chắc máy nén được chưa rồi mới chọn định dạng (thường xong trước khi nối được mạng)
    if (compress && !_opusReady) {
      await _probing?.timeout(const Duration(milliseconds: 1500), onTimeout: () {});
      if (!_running) {
        await _closeHard(ws);
        return false;
      }
    }
    _ws = ws;
    _silence.words(); // nối lại từ đầu: tính lại
    _retryNow = false;
    _fastDrain = false;
    _midSentence = false;
    _newSession(ws);
    _sentTier = _tierNow;
    ws.add(jsonEncode(_request));
    _connected = true;
    lastError = null;
    _emitStatus('connected');
    // Phần còn giữ từ phiên trước (DE_XUAT_SUA_LOI_V523 mục 2.1): rớt ngắn thì gửi tiếp âm thanh (không mất lời nói),
    // rớt lâu thì bỏ (âm thanh cũ hàng chục giây không còn ích, chỉ làm Soniox ra chữ của câu đã qua). Lệnh văn bản
    // cũ (giữ kết nối…) bỏ hết; riêng lệnh "chốt câu" (Giữ để nói) của lần rớt ngắn thì giữ MỘT, đặt sau âm thanh.
    final pendingFinalize = _cleanHeldAfterDrop();
    // Âm thanh dồn lúc đang nối lại: gửi theo nhịp (xem [_pump])
    for (final chunk in _backlog) {
      _held.add(chunk);
      _heldMs += _itemMs(chunk);
    }
    _backlog.clear();
    if (pendingFinalize != null || _finalizeBacklog) _held.add(jsonEncode({'type': 'finalize'}));
    _finalizeBacklog = false;
    _pump();
    _lastSent = DateTime.now();
    var current = ws;
    while (true) {
      final error = await _read(current);
      final next = _ws;
      if (_running && next != null && !identical(next, current)) {
        // Đã chuyển sang phiên mới (đổi mạng): phiên cũ vừa trả xong chữ còn lại → đọc tiếp phiên mới.
        // Lỗi của phiên cũ không tính.
        _lowSockets.remove(current);
        _lowAnswered.remove(current);
        _dropOpusSink(current);
        _draining = false;
        current = next;
        if (_pendingHandover) {
          _pendingHandover = false;
          unawaited(_handover());
        }
        continue;
      }
      lastError = error;
      break;
    }
    final lastErrorIsSoniox = lastError?.contains('Soniox báo lỗi') ?? false;
    final wasLow = _lowSockets.remove(current);
    final answered = _lowAnswered.remove(current);
    final wasOpus = _opusSinks.containsKey(current);
    _dropOpusSink(current);
    // Phiên nén bị đóng mà chưa trả lời gì: có thể Soniox từ chối định dạng mà không nói rõ – hai lần liền thì thôi
    if (wasLow && !answered && !lastErrorIsSoniox) _lowRejects++;
    if (wasLow && answered) _lowRejects = 0;
    if (wasOpus && !wasLow) {
      // Luôn nén: mạng rớt lúc vừa nối cũng "đóng mà chưa trả lời" nên phải ba lần liền; lỗi khác 400 (quá nhiều
      // yêu cầu, máy chủ bận…) không phải do định dạng.
      if (answered) {
        _opusSilentCloses = 0;
      } else if (!lastErrorIsSoniox) {
        _opusSilentCloses++;
      }
    }
    final opusRefused = wasLow
        ? lastErrorIsSoniox || _lowRejects >= 2
        : (lastErrorIsSoniox && lastError!.contains('[400') && !answered) || _opusSilentCloses >= 3;
    if (wasOpus && !opusDisabled && opusRefused) {
      // Soniox không nhận Opus → âm thanh gốc; đang mạng yếu thì mu-law 8 kHz (cách cũ)
      opusDisabled = true;
      _opusOffByGuess = !lastErrorIsSoniox;
      _opusSilentCloses = 0;
      if (lastErrorIsSoniox && lastError!.contains('[400')) tier.opusRejected = true;
      _lowRejects = 0;
      final e = lastError ?? 'Soniox đóng phiên';
      lastError = '${e.startsWith('fatal: ') ? e.substring(7) : e} (Soniox không nhận Opus – dùng ${wasLow ? '8 kHz' : 'âm thanh không nén'})';
      onEvent?.call('Soniox (${_who()}) không nhận âm thanh Opus → '
          '${wasLow ? 'âm thanh nhẹ dùng 8 kHz' : 'gửi âm thanh không nén'}');
    } else if (wasLow && (lastErrorIsSoniox || _lowRejects >= 2)) {
      // Soniox không nhận âm thanh nén (lỗi cấu hình) → quay về âm thanh thường, KHÔNG dừng nhận dạng
      lowBandwidthDisabled = true;
      _lowWanted = false;
      _lowSinceMs = null;
      final e = lastError ?? 'Soniox đóng phiên';
      lastError = '${e.startsWith('fatal: ') ? e.substring(7) : e} (chế độ tiết kiệm bị từ chối – dùng âm thanh thường)';
      onEvent?.call('Soniox (${_who()}) không nhận âm thanh nhẹ → dùng âm thanh thường');
    } else if (!wasLow && lagMs > weakLagMs && !lowBandwidthDisabled) {
      // Phiên bị đóng lúc mạng gửi lên đang tắc (kiểm tra kết nối quá hạn): lần nối lại dùng chế độ tiết kiệm
      _lowWanted = true;
      _lowSinceMs = _nowMs();
      lowBandwidthSwitches++;
    }
    if (_nowMs() - _sessionStartMs >= _healthyAfterMs) _sessionHealthy = true;
    _draining = false;
    _connected = false;
    _ws = null;
    _lostAtMs = _nowMs();
    await _closeHard(current, wait: const Duration(seconds: 2));
    lastError ??= 'Soniox đóng phiên';
    return true;
  }

  /// Mất kết nối Soniox quá chừng này thì bỏ âm thanh còn giữ từ phiên trước khi nối lại.
  static int staleHeldMs = 5000;

  /// Lúc phiên Soniox gần nhất bị đóng (null = đang nối / chưa từng nối).
  int? _lostAtMs;

  /// Dọn [_held] trước khi nối lại; trả về lệnh "chốt câu" cần gửi lại (nếu có).
  String? _cleanHeldAfterDrop() {
    final lost = _lostAtMs;
    _lostAtMs = null;
    if (lost == null || _held.isEmpty) return null;
    final stale = _nowMs() - lost > staleHeldMs;
    String? finalizeCmd;
    final kept = <Object>[];
    var keptMs = 0;
    for (final item in _held) {
      if (item is String) {
        if (item.contains('"finalize"')) finalizeCmd = item;
        continue;
      }
      if (stale) continue;
      kept.add(item);
      keptMs += _itemMs(item);
    }
    if (stale) droppedMs += _heldMs;
    _held
      ..clear()
      ..addAll(kept);
    _heldMs = keptMs;
    return stale ? null : finalizeCmd;
  }

  /// Đọc một phiên tới khi nó đóng; trả về lý do (null nếu Soniox đóng bình thường).
  Future<String?> _read(WebSocket ws) async {
    final repeat = RepeatGuard();
    // Phiên bị kẹt lặp: bỏ chữ nó trả trong lúc mở phiên mới. Quá giờ mà chưa đổi được (mất mạng) thì nghe lại nó.
    Stopwatch? stuck;
    try {
      await for (final message in _inbox[ws] ?? ws) {
        if (message is! String) continue;
        final Object? decoded;
        try {
          decoded = jsonDecode(message);
        } catch (_) {
          continue; // tin nhắn hỏng: bỏ qua, không làm đứt cả phiên
        }
        if (decoded is! Map<String, dynamic>) continue;
        final parsed = parseSonioxMessage(decoded);
        if (parsed.errorMessage == null) _sessionHealthy = true;
        if (identical(ws, _ws)) _midSentence = _stillTalking(parsed, _midSentence);
        if (parsed.errorMessage == null && _compressed(ws)) _lowAnswered.add(ws);
        if (parsed.errorMessage == null && identical(ws, _ws) && _confirmedTier != _sentTier) {
          // Soniox không báo "đã nhận cấu hình": tin nhắn đầu tiên không lỗi của phiên coi như đã chạy được
          _confirmedTier = _sentTier;
          final model = _base['model'] ?? '?';
          onEvent?.call('Soniox (${_who()}): đang dùng $model – ${_tierName(_sentTier)}');
        }
        if (parsed.errorMessage != null) {
          final code = parsed.errorCode;
          final fatal = code != null && sonioxNonRetryableCodes.contains(code);
          return '${fatal ? 'fatal: ' : ''}Soniox báo lỗi ${parsed.errorMessage}';
        }
        if (identical(ws, _ws) &&
            (parsed.finalTokens.any((t) => !t.isEndpoint && t.text.trim().isNotEmpty) ||
                (parsed.partialToken?.text ?? '').trim().isNotEmpty)) {
          _silence.words();
        }
        if (stuck != null && (!identical(ws, _ws) || stuck.elapsed < stuckMute)) {
          if (parsed.finished) break;
          continue;
        }
        stuck = null;
        for (final t in parsed.finalTokens) {
          _emitToken(t);
          final looped = repeat.add(t);
          if (looped != null && stuck == null && identical(ws, _ws)) {
            stuck = Stopwatch()..start();
            stuckRestarts++;
            onEvent?.call('Soniox (${_who()}) bị kẹt, lặp câu "$looped" → mở phiên mới');
            _rotate();
          }
        }
        if (stuck != null) continue;
        final partial = parsed.partialToken;
        // Phiên cũ đang trả nốt chữ: chữ "đang nghe" của nó đã cũ, chỉ lấy chữ đã chốt
        if (partial != null && identical(ws, _ws)) _emitToken(partial);
        if (!_translations.isClosed) {
          parsed.translationFinals.forEach(_translations.add);
          final trPartial = parsed.translationPartial;
          if (trPartial != null && identical(ws, _ws)) _translations.add(trPartial);
        }
        if (parsed.finished) break;
      }
    } catch (e) {
      return 'Mất kết nối Soniox: $e';
    }
    return null;
  }

  // ---------------------------------------------------------------- đổi mạng (Wi-Fi ↔ 4G)

  /// Số lần phải mở phiên mới vì Soniox kẹt lặp câu.
  int stuckRestarts = 0;
  static const Duration stuckMute = Duration(seconds: 4);

  /// Số lần đã chuyển phiên sang mạng mới mà không ngắt.
  int handovers = 0;

  /// Phiên đang dùng có câu nói dở (đã ra chữ mà chưa thấy "<end>") – để biết chuyển mạng thì chờ phiên cũ bao lâu.
  bool _midSentence = false;

  static bool _stillTalking(SonioxMessage m, bool before) {
    var talking = before;
    for (final t in m.finalTokens) {
      talking = !t.isEndpoint;
    }
    if ((m.partialToken?.text ?? '').trim().isNotEmpty) talking = true;
    return talking;
  }

  /// Lần đổi phiên này là do đổi mạng (mạng cũ có thể đã chết), không phải đổi kiểu âm thanh trên cùng một mạng.
  bool _fastDrain = false;
  bool _handingOver = false;
  bool _draining = false;
  bool _pendingHandover = false;

  /// Điện thoại vừa đổi mạng internet (vào / ra khỏi Wi-Fi). Phiên đang mở gắn với mạng cũ: Android sẽ cắt
  /// nó ngay (mất Wi-Fi) hoặc sau ~30 giây (có Wi-Fi, 4G bị tắt dần) – đúng lúc đang nói.
  /// → Mở phiên mới trên mạng mới, chuyển âm thanh sang đó, rồi mới đóng phiên cũ (sau khi nó trả nốt chữ).
  /// Chưa nối được (đang chờ nối lại) → nối ngay, không chờ.
  void networkChanged() {
    if (!_running) return;
    // Mạng mới (vào / ra Wi-Fi): có thể tốt hơn → thử lại chất lượng thường
    if (_lowWanted) {
      _lowWanted = false;
      _lowSinceMs = null;
    }
    if (_opusOffByGuess) {
      _opusOffByGuess = false;
      opusDisabled = false;
    }
    _retryAfter = normalRetryAfter;
    _normalTriedAtMs = null;
    _fastDrain = true;
    _rotate();
  }

  void _rotate() {
    if (!_running) return;
    if (!_connected || _ws == null) {
      if (_wake == null) _retryNow = true;
      _wakeUp();
      return;
    }
    if (_handingOver || _draining) {
      _pendingHandover = true;
      return;
    }
    unawaited(_handover());
  }

  void _wakeUp() {
    final w = _wake;
    if (w != null && !w.isCompleted) w.complete();
  }

  Future<void> _handover() async {
    if (_handingOver || !_running) return;
    _handingOver = true;
    try {
      final old = _ws;
      if (old == null || !_connected) {
        _wakeUp();
        return;
      }
      WebSocket? fresh;
      try {
        fresh = await _dial();
      } catch (_) {
        _fastDrain = false;
        return; // mạng mới chưa dùng được: giữ phiên cũ (nếu nó đứt thì tự nối lại như thường)
      }
      if (!_running || !identical(_ws, old) || !_connected) {
        if (_running && _ws == null && _spare == null) {
          // Trong lúc mở, phiên cũ đã đứt (mất Wi-Fi): dùng luôn phiên mới cho lần nối lại, không mở thêm
          _spare = fresh;
        } else {
          // Đã bấm dừng / đã nối lại bằng phiên khác → bỏ phiên mới
          await _closeHard(fresh);
        }
        _wakeUp();
        return;
      }
      _newSession(fresh);
      _sentTier = _tierNow;
      fresh.add(jsonEncode(_request));
      _draining = true;
      final idleLimit = _fastDrain ? (_midSentence ? drainIdleMidSentence : drainIdle) : drainTimeout;
      _fastDrain = false;
      _midSentence = false;
      _ws = fresh; // từ giờ âm thanh đi vào phiên mới
      _lastSent = DateTime.now();
      _pump();
      handovers++;
      // Kết thúc phiên cũ: Soniox chốt nốt chữ đã nghe rồi đóng; quá lâu thì tự đóng
      try {
        _wsEnd(old);
      } catch (_) {}
      // Hết giờ chờ: cắt hẳn phiên cũ (âm thanh cũ còn chờ gửi không được chiếm đường truyền của phiên mới)
      final since = Stopwatch()..start();
      var quietFromMs = 0;
      _onOldMessage[old] = () => quietFromMs = since.elapsedMilliseconds;
      Timer.periodic(const Duration(milliseconds: 50), (t) {
        final now = since.elapsedMilliseconds;
        final done = old.readyState == WebSocket.closed;
        if (!done && now < drainTimeout.inMilliseconds && now - quietFromMs < idleLimit.inMilliseconds) return;
        t.cancel();
        _onOldMessage[old] = null;
        if (!done) unawaited(_closeHard(old));
      });
    } finally {
      _handingOver = false;
    }
  }

  /// Phiên đã mở sẵn trên mạng mới (xem [_handover]) – lần nối lại kế tiếp dùng luôn.
  WebSocket? _spare;

  /// Kết nối TCP bên dưới mỗi phiên: để CẮT NGAY một phiên bỏ đi. (Đóng WebSocket bình thường thì phần âm thanh còn
  /// chờ gửi vẫn được gửi cho hết – sóng yếu thì có khi cả chục giây – chiếm đường truyền của phiên mới.)
  static final Expando<Socket> _rawSockets = Expando('soniox-socket');
  static final Random _rnd = Random();

  /// Mở WebSocket tới Soniox (giống WebSocket.connect, nhưng giữ lại kết nối TCP). Quá 8 giây → lỗi; kết nối nào
  /// mở xong sau đó thì cắt luôn (không để phiên Soniox mồ côi).
  Future<WebSocket> _dial() {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    final f = _dialOnce(client);
    return f.timeout(const Duration(seconds: 8), onTimeout: () {
      client.close(force: true); // bỏ hẳn yêu cầu đang treo (mạng "nuốt gói"), không để chồng chất
      unawaited(f.then(_closeHard, onError: (Object _) {}));
      throw TimeoutException('Không nối được Soniox sau 8 giây');
    });
  }

  Future<WebSocket> _dialOnce(HttpClient client) async {
    final uri = Uri.parse(url);
    try {
      final req = await client.openUrl('GET', uri.replace(scheme: uri.scheme == 'wss' ? 'https' : 'http'));
      req.followRedirects = false;
      req.headers
        ..set(HttpHeaders.connectionHeader, 'Upgrade')
        ..set(HttpHeaders.upgradeHeader, 'websocket')
        ..set('Sec-WebSocket-Key', base64.encode(List<int>.generate(16, (_) => _rnd.nextInt(256))))
        ..set('Sec-WebSocket-Version', '13')
        ..set(HttpHeaders.authorizationHeader, 'Bearer $apiKey');
      final resp = await req.close();
      if (resp.statusCode != HttpStatus.switchingProtocols) {
        unawaited(resp.drain<void>().catchError((Object _) {}));
        throw WebSocketException('Soniox trả mã HTTP ${resp.statusCode}');
      }
      final socket = await resp.detachSocket();
      final ws = WebSocket.fromUpgradedSocket(socket, serverSide: false);
      _rawSockets[ws] = socket;
      _attach(ws);
      return ws;
    } finally {
      client.close();
    }
  }

  /// Tin nhắn của mỗi phiên, đọc NGAY từ lúc mở (kể cả phiên mới trong lúc phiên cũ còn đang trả nốt chữ): số liệu
  /// "đã xử lý tới đâu" cập nhật ngay để giữ nhịp gửi; chữ thì vẫn lấy theo thứ tự phiên (xem [_read]).
  static final Expando<Stream<dynamic>> _inbox = Expando('soniox-inbox');
  static final RegExp _procRe = RegExp(r'"total_audio_proc_ms"\s*:\s*(\d+)');

  /// Gọi khi phiên cũ (đang chờ trả nốt chữ) còn gửi tin: mạng cũ vẫn sống.
  static final Expando<void Function()> _onOldMessage = Expando('soniox-old-message');

  void _attach(WebSocket ws) {
    final c = StreamController<dynamic>();
    ws.listen(
      (m) {
        if (m is String) _peekProc(ws, m);
        _onOldMessage[ws]?.call();
        c.add(m);
      },
      onError: (Object e, StackTrace st) {
        c.addError(e, st);
        unawaited(c.close());
      },
      onDone: () => unawaited(c.close()),
      cancelOnError: true,
    );
    _inbox[ws] = c.stream;
  }

  void _peekProc(WebSocket ws, String m) {
    if (!identical(ws, _ws)) return;
    final match = _procRe.firstMatch(m);
    if (match == null) return;
    final proc = int.parse(match.group(1)!);
    _procMs = proc;
    _procAtMs = _nowMs();
    final lag = _sessionSentMs + _heldMs - proc;
    lagMs = lag < 0 ? 0 : lag;
    _noteLag(_procAtMs);
    _pump();
    if (_compressed(ws)) _lowAnswered.add(ws);
  }

  bool _compressed(WebSocket ws) => _lowSockets.contains(ws) || _opusSinks.containsKey(ws);

  /// Đóng phiên (chờ tối đa [wait]) rồi cắt hẳn kết nối TCP – phần âm thanh chưa gửi bị bỏ.
  static Future<void> _closeHard(WebSocket ws, {Duration wait = Duration.zero}) async {
    if (wait > Duration.zero) {
      try {
        await ws.close().timeout(wait);
      } catch (_) {}
    } else {
      unawaited(ws.close().catchError((Object _) {}));
    }
    try {
      _rawSockets[ws]?.destroy();
    } catch (_) {}
  }

  Future<WebSocket?> _openSocket() async {
    final spare = _spare;
    _spare = null;
    if (spare != null) {
      if (spare.readyState == WebSocket.open) return spare;
      await _closeHard(spare);
    }
    try {
      return await _dial();
    } catch (e) {
      lastError = _failures >= 3
          ? 'Không kết nối được Soniox ($e). Kiểm tra mạng và API key Soniox.'
          : 'Không kết nối được Soniox: $e';
      return null;
    }
  }

  @override
  void sendAudio(Uint8List pcm) => _queueAudio(pcm);

  @override
  void sendOpus(OpusChunk chunk) {
    if (chunk.packets.isNotEmpty) _queueAudio(chunk);
  }

  void _queueAudio(Object pcm) {
    final ws = _ws;
    if (!_connected || ws == null) {
      if (_running) {
        _backlog.add(pcm);
        while (_backlog.length > _maxBacklogChunks + _extraHeldMs ~/ 100) {
          _backlog.removeAt(0);
        }
      }
      return;
    }
    _held.add(pcm);
    _heldMs += _itemMs(pcm);
    _pump();
  }

  // ---------------------------------------------------------------- có tiếng nói mà không ra chữ (5.44)

  final SilentGuard _silence = SilentGuard();

  /// Số lần mở phiên mới vì có tiếng nói mà không ra chữ.
  int silentRestarts = 0;

  /// Phiên mới KHÔNG nghe lại đoạn vừa mất: thử với Soniox thật 27/12, gửi lại 10 giây thì 7 lần không cứu được chữ nào mà
  /// Soniox không đuổi kịp, app phải bỏ thêm 8–12 giây âm thanh đang nói.
  void _watchSilence(Object item) {
    final stuck = _silence.add(_itemMs(item), item is OpusChunk ? item.level : pcmLevel(item as Uint8List));
    if (!stuck || _handingOver || _draining || _nowMs() < _catchUpUntil) return;
    // Chỉ khi Soniox vẫn đang nhận và theo kịp âm thanh: mạng chậm thì chữ tới muộn chứ không phải kẹt
    if (_procMs == null || _nowMs() - _procAtMs > 3000 || lagMs > 2000) return;
    silentRestarts++;
    onEvent?.call('Soniox (${_who()}): ${(_silence.silentMs / 1000).round()} giây có tiếng mà không ra chữ '
        '→ mở phiên mới (lần $silentRestarts)');
    _silence.restarted();
    _rotate();
  }

  void _addAudio(WebSocket ws, Object pcm) {
    try {
      final sink = _opusSinks[ws];
      if (pcm is OpusChunk && sink == null) {
        // Phiên vừa đổi sang âm thanh không nén; máy khách đang được báo gửi lại dạng gốc
        droppedMs += pcm.ms;
        return;
      }
      _sessionSentMs += _itemMs(pcm);
      _audioSentAtMs = _nowMs();
      _watchSilence(pcm);
      if (pcm is OpusChunk) {
        sink!.addPackets(pcm.packets);
        return;
      }
      pcm as Uint8List;
      if (sink != null) {
        sink.addPcm(pcm); // byte gửi đi được tính khi mã hóa xong
        return;
      }
      final data = _lowSockets.contains(ws) ? _down.convert(pcm) : pcm;
      ws.add(data);
      bytesSent += data.length;
      _lastSent = DateTime.now();
    } catch (_) {}
  }

  /// Chốt ngay mọi chữ đã nói (chế độ "Giữ để nói"). Soniox trả token "<fin>".
  @override
  void finalize() {
    if (_running && (!_connected || _ws == null) && _backlog.isNotEmpty) {
      _finalizeBacklog = true;
      return;
    }
    _sendText(jsonEncode({'type': 'finalize'}));
  }

  void _sendText(String text) {
    // Còn âm thanh chờ gửi: lệnh đi sau nó (chốt câu phải tới SAU phần cuối câu)
    if (_held.isNotEmpty) {
      _held.add(text);
      return;
    }
    _sendTextNow(text);
  }

  void _sendTextNow(String text) {
    final ws = _ws;
    if (!_connected || ws == null) return;
    try {
      _wsText(ws, text);
      _lastSent = DateTime.now();
    } catch (_) {}
  }

  @override
  Future<void> stop() async {
    _running = false;
    _wakeUp();
    final spare = _spare;
    _spare = null;
    if (spare != null) await _closeHard(spare);
    _keepalive?.cancel();
    _quality?.cancel();
    final ws = _ws;
    if (ws != null) {
      try {
        final sink = _opusSinks[ws];
        _wsEnd(ws);
        // Opus mã hóa bất đồng bộ: chờ hàng đợi gửi xong rồi mới đóng, nếu không mất đuôi câu cuối
        await sink?.done.timeout(const Duration(seconds: 1));
      } catch (_) {}
      await _closeHard(ws, wait: const Duration(seconds: 2));
    }
    for (final s in _opusSinks.values) {
      s.close();
    }
    _opusSinks.clear();
    _connected = false;
    _ws = null;
    await _tokens.close();
    await _translations.close();
    await _status.close();
  }

  void _emitToken(SttToken t) {
    if (!_tokens.isClosed) _tokens.add(t);
  }

  void _emitStatus(String s) {
    if (!_status.isClosed) _status.add(s);
  }
}
