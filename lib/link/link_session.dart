import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show max, min;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:translator_core/translator_core.dart' show Glossary, loadGlossary;

import '../audio/audio_tools.dart';
import '../audio/mic_stats.dart';
import '../diagnostics/power_meter.dart';
import '../diagnostics/session_logs.dart';
import '../l10n/l10n.dart';
import 'audio_resend.dart';
import '../native/native_bridge.dart';
import '../pipeline/caption.dart';
import '../pipeline/host_pipeline.dart';
import '../settings/app_settings.dart';
import '../stt/ogg_opus.dart';
import '../stt/soniox.dart' show SonioxStream;
import '../stt/stt_source.dart';
import '../translation/translation_router.dart';
import '../version.dart';
import 'device_health.dart';
import 'error_alert.dart';
import 'host_pairing.dart';
import 'latency_stats.dart';
import 'mic_gate.dart';
import 'protocol.dart';
import 'guest_recovery.dart';
import 'speech_queue.dart';
import 'tcp_link.dart';
import 'wifi_key_hash.dart';
import 'wifi_trail.dart';

/// Một phiên kết nối giữa hai máy qua Wi-Fi (Bước 2b: truyền âm thanh hai chiều để thử).
///
/// Máy chủ: bật điểm phát Wi-Fi nội bộ + mở cổng TCP, rồi hiện mã QR (tên mạng, mật khẩu, IP, cổng, khóa).
/// Máy khách: quét mã → vào Wi-Fi đó → nối TCP → xác thực bằng khóa phiên.
/// Sau khi nối: mỗi máy gửi tiếng micro của mình và phát tiếng nhận được vào tai nghe.
class LinkSession extends ChangeNotifier with WidgetsBindingObserver {
  final bool isHost;
  /// Mã phiên và khóa (máy khách có thể đổi khi quét lại mã)
  String code;
  String secret;

  /// Máy chủ: có sau khi bật xong điểm phát. Máy khách: lấy từ mã QR.
  PairingInfo? pairing;

  /// Quá thời gian này không nhận được gói nào (kể cả ping mỗi giây) → coi như kẹt, tự nối lại.
  /// 3 giây (bản cũ) quá ngắn: tai nghe Bluetooth và Wi-Fi 2,4 GHz dùng chung ăng-ten nên Wi-Fi hay "khựng"
  /// 1–3 giây giữa đường → app tự cắt một kết nối vẫn còn tốt, mất luôn đoạn âm thanh đang gửi.
  static int stallTimeoutMs = 5000;

  /// Như [stallTimeoutMs] nhưng lúc đang tạm dừng dịch.
  static int pausedStallTimeoutMs = 15000;

  /// Đang tạm dừng: mất kết nối phải kéo dài chừng này mới bíp + rung (nối lại nhanh thì im lặng).
  static int pausedLinkAlertMs = 30000;

  /// Phiên trước đang dọn dẹp (tắt điểm phát, micro…). Phiên mới phải chờ xong, nếu không lệnh tắt
  /// của phiên cũ chạy SAU lệnh bật của phiên mới và tắt mất micro / điểm phát của phiên mới.
  static Future<void>? _previousStop;

  /// Việc dọn dẹp của phiên hai máy vừa kết thúc (null = đã xong) – chế độ một máy phải chờ trước khi mở micro.
  static Future<void>? get pendingStop => _previousStop;

  /// Phiên đang chạy của mỗi vai (mỗi lúc chỉ một phiên máy chủ / một phiên máy khách trên một máy).
  static LinkSession? _activeHost;
  static LinkSession? _activeGuest;

  /// Chỉ dùng trong test: thay Soniox / model dịch bằng nguồn giả (null = dùng thật).
  static SttSource Function(String speaker, String ownLanguage)? debugSttFactory;
  static TranslationRouter Function()? debugRouterFactory;

  /// Cài đặt (chỉ máy chủ dùng: API key, model dịch...)
  final AppSettings? settings;

  LinkSession._(this.isHost, this.code, this.secret, this.pairing, this.settings)
      : sendMic = !isHost,
        playIncoming = false;

  TcpHostLink _newHostLink() => TcpHostLink(secret: secret)..onAuthProblem = _logEvent;

  TcpGuestLink _newGuestLink(PairingInfo info) => TcpGuestLink(
        secret: secret,
        port: info.port,
        candidates: [if (info.hostIp != null) info.hostIp!],
      )
        ..onAuthProblem = _logEvent
        ..onConnectFail = _logEvent;

  factory LinkSession.host(AppSettings settings) {
    final (code, secret) = newSessionKeys();
    return LinkSession._(true, code, secret, null, settings);
  }

  /// [settings]: Cài đặt của chính máy khách (tốc độ đọc, đọc ra loa khi không tai nghe, giữ màn hình sáng). Bản cũ
  /// luôn truyền null → người dùng máy khách đổi các mục này mà không có tác dụng (DE_XUAT_SUA_LOI_V523 mục 1.4).
  factory LinkSession.guest(PairingInfo info, [AppSettings? settings]) =>
      LinkSession._(false, info.code, info.secret, info, settings);

  // ---------------- hội thoại
  HostPipeline? pipeline;
  final CaptionList _guestCaptions = CaptionList();
  final Map<String, String> _guestLive = {'host': '', 'guest': ''};
  /// Thông báo từ máy kia (khóa → chữ)
  final Map<String, String> notices = {};

  /// Thông báo của chính máy này (cuộc gọi, micro bị chiếm…)
  final Map<String, String> localStatus = {};

  // ---------------- pin / nhiệt độ
  final DeviceHealth health = DeviceHealth();
  final PowerMeter _power = PowerMeter();

  /// Tình trạng lúc đo điện (xem [PowerMeter]).
  String get _powerLabel {
    final p = pipeline;
    final use = paused ? 'tạm dừng' : (p?.sleeping ?? false) ? 'tự nghỉ' : connected ? 'đang dịch' : 'chưa nối';
    final packed = isHost ? settings?.compressAudio ?? false : _micKbps > 0;
    return '$use, ${packed ? 'nén' : 'không nén'}${networkType == null ? '' : ', ${_networkName(networkType)}'}';
  }

  int _healthTick = 0;

  /// Kiểm tra pin / nhiệt độ mỗi chừng này giây (test đặt ngắn hơn)
  static int healthEverySeconds = 20;

  // ---------------- mạng internet của máy chủ
  /// 'wifi' | 'cellular' | ... (null = chưa biết)
  String? networkType;
  String? _networkId;

  /// Số lần máy chủ đổi mạng internet (vào / ra Wi-Fi) trong phiên
  int networkChanges = 0;
  bool pushToTalk = false;
  bool pressed = false;

  /// Hiện các câu bị bỏ qua (tiếng người kia lọt micro, tiếng vọng) – chỉ để kiểm tra
  bool showIgnored = false;

  // ---------------- kiểm tra chất lượng micro
  final BandwidthMeter myBandwidth = BandwidthMeter();
  final BandwidthMeter guestBandwidth = BandwidthMeter();
  static const int clipSeconds = 30;
  final AudioRingBuffer _myRecent = AudioRingBuffer(seconds: clipSeconds);
  final AudioRingBuffer _guestRecent = AudioRingBuffer(seconds: clipSeconds);

  /// [clipSeconds] giây gần nhất của máy khách khi nó gửi dạng nén.
  final List<OpusChunk> _guestRecentOpus = [];

  /// 'communication' (lọc ồn, khử vọng) | 'recognition' (âm thanh gốc) – lưu riêng trên từng máy
  String audioSource = 'communication';
  String? lastSampleInfo;

  /// Người dùng thấy câu sai: lưu [clipSeconds] giây âm thanh gần nhất (đúng như gửi cho Soniox) kèm phần chữ app nghe
  /// được, để so xem sai từ micro hay từ nhận dạng. Trả về các file đã lưu.
  Future<List<String>> saveRecentAudio() async {
    final saved = <String>[];
    try {
      final dir = await NativeBridge.logDir();
      if (dir == null) return saved;
      final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
      final note = _clipNote(); // trước khi ghi file: câu mới đến trong lúc ghi không thuộc đoạn này
      Future<void> save(String name, List<int> bytes) async {
        final f = File('$dir${Platform.pathSeparator}$name');
        await f.writeAsBytes(bytes, flush: true);
        saved.add(f.path);
      }

      Future<void> write(String who, AudioRingBuffer ring) async {
        if (ring.lengthBytes > 0) await save('mau_${who}_$stamp.wav', wavBytes(ring.takeAll()));
      }

      await write(isHost ? 'toi' : 'nguoi_dung_may_khach', _myRecent);
      if (isHost && _guestRecentOpus.isNotEmpty) {
        final ogg = OggOpusWriter();
        await save('mau_doi_tac_$stamp.ogg',
            [...ogg.header(), ...ogg.end([for (final c in _guestRecentOpus) ...c.packets])]);
      } else if (isHost) {
        await write('doi_tac', _guestRecent);
      }
      if (saved.isNotEmpty) await save('mau_chu_$stamp.txt', utf8.encode(note));
      lastSampleInfo = saved.isEmpty ? 'Chưa có âm thanh để lưu' : 'Đã lưu đoạn vừa nói.';
      if (saved.isNotEmpty) _logEvent('Người dùng lưu $clipSeconds giây vừa nói (mau_…_$stamp)');
    } catch (e) {
      lastSampleInfo = 'Lỗi lưu âm thanh: $e';
    }
    notifyListeners();
    return saved;
  }

  /// Phần chữ đi kèm đoạn ghi âm: thu bằng gì và 15 câu gần nhất.
  String _clipNote() {
    String clock(int ms) => DateTime.fromMillisecondsSinceEpoch(ms).toIso8601String().substring(11, 19);
    final all = captions;
    return [
      'KoVi Talk $appVersion · ${isHost ? 'máy chủ' : 'máy khách'} · lưu lúc ${clock(_nowMs())} · $clipSeconds giây cuối',
      'Micro: ${route.input ?? '?'} · kiểu $audioSource · ${_micStats.line()}',
      if (isHost) 'Micro Đối tác: ${_guestStats.line(bandRatio: guestBandwidth.ratio)}',
      '',
      for (final c in all.length > 15 ? all.sublist(all.length - 15) : all)
        '${clock(c.speechEndMs)} ${c.speaker == 'host' ? 'Tôi (máy chủ)' : 'Đối tác'} [${c.sourceLang}'
            '${c.confidence == null ? '' : ', độ chắc ${c.confidence!.toStringAsFixed(2)}'}'
            '${c.ignored ? ', BỎ: ${c.ignoreReason}' : ''}] ${c.sourceText}'
            '${c.translatedText.isEmpty ? '' : '\n         → ${c.translatedText}'}',
      '',
    ].join('\n');
  }

  // ---------------- chỉ dịch tiếng từ micro tai nghe (5.42)
  final MicGate _micGate = MicGate();
  int? _micHeldSinceMs;

  /// Chờ tai nghe lâu hơn mức này mới báo (lúc mới mở, tai nghe thường nối xong trong vài giây).
  static int micWaitNoticeMs = 5000;

  /// Đang chờ tai nghe: giọng của người cầm máy này chưa được dịch.
  bool get waitingForHeadset => localStatus.containsKey('mic_wait');

  void _noteMicKind(String? kind) {
    // Người dùng cho đọc ra loa khi không có tai nghe, và không có tai nghe nào đang nối → dùng micro máy là đúng ý
    final alone = kind == 'device' &&
        (settings?.speakWithoutHeadset ?? false) &&
        !route.devices.any((d) => d['bluetooth'] == true);
    _micGate.update(alone ? 'chosen' : kind, _nowMs());
  }

  void _setRoute(AudioRoute r) {
    route = r;
    if (r.running && !r.pausedForCall) _noteMicKind(r.micKind);
  }

  /// Có dịch gói âm thanh vừa thu không; chờ lâu thì báo trên cả hai máy.
  bool _micOpen() {
    final now = _nowMs();
    if (_micGate.open(now)) {
      final since = _micHeldSinceMs;
      if (since != null) {
        _logEvent('Bắt đầu dịch bằng ${_micGate.useDevice ? 'micro máy này (người dùng chọn)' : 'micro tai nghe'} '
            'sau ${((now - since) / 1000).toStringAsFixed(1)} giây chờ');
      }
      _clearMicWait();
      return true;
    }
    final since = _micHeldSinceMs;
    if (since == null) {
      _micHeldSinceMs = now;
      _logEvent('Chờ tai nghe ổn định – chưa dịch tiếng thu lúc này');
    } else if (now - since >= micWaitNoticeMs && !waitingForHeadset) {
      localStatus['mic_wait'] = 'Chưa nghe giọng của bạn: đang chờ tai nghe Bluetooth.';
      _sendMicWait();
    }
    return false;
  }

  void _clearMicWait() {
    _micHeldSinceMs = null;
    if (localStatus.remove('mic_wait') != null) _sendMicWait();
  }

  void _sendMicWait() {
    if (!connected) return;
    const guestText = 'Máy kia đang chờ tai nghe – chưa nghe được người kia.';
    const hostText = 'Máy khách đang chờ tai nghe – chưa nghe được đối tác.';
    _send(jsonPacket(
        PacketType.notice,
        _nowMs(),
        isHost
            ? _guestNotice('peer_mic', waitingForHeadset ? guestText : null)
            : {'key': 'peer_mic', 'text': waitingForHeadset ? hostText : null}));
  }

  /// Nút "Dùng micro máy này": dịch bằng micro máy cho tới khi tai nghe dùng được trở lại.
  void useDeviceMic() {
    _micGate.useDevice = true;
    _logEvent('Người dùng bấm "Dùng micro máy này"');
    _clearMicWait();
    notifyListeners();
  }

  // ---------------- số đo micro ghi vào nhật ký mỗi phút (5.42)
  MicStats _micStats = MicStats();
  MicStats _guestStats = MicStats();
  final Map<String, int> _quietMinutes = {};

  void _logMicStats() {
    void log(String who, MicStats s, {double? band}) {
      if (s.frames == 0 && s.sentences == 0 && s.dropped.isEmpty) return;
      if (s.quiet) {
        _quietMinutes[who] = (_quietMinutes[who] ?? 0) + 1;
        return;
      }
      final quiet = _quietMinutes.remove(who);
      _logEvent('Đo micro $who: ${quiet == null ? '' : '(trước đó im lặng $quiet phút) '}${s.line(bandRatio: band)}');
    }

    log(isHost ? 'Tôi' : 'máy khách', _micStats);
    if (isHost) log('Đối tác', _guestStats, band: guestBandwidth.ratio);
    _micStats = MicStats();
    _guestStats = MicStats();
  }

  /// Đổi kiểu thu âm và khởi động lại micro ngay.
  Future<void> setAudioSource(String source) async {
    audioSource = source;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('audioSource', source);
    } catch (_) {}
    myBandwidth.reset();
    if (paused) return; // đang tạm dừng: micro tắt, mở lại theo kiểu mới khi tiếp tục
    await _safe(NativeBridge.audioStop, 'tắt micro');
    await _startAudio();
  }

  void setShowIgnored(bool on) {
    showIgnored = on;
    notifyListeners();
  }

  // ---------------- đọc bản dịch vào tai nghe (mỗi máy chỉ đọc một ngôn ngữ)
  bool speakEnabled = true;
  String? ttsProblem;
  String? speakingId;
  final Set<String> _spoken = {};

  /// Ngôn ngữ tai nghe của máy này: máy chủ nghe tiếng Việt, máy khách nghe tiếng Hàn.
  String get listenLanguage => isHost ? 'vi' : 'ko';

  /// Bản dịch cũ hơn mức này (ví dụ gửi lại sau khi nối lại) thì không đọc nữa.
  static const int maxSpeakAgeMs = 15000;

  /// Câu nói xong quá lâu (dịch chậm vì mạng yếu, dịch lại sau khi có mạng…) thì không đọc nữa –
  /// đọc một câu của 30 giây trước giữa cuộc nói chuyện chỉ gây rối.
  static const int maxSpeechAgeMs = 25000;

  /// Câu chờ đọc mà người kia đã nói xong quá chừng này thì bỏ: cuộc nói chuyện đã sang chuyện khác.
  /// Trong một lượt nói KHÔNG bỏ câu (đọc nhanh hơn để đuổi kịp) – xem [SpeechQueue].
  static int maxQueuedSpeechAgeMs = 30000;

  /// Số câu đã bỏ không đọc trong phiên (Chẩn đoán)
  int speechDropped = 0;

  /// Máy kia đang đọc bản dịch vào tai nghe (còn câu đang đọc / chờ đọc) → hiện "đối tác đang nghe bản dịch".
  bool peerListening = false;

  /// Câu của chính người dùng máy này đã tính là "trả lời" (mỗi câu một lần)
  final Set<String> _replies = {};

  Future<bool> _playbackReady() async {
    if (_stopped || paused || !speakEnabled) return false;
    final current = await NativeBridge.audioRoute().timeout(const Duration(milliseconds: 450));
    _speechRoute = current;
    if (_stopped || paused || !speakEnabled || current.pausedForCall) return false;
    return (settings?.speakWithoutHeadset ?? false) || (current.running && current.ttsHeadset);
  }

  /// Đường phát ở lần kiểm gần nhất trước khi đọc.
  AudioRoute? _speechRoute;

  /// Có tai nghe Bluetooth để dùng mà tiếng chưa sang (không phải đang có cuộc gọi) → app đang tự chuyển / mở lại.
  bool _routeRecovering() {
    final r = _speechRoute;
    return r != null && !r.pausedForCall && !r.ttsHeadset && r.devices.any((d) => d['bluetooth'] == true);
  }

  /// Đường phát cho dòng nhật ký bỏ câu: biết ngay câu mất vì tai nghe, cuộc gọi hay bộ đọc.
  String _speechRouteText() {
    final r = _speechRoute;
    if (r == null) return 'chưa rõ';
    return [
      r.output ?? '?',
      if (!r.running) 'âm thanh chưa chạy',
      if (r.pausedForCall) 'đang có cuộc gọi',
      if (!r.ttsHeadset) r.devices.any((d) => d['bluetooth'] == true) ? 'tai nghe có nối mà tiếng chưa sang' : 'không có tai nghe',
    ].join(', ');
  }

  late final SpeechQueue _speech = SpeechQueue(
    routeReady: _playbackReady,
    routeRecovering: _routeRecovering,
    // Ước lượng ban đầu (tự chỉnh theo thời gian đọc thật): tiếng Hàn ~160 ms / chữ, tiếng Việt ~75 ms / ký tự
    msPerChar: listenLanguage == 'ko' ? 160 : 75,
    speak: (item, rate) => unawaited(_speakItem(item, rate)),
    onDrop: (item, reason) {
      speechDropped++;
      _logEvent('TTS drop id=${item.id} reason=$reason route=${_speechRouteText()} waiting=${_speech.pendingCount}');
      if (reason == 'no_start' || reason == 'no_finish') {
        _clearPlayback();
        unawaited(_safe(NativeBridge.ttsStop, 'dừng câu bị treo'));
      }
      _logEvent(switch (reason) {
        'route_timeout' => 'Không đọc một câu: tai nghe chưa sẵn sàng (câu vẫn hiện trên màn hình)',
        'no_finish' => 'Bộ đọc không báo kết thúc',
        'replied' => 'Bỏ đọc một câu cũ: người dùng máy này đã trả lời',
        'stale' => 'Bỏ đọc một câu: đã nói xong quá ${maxQueuedSpeechAgeMs ~/ 1000} giây',
        'too_many' => 'Bỏ đọc một câu: quá nhiều câu chờ đọc',
        _ => 'Bộ đọc không bắt đầu đọc câu – chuyển sang câu sau',
      });
    },
    onBusyChanged: _sendListening,
  );

  Future<void> _speakItem(SpeechItem item, double rate) async {
    if (rate > item.rate + 0.01) {
      _logEvent('Đọc nhanh hơn để đuổi kịp (tốc độ ${rate.toStringAsFixed(2)})');
    }
    try {
      await NativeBridge.ttsSpeak(item.text, item.id, rate,
          allowSpeaker: settings?.speakWithoutHeadset ?? false).timeout(nativeTimeout);
    } catch (e) {
      _logEvent('Lỗi đọc bản dịch: $e');
      _speech.onFinished(item.id, completed: false);
    }
  }

  /// Báo máy kia: máy này đang / thôi nghe bản dịch. Máy kia bản cũ bỏ qua gói này.
  void _sendListening(bool busy) {
    if (!connected) return;
    _send(jsonPacket(PacketType.control, _nowMs(), {'tts': 'listening', 'listening': busy}));
  }

  /// Người dùng máy này vừa nói một câu thật (không phải "네", "Vâng"…) → các câu cũ của người kia đang chờ đọc
  /// thì bỏ (đã trả lời rồi thì nghe lại câu cũ chỉ gây rối). [speechEndMs]: lúc nói xong, đồng hồ máy này.
  void _noteOwnSentence(Caption c, int speechEndMs) {
    if (c.speaker != me || c.ignored || !_replies.add(c.id)) return;
    if (_replies.length > 500) _replies.remove(_replies.first);
    if (!isRealReply(c.sourceText)) return;
    _speech.listenerReplied(speechEndMs);
  }

  /// Dừng đọc và bỏ các câu đang chờ đọc.
  Future<void> _stopSpeaking([Duration timeout = nativeTimeout]) async {
    _speech.clear();
    _clearPlayback();
    await _safe(NativeBridge.ttsStop, 'dừng đọc', timeout);
  }

  /// Vai trò của người đang cầm máy này
  String get me => isHost ? 'host' : 'guest';

  List<Caption> get captions => isHost ? (pipeline?.captions.items ?? const []) : _guestCaptions.items;

  String liveOf(String speaker) => isHost ? (pipeline?.live[speaker] ?? '') : (_guestLive[speaker] ?? '');

  List<String> get warnings => [
        for (final e in localStatus.entries)
          // 'mic_wait' có dải riêng kèm nút trên màn hình
          if (e.key != 'host_wifi' && e.key != 'mic_wait') e.value,
        if (ttsProblem != null) ttsProblem!,
        ...?pipeline?.status.values,
        ...?pipeline?.warnings,
        // 'paused' đã có dải riêng trên màn hình
        for (final e in notices.entries)
          if (e.key != 'paused') e.value,
        // Chỉ là lời nhắc: để cuối, vì màn hình chỉ hiện vài dòng đầu – không được che lỗi thật
        if (localStatus.containsKey('host_wifi')) localStatus['host_wifi']!,
      ];

  /// Máy chủ: starting_hotspot | hotspot_failed | waiting | connected | hotspot_stopped
  /// Máy khách: joining_wifi | wifi_unavailable | connecting | connected | wifi_lost | error
  String state = 'starting';
  String? message;
  String? peerRole;
  String? peerAddress;

  int? rttMs;
  int sentAudio = 0;
  final SequenceTracker receivedAudio = SequenceTracker();
  int reconnects = 0;
  int pingsSent = 0;
  int pongsReceived = 0;
  int stallResets = 0;
  int? lastReceivedMs;

  /// Gửi tiếng micro thô sang máy kia: máy khách bắt buộc (máy chủ cần để nhận dạng),
  /// máy chủ chỉ bật để thử đường truyền.
  bool sendMic;

  /// Phát tiếng thô nhận được (chỉ để thử đường truyền)
  bool playIncoming;
  double micLevel = 0;
  double incomingLevel = 0;
  AudioRoute route = const AudioRoute(running: false);

  TcpHostLink? _host;
  TcpGuestLink? _guest;
  int _audioSeq = 0;
  int _pingSeq = 0;

  // ---------------- gửi bù âm thanh máy khách sau khi rớt (audio_resend.dart)

  /// Máy khách: tên luồng âm thanh của phiên này, âm thanh gần nhất, và số gói lúc vừa nối.
  final String _audioStream = LinkAuth.nonce();
  final AudioResendBuffer _resendBuffer = AudioResendBuffer();
  int _seqAtConnect = 0;

  /// Vừa nối, chờ máy chủ báo đã nhận tới đâu: micro giữ trong bộ đệm để gửi đúng thứ tự. Máy chủ im thì thôi chờ.
  Timer? _resumeTimer;
  static Duration resumeWait = const Duration(seconds: 2);

  /// Máy chủ: đã nhận âm thanh máy khách tới đâu.
  final AudioReceiveCursor _guestAudio = AudioReceiveCursor();

  /// Tổng âm thanh đã gửi bù / nhận bù (ms).
  int resentAudioMs = 0;
  bool _wasConnected = false;
  bool _stopped = false;
  final List<StreamSubscription<Object?>> _subs = [];
  Timer? _tickTimer;
  Timer? _routeTimer;

  bool get connected => state == 'connected';

  // ---------------- chế độ "Điểm phát di động"

  /// Máy khách tự vào lại điểm phát của máy chủ → cần dò Wi-Fi cả khi tắt màn hình.
  bool get _guestScans => !isHost && tetherMode;

  /// Hai máy nối qua Điểm phát di động bình thường của máy chủ (tên cố định, có internet) thay vì
  /// điểm phát riêng của app. Máy chủ: theo Cài đặt. Máy khách: theo mã QR.
  bool get tetherMode => isHost ? (settings?.tetherMode ?? false) : (pairing?.isTether ?? false);

  /// Máy chủ: IP hiện tại trên Điểm phát di động (null = điểm phát đang tắt).
  String? tetherIp;
  bool _checkingTether = false;
  int _tetherTick = 0;

  /// Máy khách: nên hiện nút mở Cài đặt Wi-Fi (chưa lưu được mạng / có vẻ đang nối nhầm mạng).
  bool wifiSettingsHint = false;
  int? _wifiReadySinceMs;

  // ---------------- "Nối lại" của máy khách ở chế độ Điểm phát di động (5.36)

  /// Mạng của máy chủ đã lưu trong máy này (bấm "Lưu Wi-Fi" nữa cũng không có tác dụng).
  bool hostWifiSaved = false;

  /// Cổng mạng của Wi-Fi đang nối, và địa chỉ máy chủ nối được gần nhất: giống nhau = đang ở đúng điểm phát.
  String? _gateway;
  String? _lastHostIp;
  /// Cổng mạng của điểm phát app vừa xin vào: địa chỉ có thể khác lúc quét mã (Samsung đổi khi bật lại điểm phát).
  String? _joinedGateway;
  bool _joinFresh = false;
  bool get _onHostWifi =>
      _gateway != null && (_gateway == _lastHostIp || _gateway == _joinedGateway || _gateway == pairing?.hostIp);

  /// Đang chờ Android đưa máy sang điểm phát của máy chủ.
  bool hostJoinBusy = false;
  int _hostJoinStartMs = 0;
  int _hostJoinEndMs = 0;
  bool _hostJoinDeclined = false;
  int _autoJoins = 0;
  bool _savingWifi = false;
  int _reattachMs = 0;
  int _reattaches = 0;
  int _reconnectTapMs = 0;

  /// Android đã được người dùng cho vào mạng này một lần: từ Android 13, xin lại không hiện hộp thoại nào, kể cả khi
  /// app chạy nền / tắt màn hình → tự tìm điểm phát mãi tới khi nối được. Máy thật 24/12 (bản 5.36): app bị ẩn thì
  /// đứng chờ 43–96 giây tới lúc người dùng mở app, dù điểm phát đã bật lại từ lâu.
  bool _hostApproved = false;
  int _sdk = 0;
  int _quickFails = 0;
  bool get _silentJoin => _hostApproved && _sdk >= 33;

  /// Không hiện hộp thoại nên không phải chờ lâu: ở nhầm Wi-Fi bao lâu thì xin, và nghỉ bao lâu giữa hai lần xin.
  /// Mỗi lần xin, Android dò sóng khoảng 30 giây; khoảng nghỉ để máy còn vào được Wi-Fi khác nếu điểm phát tắt hẳn.
  static int silentWaitMs = 3000;
  static int silentGapMs = 5000;
  static int silentSlowGapMs = 60000;
  static int silentFastTries = 15;

  /// Ở nhầm Wi-Fi / đúng Wi-Fi mà chưa nối được quá chừng này thì tự xin chuyển mạng / tự gắn lại Wi-Fi.
  static int wrongWifiMs = 8000;
  static int maxAutoJoins = 3;
  static int autoJoinGapMs = 20000;
  static int quickFailMs = 15000;

  /// Lúc mất kết nối với máy kia gần nhất. Bản 5.19: "có Wi-Fi nhưng không thấy máy chủ" tính từ lúc VÀO Wi-Fi
  /// (từ đầu phiên) → mỗi lần rớt 1 giây là báo ngay "nối nhầm mạng" + bíp + rung, dù vẫn đúng mạng.
  int? _linkLostAtMs;
  int _guestStartMs = 0;

  // ---------------- nhật ký sự kiện (để tìm nguyên nhân mất kết nối)
  final List<String> events = [];
  /// Ghi thẳng xuống file từng dòng (không đệm): app bị tắt đột ngột vẫn còn đủ các dòng cuối cùng.
  RandomAccessFile? _eventFile;
  String? eventFileName;

  /// Đường dẫn đầy đủ của file nhật ký sự kiện đang ghi
  String? eventFilePath;

  void _logEvent(String text) {
    final t = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final line = '${two(t.hour)}:${two(t.minute)}:${two(t.second)}  $text';
    events.add(line);
    if (events.length > 200) events.removeAt(0);
    try {
      _eventFile?.writeStringSync('$line\n');
    } catch (_) {}
  }

  Future<void> _openEventLog() async {
    try {
      final dir = await NativeBridge.logDir().timeout(nativeTimeout);
      if (dir == null) return;
      final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
      eventFileName = 'su_kien_${isHost ? 'may_chu' : 'may_khach'}_$stamp.txt';
      eventFilePath = '$dir${Platform.pathSeparator}$eventFileName';
      final f = File(eventFilePath!).openSync(mode: FileMode.append);
      f.writeStringSync(events.map((e) => '$e\n').join());
      _eventFile = f;
      // Chỉ giữ 10 phiên gần nhất (phiên cũ nhất bị xóa cùng biên bản / độ trễ của nó)
      try {
        pruneSessionLogs(dir);
      } catch (_) {}
      if (_stopped) {
        // Phiên đã kết thúc trong lúc đang mở file: chờ dọn xong (vẫn ghi các dòng cuối) rồi đóng file
        try {
          await _stopFuture;
        } catch (_) {}
        if (identical(_eventFile, f)) {
          _eventFile = null;
          f.closeSync();
        }
      }
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    final text = switch (lifecycle) {
      AppLifecycleState.resumed => 'App hiện lên màn hình',
      AppLifecycleState.paused => 'App chuyển xuống chạy nền',
      AppLifecycleState.inactive => 'App mất tiêu điểm (thông báo / cửa sổ khác che)',
      AppLifecycleState.detached => 'Màn hình app bị đóng (vẫn chạy nền)',
      AppLifecycleState.hidden => 'App bị ẩn',
    };
    _logEvent(text);
    if (lifecycle != AppLifecycleState.inactive) _onScreen = lifecycle == AppLifecycleState.resumed;
    if (_onScreen) notifyListeners(); // lúc ẩn không cập nhật dày (xem _notifySoon)
    if (!_stopped && _serviceWanted && lifecycle == AppLifecycleState.resumed) {
      _serviceRestarts = 0;
      unawaited(_checkService(foreground: true));
    }
  }

  /// Đổi chế độ tối làm cả điện thoại vẽ lại, có máy đứng hàng chục giây (23/12: máy khách mất kết nối 21 giây).
  @override
  void didChangePlatformBrightness() => _logEvent('Điện thoại vừa đổi chế độ sáng / tối');

  /// App đang hiện trên màn hình (chỉ lúc đó mới tự mở hộp thoại xin vào Wi-Fi).
  bool _onScreen = true;

  // ---------------- tự khôi phục
  int hotspotRestarts = 0;

  /// Máy chủ chạy được Wi-Fi thường + điểm phát cùng lúc không (null = không rõ). Máy tính bảng chỉ có Wi-Fi
  /// (không 4G) mà KHÔNG chạy được cùng lúc thì bật điểm phát xong là mất internet.
  bool? staApConcurrency;

  /// Máy khách đang nối Wi-Fi khác có internet → dễ bị Samsung kéo ra khỏi Wi-Fi của máy chủ
  bool otherWifiWarning = false;
  bool _restartingHotspot = false;
  int _rejoinAttempts = 0;
  Timer? _rejoinTimer;

  /// Máy khách đang ở trong Wi-Fi của máy chủ (theo Android báo).
  bool _wifiReady = false;

  /// Lần 1 sau 3 giây (để yêu cầu đang có tự nối lại), sau đó mỗi 9 giây: tổng ~1 phút 15 giây.
  /// Bản cũ xin lại mỗi 5 giây – mỗi lần xin lại HỦY lần đang nối dở (Samsung cần 3–8 giây để quét + nối),
  /// nên có lúc không bao giờ vào lại được; và nếu Android không báo gì thêm thì thôi không thử nữa.
  static int maxRejoinAttempts = 8;
  static Duration firstRejoinDelay = const Duration(seconds: 3);
  static Duration rejoinInterval = const Duration(seconds: 9);

  Future<void> _restartHotspot({int attempt = 1}) async {
    if (_stopped || !isHost) return;
    if (attempt == 1) {
      if (_restartingHotspot) return;
      _restartingHotspot = true;
    }
    try {
      await _restartHotspotOnce(attempt);
    } finally {
      if (attempt == 1) _restartingHotspot = false;
    }
  }

  Future<void> _restartHotspotOnce(int attempt) async {
    _logEvent('Bật lại điểm phát Wi-Fi (lần $attempt)');
    try {
      final info = await NativeBridge.hotspotStart().timeout(hotspotTimeout);
      final ssid = info['ssid'] as String?;
      final host = _host;
      if (_stopped) {
        await _safe(NativeBridge.hotspotStop);
        return;
      }
      if (ssid == null || host == null) return;
      pairing = PairingInfo(
        ssid: ssid,
        passphrase: info['passphrase'] as String?,
        security: (info['security'] as String?) ?? 'wpa2',
        hostIp: info['ip'] as String?,
        port: host.port,
        secret: secret,
        code: code,
      );
      hotspotRestarts++;
      _logEvent('Điểm phát đã bật lại: $ssid');
      _setState('waiting',
          'Android vừa tắt điểm phát Wi-Fi; app đã bật lại với tên mạng mới. Trên máy khách bấm "Quét lại mã" rồi quét mã này.');
    } catch (e) {
      final text = e is PlatformException ? (e.message ?? e.code) : '$e';
      _logEvent('Bật lại điểm phát thất bại: $text');
      if (attempt < 3) {
        await Future<void>.delayed(const Duration(seconds: 5));
        if (!_stopped) await _restartHotspotOnce(attempt + 1);
      } else {
        _setState('hotspot_failed', '$text – Bấm "Thử lại". Nếu vẫn lỗi: tắt Điểm phát di động, tắt/bật Wi-Fi rồi thử lại.');
      }
    }
  }

  /// Nút "Thử lại" khi không bật được điểm phát.
  Future<void> retryHotspot() async {
    if (_stopped || !isHost || _restartingHotspot) return;
    _logEvent('Người dùng bấm thử bật lại điểm phát');
    if (_host == null) {
      await _startHost();
    } else {
      await _restartHotspot();
    }
  }

  /// Tự xin vào lại Wi-Fi của máy chủ, lặp lại tới khi vào được hoặc hết số lần.
  /// Gọi nhiều lần liên tiếp (nhiều sự kiện lost/unavailable) chỉ có một chuỗi thử lại.
  void _scheduleRejoin() {
    if (_rejoinTimer?.isActive ?? false) return;
    final info = pairing;
    if (_stopped || info == null || _wifiReady) return;
    if (_rejoinAttempts >= maxRejoinAttempts) {
      _logEvent('Thôi thử vào lại Wi-Fi sau $maxRejoinAttempts lần');
      _setState('wifi_unavailable', 'Không vào lại được Wi-Fi của máy chủ. Bấm "Nối lại"; vẫn không được thì "Quét lại mã" đang hiện trên máy chủ.');
      return;
    }
    _rejoinAttempts++;
    _setState('wifi_lost', 'Đang thử vào lại Wi-Fi của máy chủ (lần $_rejoinAttempts/$maxRejoinAttempts)…');
    _rejoinTimer = Timer(_rejoinAttempts == 1 ? firstRejoinDelay : rejoinInterval, () {
      if (_stopped || _wifiReady || !identical(pairing, info)) return;
      _logEvent('Thử vào lại Wi-Fi ${info.ssid} (lần $_rejoinAttempts)');
      unawaited(_safe(() => NativeBridge.wifiJoin(info.ssid, info.passphrase, info.security)));
      // Lên lịch lần sau ngay: nếu lần này vào được, sự kiện "available" sẽ hủy lịch đó
      _scheduleRejoin();
    });
  }

  /// Chạy một lệnh gọi xuống Android, nuốt lỗi (ghi nhật ký) – dùng cho các lệnh không được làm hỏng luồng chính.
  /// Có giới hạn thời gian: phần Android không trả lời (máy treo dịch vụ hệ thống…) thì phiên không kẹt theo.
  Future<T?> _safe<T>(Future<T> Function() call, [String? what, Duration timeout = nativeTimeout]) async {
    try {
      return await call().timeout(timeout);
    } catch (e) {
      if (what != null) _logEvent('Lỗi $what: $e');
      return null;
    }
  }

  /// Thời gian chờ tối đa cho một lệnh gọi xuống Android (trừ bật điểm phát: [hotspotTimeout]).
  static const Duration nativeTimeout = Duration(seconds: 8);
  static Duration hotspotTimeout = const Duration(seconds: 25);

  /// Máy khách quét lại mã (sau khi máy chủ bật lại điểm phát với tên mạng mới).
  Future<void> rejoin(PairingInfo info) async {
    _logEvent('Quét lại mã: Wi-Fi ${info.ssid}');
    if (info.code != code || info.secret != secret) {
      // Máy chủ đã bắt đầu PHIÊN MỚI (mã mới): hội thoại mới đánh số lại từ 1. Giữ câu cũ thì câu mới bị xếp lên
      // đầu màn hình, lẫn với câu cũ, và khi đầy danh sách thì chính câu mới bị xóa → bắt đầu lại từ đầu.
      _logEvent('Máy chủ đã bắt đầu phiên mới – xóa hội thoại của phiên trước');
      _guestCaptions.clear();
      _guestLive.updateAll((_, __) => '');
      notices.clear();
    }
    _rejoinTimer?.cancel();
    _rejoinAttempts = 0;
    _wifiReady = false;
    _wifiReadySinceMs = null;
    wifiSettingsHint = false;
    unawaited(_updateRecovery(clear: true));
    pairing = info;
    code = info.code;
    secret = info.secret;
    await _guest?.close();
    _guest = null;
    await _connectGuest(info);
  }

  /// Micro chưa mở được (app khác giữ micro, chưa cấp quyền…) → [_tick] thử lại mỗi 3 giây.
  bool _audioFailed = false;
  int _audioRetryTick = 0;
  int _audioRetries = 0;

  /// Phần Kotlin đang tự thử mở lại micro (sau "audio_failed") → Dart không thử song song.
  bool _nativeRetrying = false;

  Future<void> _startAudio() async {
    try {
      _setRoute(await NativeBridge.audioStart(audioSource).timeout(nativeTimeout));
      _logEvent('Mở micro kiểu ${audioSource == 'recognition' ? 'nhận dạng (âm thanh gốc)' : 'đàm thoại (lọc ồn)'}');
      if (_audioFailed) _logEvent('Đã mở lại được micro');
      _audioFailed = false;
      _nativeRetrying = false;
      _audioRetries = 0;
      localStatus.remove('audio');
    } catch (e) {
      if (!_audioFailed) _logEvent('Không mở được micro: $e');
      _audioFailed = true;
      localStatus['audio'] = 'Không mở được micro (app khác đang dùng micro?) – đang thử lại…';
    }
    notifyListeners();
  }

  Future<void> start() async {
    // Máy thật 29/11 18:21: phiên cũ (đã nối máy khách) vẫn chạy nền thì một phiên máy chủ mới được bắt đầu.
    // Hai phiên dùng chung micro / điểm phát / dịch vụ chạy nền: phiên cũ kết thúc thì tắt luôn dịch vụ chạy
    // nền của phiên mới → micro bị Android tắt mỗi lần app xuống nền, rồi app bị dọn vì thiếu RAM.
    // Giờ chỉ cho một phiên chạy: phiên cũ chưa kết thúc thì kết thúc nó trước.
    final running = isHost ? _activeHost : _activeGuest;
    if (running != null && !identical(running, this) && !running._stopped) {
      _logEvent('Phiên trước vẫn đang chạy → kết thúc phiên đó trước khi bắt đầu');
      running._logEvent('Một phiên mới được bắt đầu → kết thúc phiên này');
      unawaited(running.stop());
    }
    if (isHost) {
      _activeHost = this;
    } else {
      _activeGuest = this;
    }
    // Chờ phiên trước dọn xong (bấm Kết thúc rồi bắt đầu lại ngay)
    final previous = _previousStop;
    if (previous != null) {
      _setState('starting', 'Đang đóng phiên trước…');
      try {
        await previous.timeout(const Duration(seconds: 8));
      } catch (_) {}
    }
    if (_stopped) return;
    try {
      await _startInner();
    } catch (e) {
      // Không để phiên kẹt mãi ở "Đang khởi động…" khi một bước bị lỗi bất ngờ
      _logEvent('Lỗi khi bắt đầu phiên: $e');
      _setState('error', 'Lỗi khi bắt đầu: $e');
    }
  }

  Future<void> _startInner() async {
    _subs.add(NativeBridge.micFrames.listen(_onMic, onError: (Object e) => _logEvent('Lỗi kênh micro: $e')));
    _subs.add(NativeBridge.wifiEvents.listen(_onWifiEvent, onError: (Object e) => _logEvent('Lỗi kênh Wi-Fi: $e')));
    _subs.add(NativeBridge.ttsEvents.listen(_onTtsEvent, onError: (Object e) => _logEvent('Lỗi kênh đọc: $e')));
    _subs.add(NativeBridge.audioEvents.listen(_onAudioEvent, onError: (Object e) => _logEvent('Lỗi kênh âm thanh: $e')));
    WidgetsBinding.instance.addObserver(this);
    _logEvent(isHost ? 'Bắt đầu phiên (máy chủ)' : 'Bắt đầu phiên (máy khách)');
    _logEvent('KoVi Talk $appVersion'); // mỗi phiên tự ghi số bản đang chạy (file gửi đi chỉ ghi bản lúc gửi)
    unawaited(_openEventLog());
    unawaited(_prepareTts());
    final serviceOk = await _safe(
            () => NativeBridge.serviceStart(_serviceText, wifiScan: _guestScans, stopLabel: _stopLabel),
            'bật chạy nền') ??
        false;
    _serviceWanted = true;
    if (!serviceOk) {
      _logEvent('Không bật được dịch vụ chạy nền');
      localStatus['service'] = isHost
          ? 'Không bật được chạy nền – khóa màn hình có thể làm dừng dịch. Mở app lên màn hình rồi bắt đầu lại.'
          : 'Không bật được chạy nền – đừng tắt màn hình.';
    } else {
      unawaited(_checkServiceMode());
    }
    await _safe(() => NativeBridge.keepScreenOn(settings?.keepScreenOn ?? true), 'giữ màn hình sáng');
    try {
      final prefs = await SharedPreferences.getInstance();
      audioSource = prefs.getString('audioSource') ?? 'communication';
      errorAlertEnabled = prefs.getBool('errorAlert') ?? true;
    } catch (_) {}
    if (_stopped) return;
    await _startAudio();
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    // Màn hình tắt: 3 giây một lần là đủ (phần Kotlin vẫn tự canh tai nghe, và kiểm tra lại ngay trước khi đọc)
    var routeTick = 0;
    _routeTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_onScreen || ++routeTick % 3 == 0) _refreshRoute();
    });
    if (_stopped) return;
    if (isHost) {
      await _startHost();
    } else {
      await _startGuest();
    }
  }

  /// Dịch vụ chạy nền chỉ chạy được kiểu "thiết bị kết nối" (không phải "micro") → báo người dùng:
  /// Android 14+ có thể tắt micro khi khóa màn hình.
  Future<void> _checkServiceMode() async {
    await Future<void>.delayed(const Duration(seconds: 2));
    if (_stopped) return;
    final mode = await _safe(NativeBridge.serviceMode);
    _logEvent('Chạy nền kiểu: ${mode ?? 'không rõ'}');
    if (_stopped) return;
    if (mode == 'microphone' || mode == 'plain') {
      _serviceRestarts = 0;
      if (localStatus.remove('service') != null) notifyListeners();
    } else if (mode == 'connected_device') {
      localStatus['service'] = isHost
          ? 'Android không cho chạy nền kiểu "micro" – đừng khóa màn hình, hoặc kết thúc và bắt đầu lại khi app đang mở.'
          : 'Tắt màn hình thì micro có thể ngừng.';
      notifyListeners();
    }
  }

  Future<void> _startHost() async {
    if (tetherMode) {
      await _startHostTether();
      return;
    }
    _setState('starting_hotspot');
    Map<Object?, Object?> info = const {};
    try {
      info = await NativeBridge.hotspotStart().timeout(hotspotTimeout);
    } on PlatformException catch (e) {
      _setState('hotspot_failed', e.message ?? e.code);
      return;
    } catch (e) {
      _logEvent('Bật điểm phát: $e');
      _setState('hotspot_failed', 'Android không bật được điểm phát Wi-Fi (không trả lời). Bấm "Thử lại".');
      return;
    }
    if (_stopped) return;
    final ssid = info['ssid'] as String?;
    if (ssid == null || ssid.isEmpty) {
      _setState('hotspot_failed', 'Điểm phát Wi-Fi không trả về tên mạng.');
      return;
    }
    staApConcurrency = info['sta_ap_concurrency'] as bool?;
    _logEvent('Điểm phát: $ssid, IP ${info['ip'] ?? 'chưa rõ'}, Wi-Fi + điểm phát cùng lúc: '
        '${staApConcurrency == null ? 'không rõ' : (staApConcurrency! ? 'có' : 'KHÔNG')}');
    if (info['ip'] == null) {
      // Không có IP trong mã QR: máy khách vẫn dùng được địa chỉ cổng mạng (gateway) của Wi-Fi
      _logEvent('Chưa lấy được IP của điểm phát – máy khách sẽ dùng địa chỉ cổng mạng');
    }
    final host = _newHostLink();
    try {
      await host.start();
    } catch (e) {
      _setState('hotspot_failed', 'Không mở được cổng kết nối: $e');
      return;
    }
    if (_stopped) {
      await host.close();
      return;
    }
    _host = host;
    _subs.add(host.states.listen(_onLinkState));
    _subs.add(host.packets.listen(_onPacket));
    await _startPipeline();
    pairing = PairingInfo(
      ssid: ssid,
      passphrase: info['passphrase'] as String?,
      security: (info['security'] as String?) ?? 'wpa2',
      hostIp: info['ip'] as String?,
      port: host.port,
      secret: secret,
      code: code,
    );
    _setState('waiting');
  }

  /// Máy chủ, chế độ Điểm phát di động: mở cổng TCP + dịch ngay, rồi chờ người dùng bật Điểm phát di động.
  /// Mã QR có tên/mật khẩu cố định nên dùng được ngay cả khi điểm phát chưa bật (máy khách tự nối khi bật).
  Future<void> _startHostTether() async {
    final s = settings!;
    final problem = s.missingLinkSetup;
    if (problem != null) {
      _setState('tether_setup', problem);
      return;
    }
    _logEvent('Chế độ Điểm phát di động: ${s.tetherSsid}');
    // Ghép đôi cố định: mã + khóa + cổng giữ nguyên giữa các phiên → máy khách đã quét mã thì nối lại thẳng.
    try {
      final (c, k) = await HostPairing.loadOrCreate().timeout(const Duration(seconds: 3));
      code = c;
      secret = k;
    } catch (e) {
      _logEvent('Không đọc được mã ghép đôi đã lưu ($e) – dùng mã mới cho phiên này, máy khách phải quét lại');
    }
    if (_stopped) return;
    final host = _newHostLink();
    try {
      final e = await HostPairing.listen(host, cancelled: () => _stopped);
      if (e != null && !_stopped) {
        _logEvent('Cổng ${HostPairing.tetherPort} đang bận (${e.osError?.message ?? e.message}) – dùng cổng khác, '
            'máy khách phải quét lại mã QR');
        await host.start();
      }
    } catch (e) {
      _setState('error', 'Không mở được cổng kết nối: $e');
      return;
    }
    if (_stopped) {
      await host.close();
      return;
    }
    _host = host;
    _subs.add(host.states.listen(_onLinkState));
    _subs.add(host.packets.listen(_onPacket));
    await _startPipeline();
    _updateTetherPairing();
    _setState('starting_hotspot', 'Đang tìm Điểm phát di động…');
    await _checkTether();
  }

  void _updateTetherPairing() {
    final s = settings!;
    final host = _host;
    if (host == null) return;
    pairing = PairingInfo(
      ssid: s.tetherSsid.trim(),
      passphrase: s.tetherSecurity == 'open' ? null : s.tetherPassword,
      security: s.tetherSecurity,
      hostIp: tetherIp,
      port: host.port,
      secret: secret,
      code: code,
      mode: 'tether',
    );
  }

  /// Dò Điểm phát di động (lúc đầu và mỗi 2 giây): bật → chờ máy khách; tắt → nhắc bật lại.
  /// App không tự bật được (Android không cho app thường bật Điểm phát di động).
  Future<void> _checkTether() async {
    if (_checkingTether || _stopped || _host == null) return;
    _checkingTether = true;
    try {
      final ip = await _safe(NativeBridge.tetherIp);
      if (_stopped) return;
      final host = _host;
      if (host == null) return;
      if (ip != null) {
        if (ip != tetherIp) {
          _logEvent('Điểm phát di động đang bật, IP $ip');
          tetherIp = ip;
          _updateTetherPairing();
        }
        if (state == 'tether_off' || state == 'starting_hotspot') {
          _setState(host.connected ? 'connected' : 'waiting');
        }
      } else if (!host.connected) {
        // Đang có máy khách nối thì chắc chắn điểm phát còn bật (dò IP có lúc trượt) → không báo tắt
        if (tetherIp != null || state != 'tether_off') _logEvent('Điểm phát di động đang tắt');
        tetherIp = null;
        if (state != 'tether_off') {
          final m = await _safe(NativeBridge.wifiInfo);
          if (_stopped) return;
          _setTetherOff(m?['sta_enabled'] == true);
        }
      }
    } finally {
      _checkingTether = false;
    }
  }

  void _setTetherOff(bool ownWifiOn) {
    final ssid = settings?.tetherSsid.trim();
    if (ownWifiOn) {
      // Nhiều máy (Galaxy S20 FE…) bật Wi-Fi là tắt luôn điểm phát
      _setState('tether_off', 'Wi-Fi của máy này đang bật, có thể đã làm tắt Điểm phát di động "$ssid". '
          'Hãy tắt Wi-Fi rồi bật lại Điểm phát di động.');
    } else {
      _setState('tether_off', 'Bật Điểm phát di động "$ssid" (kéo thanh thông báo xuống → Điểm phát di động).');
    }
  }

  /// Nút "Bật điểm phát": mở trang cài đặt Điểm phát di động.
  Future<void> openTetherSettings() async {
    await _safe(NativeBridge.openTetherSettings, 'mở cài đặt điểm phát');
  }

  Future<void> _startPipeline() async {
    final s = settings;
    if (s == null) return;
    String? dir;
    Glossary? glossary;
    try {
      dir = await NativeBridge.logDir().timeout(nativeTimeout);
    } catch (_) {}
    try {
      final appDir = await NativeBridge.appDir().timeout(nativeTimeout);
      final path = '$appDir${Platform.pathSeparator}glossary.csv';
      if (File(path).existsSync()) {
        final (g, _) = loadGlossary(path);
        if (g.length > 0) glossary = g;
      }
    } catch (e) {
      // File từ khóa hỏng: vẫn dịch bình thường, chỉ không dùng từ khóa (bản cũ: bỏ luôn việc theo dõi internet)
      _logEvent('Không đọc được file từ khóa: $e');
    }
    // Bấm Kết thúc trong lúc đang dựng phần dịch: không mở Soniox nữa (bản cũ vẫn mở 2 phiên Soniox chạy ngầm
    // sau khi phiên đã kết thúc – không ai dùng mà vẫn tốn tiền, tới khi tắt hẳn app)
    if (_stopped) return;
    await _safe(NativeBridge.internetWatch, 'theo dõi internet');
    if (_stopped) return;
    final p = HostPipeline(
      settings: s,
      logDir: dir,
      glossary: glossary,
      sttFactory: debugSttFactory,
      routerOverride: debugRouterFactory?.call(),
      onHeard: (mic, droppedFor, confidence) =>
          (mic == 'host' ? _micStats : _guestStats).addSentence(droppedFor: droppedFor, confidence: confidence),
      onStatus: (key, text) => _send(jsonPacket(PacketType.notice, _nowMs(), _guestNotice(key, text))),
      onCaption: (c) {
        _noteTranslated(c);
        _send(jsonPacket(PacketType.caption, _nowMs(), _captionJson(c)));
        _noteOwnSentence(c, c.speechEndMs);
        _maybeSpeak(c, 0, speechAgeMs: _nowMs() - c.speechEndMs);
      },
      onLive: (speaker, text) =>
          _send(jsonPacket(PacketType.live, _nowMs(), {'speaker': speaker, 'text': text})),
      onChanged: notifyListeners,
      onEvent: _logEvent,
      onBadNetwork: () {
        _logEvent('Có mạng nhưng không vào được internet (Soniox nối mãi không được) – nhờ Android kiểm tra lại mạng');
        unawaited(_safe(NativeBridge.reportBadNetwork, 'báo mạng hỏng'));
      },
    );
    pipeline = p;
    p.start();
    if (p.warnings.isNotEmpty) {
      _send(jsonPacket(PacketType.notice, _nowMs(), _guestNotice('setup', 'Máy chủ chưa cài đặt xong phần dịch.')));
    }
  }

  Map<String, Object?> _captionJson(Caption c) {
    final m = c.toJson();
    final t = c.translatedMs;
    if (t != null) m['age_ms'] = _nowMs() - t;
    // Tuổi của câu tính theo đồng hồ máy chủ (đồng hồ hai máy có thể lệch nhau)
    if (c.speechEndMs > 0) m['speech_age_ms'] = _nowMs() - c.speechEndMs;
    return m;
  }

  // ---------------- đọc bản dịch

  Future<void> _prepareTts() async {
    String status;
    try {
      status = await NativeBridge.ttsPrepare(listenLanguage);
    } catch (e) {
      status = 'no_engine';
    }
    final langName = isHost ? 'tiếng Việt' : 'tiếng Hàn';
    if (status == 'ok') {
      try {
        final prefs = await SharedPreferences.getInstance();
        final saved = prefs.getString('ttsVoice_$listenLanguage');
        if (saved != null && saved.isNotEmpty) await NativeBridge.ttsSetVoice(saved);
      } catch (_) {}
    }
    ttsProblem = switch (status) {
      'ok' => null,
      'missing_data' => 'Máy chưa tải giọng đọc $langName: Cài đặt → Quản lý chung → Chuyển văn bản thành giọng nói '
          '→ chọn Google → tải dữ liệu giọng nói $langName.',
      'not_supported' => 'Bộ đọc của máy không có $langName. Cài "Dịch vụ lời nói của Google" từ Play Store.',
      _ => 'Không mở được bộ đọc văn bản của máy. Cài "Dịch vụ lời nói của Google" từ Play Store.',
    };
    notifyListeners();
  }

  /// Đọc bản dịch của câu người kia nói, bằng ngôn ngữ tai nghe của máy này.
  void _maybeSpeak(Caption c, int ageMs, {int? speechAgeMs}) {
    if (_stopped || !speakEnabled || ttsProblem != null) return;
    if (c.speaker == me || !c.isFinal || c.ignored) return;
    if (c.targetLang != listenLanguage || c.translatedText.trim().isEmpty) return;
    if (c.flags.contains('translation_error')) return;
    // Lớp chặn cuối: không đọc bản dịch dài bất thường so với câu gốc
    if (c.translatedText.length > c.sourceText.length * 4 + 60) {
      if (_spoken.add(c.id)) _logEvent('TTS skip id=${c.id} reason=too_long');
      return;
    }
    if (ageMs > maxSpeakAgeMs || (speechAgeMs != null && speechAgeMs > maxSpeechAgeMs)) {
      if (_spoken.add(c.id)) _logEvent('Không đọc câu đã cũ (${((speechAgeMs ?? ageMs) / 1000).round()} giây)');
      return;
    }
    if (!_spoken.add(c.id)) return;
    if (_spoken.length > 1000) _spoken.remove(_spoken.first);
    final rate = settings?.ttsRate ?? 1.1;
    final now = _nowMs();
    // Lúc người kia nói xong, theo đồng hồ máy này (đồng hồ hai máy có thể lệch nhau)
    final speechEnd = now - (speechAgeMs ?? ageMs);
    _logEvent('TTS queued id=${c.id}');
    _speech.add(SpeechItem(
      id: c.id,
      text: c.translatedText,
      rate: rate,
      speechEndMs: speechEnd,
      deadlineMs: speechEnd + maxQueuedSpeechAgeMs,
    ));
  }

  void _onAudioEvent(String event) {
    if (event.startsWith('mic_route:')) {
      _noteMicKind(event.substring(10));
      return;
    }
    _logEvent('Âm thanh: $event');
    if (event.startsWith('audio_restarted')) {
      // Phần Kotlin vừa tự mở lại micro/loa (micro "chết", sau cuộc gọi…)
      _audioFailed = false;
      _nativeRetrying = false;
      _audioRetries = 0;
      localStatus.remove('audio');
      notifyListeners();
      return;
    }
    if (event.startsWith('audio_failed')) {
      _nativeRetrying = true;
      localStatus['audio'] = 'Micro bị lỗi, đang thử mở lại… (tắt app ghi âm / gọi video khác nếu có)';
      notifyListeners();
      return;
    }
    switch (event) {
      case 'phone_call':
        _clearMicWait();
        localStatus['call'] = 'Đang có cuộc gọi – tạm dừng dịch';
        _send(jsonPacket(
            PacketType.notice,
            _nowMs(),
            isHost
                ? _guestNotice('peer_call', 'Máy kia đang có cuộc gọi – tạm dừng')
                : {'key': 'peer_call', 'text': 'Máy khách đang có cuộc gọi – tạm dừng'}));
      case 'resumed':
        localStatus.remove('call');
        _send(jsonPacket(PacketType.notice, _nowMs(), {'key': 'peer_call', 'text': null}));
      case 'mic_silenced':
        localStatus['mic'] = 'Micro đang bị app khác dùng – tắt app đó để dịch tiếp';
      case 'mic_ok':
        localStatus.remove('mic');
      case 'headset_stuck':
        localStatus['headset'] =
            'Tai nghe Bluetooth không nhận âm thanh (đã thử mở lại 2 lần) – cất tai nghe vào hộp rồi lấy ra, '
            'hoặc tắt/bật Bluetooth, rồi bấm dòng "Chưa dùng được tai nghe" để tìm lại';
    }
    notifyListeners();
  }

  void _clearPlayback() {
    final id = speakingId;
    if (id == null) return;
    speakingId = null;
    _notePlayback(false, id);
  }

  void _onTtsEvent(Map<Object?, Object?> event) {
    final id = event['id'] as String?;
    final st = event['state'];
    _logEvent('TTS $st id=$id');
    if (st == 'retrying') return;
    if (st == 'reinit') {
      _logEvent('Bộ đọc bị tắt – khởi tạo lại (${event['reason'] ?? ''})');
      return;
    }
    if (st == 'error') _logEvent('Lỗi đọc câu (mã ${event['code'] ?? '?'})');
    if (st == 'start') {
      if (isHost && id != null) _noteReadStart(id);
      _speech.onStart(id);
    } else if (st == 'done' || st == 'error' || st == 'stopped') {
      // Đọc lỗi giữa chừng: không dùng thời gian đó để học tốc độ đọc (DE_XUAT_SUA_LOI_V523 mục 2.4)
      _speech.onFinished(id, completed: st == 'done');
    }
    if (st == 'start') {
      speakingId = id;
      _notePlayback(true, id);
    } else if (speakingId == id) {
      speakingId = null;
      _notePlayback(false, id);
    }
    notifyListeners();
  }

  /// Máy này bắt đầu / thôi đọc bản dịch: máy chủ ghi lại để không dịch tiếng đọc lọt vào micro (câu "Hi." ma);
  /// máy khách báo cho máy chủ.
  void _notePlayback(bool playing, String? id) {
    if (isHost) {
      pipeline?.notePlayback('host', playing: playing, captionId: id);
    } else if (connected) {
      _send(jsonPacket(PacketType.control, _nowMs(), {'tts': playing ? 'start' : 'done', 'id': id}));
    }
  }

  static const Map<String, String> _previewText = {
    'vi': 'Xin chào, đây là giọng đọc bản dịch.',
    'ko': '안녕하세요, 번역을 읽어 드리는 목소리예요.',
  };

  Future<List<Map<Object?, Object?>>> voices() async =>
      await _safe(() => NativeBridge.ttsVoices(listenLanguage), 'lấy danh sách giọng đọc') ?? const [];

  /// Chọn giọng, lưu lại cho lần sau, rồi đọc thử.
  Future<void> chooseVoice(String name) async {
    final ok = await _safe(() => NativeBridge.ttsSetVoice(name), 'chọn giọng đọc') ?? false;
    if (ok) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('ttsVoice_$listenLanguage', name);
      } catch (_) {}
      await previewVoice();
    }
  }

  Future<void> previewVoice() =>
      _safe(() => NativeBridge.ttsPreview(_previewText[listenLanguage]!, settings?.ttsRate ?? 1.1), 'đọc thử');

  Future<void> selectAudioDevice(int? id) async {
    final r = await _safe(() => NativeBridge.audioSelect(id), 'chọn thiết bị âm thanh');
    if (r != null) _setRoute(r);
    notifyListeners();
  }

  Future<void> reselectAudio() async {
    final r = await _safe(NativeBridge.audioReselect, 'tìm lại tai nghe');
    if (r != null) _setRoute(r);
    notifyListeners();
  }

  // ---------------- báo lỗi bằng tiếng bíp trong tai nghe + rung
  /// Bật/tắt riêng trên từng máy (mặc định bật).
  bool errorAlertEnabled = true;

  /// Máy kia đã bấm Kết thúc → máy này cũng đã kết thúc (màn hình hội thoại tự đóng).
  bool endedByPeer = false;

  /// Chờ chừng này sau khi gửi "đã kết thúc" rồi mới tắt điểm phát / Wi-Fi (cho gói kịp tới máy kia).
  static Duration byeGrace = const Duration(milliseconds: 200);
  late final ErrorAlerter errorAlerter = ErrorAlerter(_alertNow);

  /// Trạng thái kết nối coi là lỗi (kể cả trước khi từng nối được)
  static const Set<String> errorStates = {
    'hotspot_failed',
    'hotspot_stopped',
    'wifi_unavailable',
    'error',
    'tether_off',
    'tether_setup',
  };

  /// Thông báo không phải lỗi: tạm dừng (người dùng bấm), tự nghỉ khi im lặng, chính máy này đang gọi điện
  /// (người dùng tự biết).
  static const Set<String> _notErrors = {'paused', 'sleep', 'call', 'host_wifi'};

  /// Các lỗi đang có trên máy này (khóa → chữ) – giống phần cảnh báo trên màn hình, cộng mất kết nối.
  Map<String, String> currentProblems() {
    final m = <String, String>{};
    if (errorStates.contains(state)) {
      m['state:$state'] = message ?? state;
    } else if (_wasConnected && !connected) {
      final lostAt = _linkLostAtMs;
      final quietWhilePaused = paused && lostAt != null && _nowMs() - lostAt < pausedLinkAlertMs;
      if (!quietWhilePaused) m['link'] = message ?? 'Mất kết nối';
    }
    for (final e in localStatus.entries) {
      if (!_notErrors.contains(e.key)) m['local:${e.key}'] = e.value;
    }
    if (ttsProblem != null) m['tts'] = ttsProblem!;
    final p = pipeline;
    if (p != null) {
      for (final e in p.status.entries) {
        if (_notErrors.contains(e.key)) continue;
        // Chỉ đang dùng âm thanh nhẹ (câu dịch không chậm): ghi trên màn hình, không phải lỗi
        if (e.key == 'weak' && !p.weakSignal) continue;
        m['status:${e.key}'] = e.value;
      }
      for (final w in p.warnings) {
        m['warn:$w'] = w;
      }
    }
    for (final e in notices.entries) {
      if (!_notErrors.contains(e.key)) m['peer:${e.key}'] = e.value;
    }
    return m;
  }

  void _alertNow(Map<String, String> fresh) {
    _logEvent('Báo lỗi (bíp tai nghe + rung): ${fresh.values.join(' | ')}');
    // Đang gọi điện: không phát tiếng bíp vào cuộc gọi, chỉ rung
    final tone = !localStatus.containsKey('call');
    unawaited(_safe(() => NativeBridge.alertError(tone: tone), 'báo lỗi').then((done) {
      if (done != null) _logEvent('  → $done');
    }));
  }

  Future<void> setErrorAlertEnabled(bool on) async {
    errorAlertEnabled = on;
    errorAlerter.reset();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('errorAlert', on);
    } catch (_) {}
    notifyListeners();
  }

  /// Thử tiếng bíp + rung (nút trong bảng chi tiết).
  Future<void> testErrorAlert() => _safe(() => NativeBridge.alertError(), 'thử báo lỗi');

  void setSpeakEnabled(bool on) {
    speakEnabled = on;
    if (!on) unawaited(_stopSpeaking());
    notifyListeners();
  }

  // ---------------- tạm dừng (máy chủ bấm; máy khách làm theo)

  /// Máy chủ: đang tạm dừng dịch. Máy khách: máy chủ đang tạm dừng.
  /// Khi tạm dừng: tắt micro cả hai máy, đóng Soniox, không dịch, cho màn hình tắt – đỡ tốn pin và dữ liệu.
  /// Kết nối hai máy vẫn giữ (chỉ vài gói ping nhỏ mỗi giây) nên tiếp tục là chạy ngay, không phải quét mã.
  bool paused = false;
  bool _pausing = false;

  /// Nút Tạm dừng / Tiếp tục trên máy chủ. Bấm dồn dập trong lúc đang chuyển: luôn kết thúc đúng theo LẦN BẤM
  /// CUỐI (bản đầu bỏ qua lần bấm đến giữa chừng → có thể dừng lại ở trạng thái người dùng không muốn).
  Future<void> setPaused(bool on) {
    if (!isHost || _stopped) return Future.value();
    _wantPaused = on;
    return _pauseLoop ??= _runPauseLoop().whenComplete(() => _pauseLoop = null);
  }

  bool _wantPaused = false;
  Future<void>? _pauseLoop;

  Future<void> _runPauseLoop() async {
    _pausing = true;
    try {
      while (!_stopped && _wantPaused != paused) {
        await _applyPaused(_wantPaused);
      }
    } finally {
      _pausing = false;
      notifyListeners();
    }
  }

  Future<void> _applyPaused(bool on) async {
    paused = on;
    if (!on && connected) _pingPeer();
    _logEvent(on ? 'Tạm dừng dịch' : 'Tiếp tục dịch');
    _sendPauseState();
    notifyListeners();
    if (on) {
      micLevel = 0;
      _clearMicWait();
      _logMicStats();
      await pipeline?.pause();
      await _stopSpeaking();
      await _safe(NativeBridge.audioStop, 'tắt micro');
      _audioFailed = false;
      localStatus.remove('audio');
      await _safe(() => NativeBridge.keepScreenOn(false), 'cho màn hình tắt');
      await _safe(() => NativeBridge.serviceStart(_serviceText, stopLabel: _stopLabel), 'đổi thông báo');
    } else {
      await _startAudio();
      pipeline?.resume();
      await _safe(() => NativeBridge.keepScreenOn(settings?.keepScreenOn ?? true), 'giữ màn hình sáng');
      await _safe(() => NativeBridge.serviceStart(_serviceText, stopLabel: _stopLabel), 'đổi thông báo');
    }
    route = await _safe(NativeBridge.audioRoute) ?? route;
  }

  /// Báo máy khách: tắt / bật micro (điều khiển) + dòng thông báo tiếng Hàn (máy khách bản cũ vẫn hiện được).
  void _sendPauseState() {
    if (!isHost) return;
    _send(jsonPacket(PacketType.control, _nowMs(), {'paused': paused}));
    _send(jsonPacket(
        PacketType.notice,
        _nowMs(),
        _guestNotice(
            'paused', paused ? 'Máy chủ đang tạm dừng dịch. Khi máy chủ tiếp tục, phần dịch tự chạy lại.' : null)));
  }

  /// Máy khách: máy chủ vừa tạm dừng / tiếp tục. Hai lệnh đến sát nhau (máy chủ bấm Tạm dừng rồi Tiếp tục ngay)
  /// được làm LẦN LƯỢT và luôn kết thúc theo lệnh cuối. Bản cũ chạy hai lệnh chồng nhau: lệnh "tắt micro" của
  /// lần dừng chạy SAU lệnh "mở micro" của lần tiếp tục → micro máy khách tắt hẳn mà không ai biết.
  Future<void> _onPeerPaused(bool on) {
    if (isHost || _stopped) return Future.value();
    _wantPaused = on;
    return _pauseLoop ??= _runPeerPauseLoop().whenComplete(() => _pauseLoop = null);
  }

  Future<void> _runPeerPauseLoop() async {
    _pausing = true;
    try {
      while (!_stopped && _wantPaused != paused) {
        await _applyPeerPaused(_wantPaused);
      }
    } finally {
      _pausing = false;
      notifyListeners();
    }
  }

  Future<void> _applyPeerPaused(bool on) async {
    paused = on;
    if (!on && connected) _pingPeer();
    _logEvent(on ? 'Máy chủ tạm dừng dịch – tắt micro' : 'Máy chủ tiếp tục dịch – mở micro');
    notifyListeners();
    if (on) {
      micLevel = 0;
      _clearMicWait();
      _logMicStats();
      _resendBuffer.clear();
      await _stopSpeaking();
      await _safe(NativeBridge.audioStop, 'tắt micro');
      _audioFailed = false;
      localStatus.remove('audio');
      await _safe(() => NativeBridge.keepScreenOn(false), 'cho màn hình tắt');
    } else {
      await _startAudio();
      await _safe(() => NativeBridge.keepScreenOn(settings?.keepScreenOn ?? true), 'giữ màn hình sáng');
    }
    route = await _safe(NativeBridge.audioRoute) ?? route;
    notifyListeners();
  }

  // ---------------- chế độ nói của người cầm máy này

  void setPushToTalk(bool on) {
    pushToTalk = on;
    pressed = false;
    if (isHost) {
      pipeline?.setPushToTalk('host', on);
    } else {
      _sendInOrder(jsonPacket(PacketType.control, _nowMs(), {'ptt': on, 'pressed': false}));
    }
    notifyListeners();
  }

  void pressToTalk() {
    if (!pushToTalk) return;
    pressed = true;
    if (isHost) {
      pipeline?.press('host');
    } else {
      _sendInOrder(jsonPacket(PacketType.control, _nowMs(), {'ptt': true, 'pressed': true}));
    }
    notifyListeners();
  }

  void releaseToTalk() {
    if (!pushToTalk || !pressed) return;
    pressed = false;
    if (isHost) {
      pipeline?.release('host');
    } else {
      _sendInOrder(jsonPacket(PacketType.control, _nowMs(), {'ptt': true, 'pressed': false}));
    }
    notifyListeners();
  }

  Future<void> _startGuest() async {
    final info = pairing!;
    if ((await _safe(NativeBridge.sdkInt) ?? 29) < 29) {
      _setState('error', 'Máy khách cần Android 10 trở lên.');
      return;
    }
    await _connectGuest(info);
  }

  Future<void> _connectGuest(PairingInfo info) async {
    if (info.isTether) {
      await _connectGuestTether(info);
      return;
    }
    // Có giới hạn thời gian: phần Android không trả lời thì vẫn xin vào Wi-Fi bình thường (không kẹt ở đây)
    otherWifiWarning = await _safe(NativeBridge.otherWifiWithInternet) ?? false;
    if (otherWifiWarning) _logEvent('Máy khách đang nối Wi-Fi khác có internet – có thể bị kéo ra');
    final guest = _newGuestLink(info);
    _guest = guest;
    _subs.add(guest.states.listen(_onLinkState));
    _subs.add(guest.packets.listen(_onPacket));
    guest.start();
    _setState('joining_wifi', 'Bấm "Kết nối" trên hộp thoại của Android để vào Wi-Fi ${info.ssid}');
    await _safe(() => NativeBridge.wifiJoin(info.ssid, info.passphrase, info.security), 'xin vào Wi-Fi');
  }

  /// Máy khách, chế độ Điểm phát di động: KHÔNG xin vào mạng bằng hộp thoại riêng của app (cách cũ, mỗi lần mất
  /// là phải xin lại). Thay vào đó lưu mạng của máy chủ như Wi-Fi thường (một lần duy nhất) → Android tự nối,
  /// tự nối lại khi ở gần; app chỉ theo dõi Wi-Fi và nối TCP tới cổng mạng.
  Future<void> _connectGuestTether(PairingInfo info) async {
    otherWifiWarning = false;
    wifiSettingsHint = false;
    _guestStartMs = _nowMs();
    final guest = _newGuestLink(info);
    _guest = guest;
    _subs.add(guest.states.listen(_onLinkState));
    _subs.add(guest.packets.listen(_onPacket));
    guest.start();
    _logEvent('Chế độ Điểm phát di động: ${info.ssid}');
    _setState('joining_wifi', 'Đang chờ vào Wi-Fi "${info.ssid}" của máy chủ…');
    _resetHostJoin();
    await _loadHostApproval(info);
    await _safe(() => NativeBridge.wifiWatch(info.ssid), 'theo dõi Wi-Fi');
    unawaited(_ensureWifiSaved(info));
  }

  static String _plainWifiKey(PairingInfo info) => '${info.ssid}\n${info.passphrase ?? ''}\n${info.security}';

  /// Chuỗi lưu trong SharedPreferences: bản băm, không còn mật khẩu dạng chữ thường (DE_XUAT_SUA_LOI_V523 mục 3).
  static String savedWifiKey(PairingInfo info) => 'sha256:${sha256Hex(_plainWifiKey(info))}';

  /// Đã lưu mạng này chưa. Bản cũ (≤ 5.25) lưu chữ thường: khớp thì đổi sang bản băm, khỏi hỏi lưu lại.
  static Future<bool> wifiAlreadySaved(SharedPreferences? prefs, PairingInfo info) async {
    final key = savedWifiKey(info);
    final stored = prefs?.getString('savedTetherWifi');
    if (stored == null) return false;
    if (stored == key) return true;
    if (stored == _plainWifiKey(info)) {
      await prefs?.setString('savedTetherWifi', key);
      return true;
    }
    if (!stored.startsWith('sha256:')) await prefs?.remove('savedTetherWifi'); // mật khẩu cũ dạng chữ: xóa đi
    return false;
  }

  /// Lưu mạng của máy chủ vào máy khách (hộp thoại "Lưu mạng Wi-Fi?" của Android) – chỉ lần đầu, hoặc khi
  /// tên/mật khẩu đổi, hoặc khi người dùng bấm lưu lại ([force]).
  Future<void> _ensureWifiSaved(PairingInfo info, {bool force = false}) async {
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {}
    final key = savedWifiKey(info);
    if (!force && await wifiAlreadySaved(prefs, info)) {
      hostWifiSaved = true;
      return;
    }
    if (!force) {
      // Máy có thể đã nối sẵn mạng này (lưu từ trước bằng tay): chờ chút, nối được thì khỏi hỏi
      await Future<void>.delayed(const Duration(seconds: 3));
      if (_stopped || !identical(pairing, info)) return;
      if (connected) {
        await prefs?.setString('savedTetherWifi', key);
        hostWifiSaved = true;
        return;
      }
    }
    if (hostJoinBusy) return; // Android đang hỏi "Kết nối": không chồng thêm hộp thoại "Lưu mạng"
    _savingWifi = true;
    final result = await _safe(() => NativeBridge.wifiSave(info.ssid, info.passphrase, info.security), 'lưu Wi-Fi',
        const Duration(minutes: 1)); // chờ người dùng trả lời hộp thoại
    _savingWifi = false;
    if (_stopped) return;
    _logEvent('Lưu Wi-Fi "${info.ssid}": ${result ?? 'lỗi'}');
    switch (result) {
      case 'saved':
        await prefs?.setString('savedTetherWifi', key);
        hostWifiSaved = true;
        wifiSettingsHint = false;
        if (!connected) _setState(state, 'Đã lưu Wi-Fi "${info.ssid}" – đang chờ máy tự nối…');
      case 'unsupported':
      case 'no_screen':
        wifiSettingsHint = true;
        _setState(state, 'Mở Cài đặt Wi-Fi, chọn "${info.ssid}" và nhập mật khẩu "${info.passphrase ?? ''}" (chỉ một lần).');
      default:
        wifiSettingsHint = true;
        _setState(state, 'Chưa lưu được Wi-Fi "${info.ssid}". Bấm "Lưu Wi-Fi" hoặc nối tay trong Cài đặt Wi-Fi.');
    }
  }

  Future<void> _loadHostApproval(PairingInfo info) async {
    _hostApproved = false;
    _sdk = await _safe(NativeBridge.sdkInt) ?? 0;
    try {
      _hostApproved = (await SharedPreferences.getInstance()).getString('approvedHostWifi') == savedWifiKey(info);
    } catch (_) {}
  }

  Future<void> _setHostApproved(bool on) async {
    final info = pairing;
    if (info == null || on == _hostApproved) return;
    _hostApproved = on;
    try {
      final prefs = await SharedPreferences.getInstance();
      on ? await prefs.setString('approvedHostWifi', savedWifiKey(info)) : await prefs.remove('approvedHostWifi');
    } catch (_) {}
  }

  void _resetHostJoin() {
    hostJoinBusy = false;
    _hostJoinDeclined = false;
    _autoJoins = 0;
    _reattaches = 0;
    _quickFails = 0;
  }

  /// Nút "Nối lại" trên máy khách: không cần quét mã. Đúng điểm phát rồi thì gắn lại Wi-Fi và nối lại ngay;
  /// đang ở Wi-Fi khác / chưa có Wi-Fi thì xin Android chuyển sang điểm phát của máy chủ.
  Future<void> reconnect() async {
    final info = pairing;
    if (isHost || _stopped || connected || info == null) return;
    _logEvent('Bấm "Nối lại"');
    if (!info.isTether) return rejoin(info);
    if (hostJoinBusy) return;
    final now = _nowMs();
    final again = now - _reconnectTapMs < 30000; // vừa bấm mà vẫn chưa được: thử cách kia
    _reconnectTapMs = now;
    _resetHostJoin();
    if (_onHostWifi && !again) return _reattachWifi();
    await _requestHostWifi(auto: false);
  }

  Future<void> _requestHostWifi({required bool auto}) async {
    final info = pairing!;
    hostJoinBusy = true;
    _hostJoinStartMs = _nowMs();
    if (auto) _autoJoins++;
    final silent = auto && _silentJoin;
    if (_logThisJoin) {
      _logEvent('Xin Android chuyển sang Wi-Fi "${info.ssid}"${auto ? ' (tự động, lần $_autoJoins'
          '${_onScreen ? '' : ', app đang chạy nền'})' : ''}');
    }
    _setState('joining_wifi', silent
        ? _searchingText
        : 'Đang chuyển sang Wi-Fi "${info.ssid}". Android hỏi thì chọn mạng này rồi bấm "Kết nối".');
    final ok = await _safe(() => NativeBridge.wifiJoinHost(info.ssid, info.passphrase, info.security), 'chuyển Wi-Fi');
    if (ok == true || _stopped) return;
    // Wi-Fi đang tắt, hoặc Android không cho xin: người dùng bấm thì mở thẳng Cài đặt Wi-Fi
    _endHostJoin(auto ? null : 'Mở Cài đặt Wi-Fi và chọn "${info.ssid}".');
    if (!auto) await _safe(NativeBridge.openWifiSettings);
  }

  String get _searchingText =>
      'Đang tự tìm lại Wi-Fi "${pairing?.ssid}" của máy chủ. Máy chủ bật Điểm phát di động là tự nối, không cần bấm gì.';

  /// Điểm phát tắt hàng giờ: chỉ ghi vài lần đầu rồi thưa dần, không lấp đầy nhật ký.
  bool get _logThisJoin => _autoJoins <= 3 || _autoJoins % 10 == 0;

  void _endHostJoin(String? text) {
    hostJoinBusy = false;
    _hostJoinEndMs = _nowMs();
    if (connected) return;
    // Còn tự tìm tiếp: giữ nguyên trạng thái, không nhấp nháy (và không bíp lại) mỗi lượt
    _setState(_silentJoin && !_hostJoinDeclined ? 'joining_wifi' : (_wifiReady ? 'connecting' : 'wifi_lost'), text ?? message);
  }

  void _onHostJoin(String? st) {
    if (!hostJoinBusy) return;
    final took = _nowMs() - _hostJoinStartMs;
    if (st == 'joined') {
      hostJoinBusy = false;
      _quickFails = 0;
      _joinFresh = true;
      unawaited(_setHostApproved(true));
      _hostJoinEndMs = _nowMs();
      _reattachMs = _nowMs(); // vừa vào mạng mới: cho đủ thời gian nối trước khi gắn lại
      if (!connected) _guest?.networkReady = false; // bỏ lần nối dở qua mạng cũ; "available" ngay sau đây mở lại
      _logEvent('Đã chuyển sang Wi-Fi của máy chủ (${(took / 1000).toStringAsFixed(1)} giây)');
      return;
    }
    if (_silentJoin) {
      // Không thấy điểm phát thì Android dò đủ 3 lượt (hơn 20 giây) mới thôi. Hai lần liền trả lời quá nhanh: sự cho
      // phép đã bị xóa (Android lại hỏi, người dùng bấm Hủy) hoặc sai mật khẩu → về cách hỏi thường, không hỏi dồn.
      _quickFails = took < quickFailMs ? _quickFails + 1 : 0;
      if (_quickFails < 2) {
        if (_logThisJoin) _logEvent('Chưa thấy Wi-Fi của máy chủ sau ${(took / 1000).toStringAsFixed(0)} giây – sẽ tự tìm tiếp');
        _endHostJoin(_searchingText);
        return;
      }
      unawaited(_setHostApproved(false));
    }
    // Android không phân biệt "bấm Hủy" với "không thấy mạng"; nhanh như vậy là người dùng bấm Hủy → thôi tự hỏi lại
    _hostJoinDeclined = took < 25000;
    _logEvent('Chưa chuyển được sang Wi-Fi của máy chủ sau ${(took / 1000).toStringAsFixed(0)} giây');
    _endHostJoin('Chưa vào được Wi-Fi "${pairing?.ssid}". Máy chủ phải đang bật Điểm phát di động; bật rồi thì bấm "Nối lại".');
  }

  /// Đúng Wi-Fi mà không nối được: gắn lại Wi-Fi cho app rồi nối lại từ đầu (việc duy nhất "Quét lại mã" giúp được).
  Future<void> _reattachWifi() async {
    final guest = _guest;
    if (guest == null) return;
    _reattachMs = _nowMs();
    _reattaches++;
    _logEvent('Đúng Wi-Fi nhưng chưa nối được máy chủ → gắn lại Wi-Fi (lần $_reattaches)');
    guest.networkReady = false;
    await _safe(() => NativeBridge.wifiWatch(pairing?.ssid), 'theo dõi Wi-Fi');
    // Còn Wi-Fi thì Android báo "available" lại ngay. Không báo gì = Wi-Fi đã mất
    await Future<void>.delayed(const Duration(seconds: 3));
    if (_stopped || connected || !identical(guest, _guest) || guest.networkReady || !_wifiReady) return;
    _onWifiEvent({'type': 'wifi', 'state': 'lost'});
  }

  /// Nút "Lưu Wi-Fi" trên máy khách.
  Future<void> saveHostWifi() async {
    final info = pairing;
    if (info == null || !info.isTether) return;
    await _ensureWifiSaved(info, force: true);
  }

  /// Kết thúc phiên. Gọi nhiều lần cũng chỉ chạy một lần; phiên mới bắt đầu sẽ chờ việc dọn dẹp này xong.
  Future<void> stop() {
    final existing = _stopFuture;
    if (existing != null) return existing;
    final f = _stopInner();
    _stopFuture = f;
    _previousStop = f;
    unawaited(f.whenComplete(() {
      if (identical(_previousStop, f)) _previousStop = null;
    }));
    return f;
  }

  Future<void>? _stopFuture;

  Future<void> _stopInner() async {
    _logMicStats();
    _logSessionLatency();
    final power = _power.summary();
    if (power != null) _logEvent(power);
    _logEvent(endedByPeer ? 'Kết thúc phiên (máy kia đã kết thúc)' : 'Kết thúc phiên');
    _stopped = true;
    // Ghép đôi cố định (Điểm phát di động): giữ thông tin máy chủ để lần sau nối lại thẳng, khỏi quét mã.
    final forget = pairing?.isTether == true ? Future<void>.value() : _updateRecovery(clear: true);
    if (identical(_activeHost, this)) _activeHost = null;
    if (identical(_activeGuest, this)) _activeGuest = null;
    _rejoinTimer?.cancel();
    _resumeTimer?.cancel();
    _dropAudioOut();
    _micOpus?.close();
    _micOpus = null;
    _notifyTimer?.cancel();
    _tickTimer?.cancel();
    _routeTimer?.cancel();
    // 0. Báo máy kia "đã kết thúc" để máy đó kết thúc theo (không tưởng là mất kết nối, không bíp báo lỗi).
    //    Gửi TRƯỚC khi tắt điểm phát / Wi-Fi, chờ gói đi hết rồi mới tắt.
    if (connected && !endedByPeer) {
      _send(jsonPacket(PacketType.control, _nowMs(), {'bye': true}));
      try {
        await (isHost ? _host?.flush() : _guest?.flush());
      } catch (_) {}
      await Future<void>.delayed(byeGrace);
    }
    try {
      WidgetsBinding.instance.removeObserver(this);
    } catch (_) {}
    // 1. Tắt phần Android TRƯỚC (nhanh, không phụ thuộc mạng): micro, đọc, điểm phát / Wi-Fi, chạy nền.
    //    Bản cũ tắt Soniox trước (mất tới vài giây khi mạng kém) → bấm Kết thúc rồi bắt đầu lại ngay thì
    //    lệnh tắt cũ chạy sau và tắt luôn micro / điểm phát của phiên mới. Mỗi bước lỗi không chặn bước sau.
    const t = Duration(seconds: 3);
    await _stopSpeaking(t);
    await _safe(NativeBridge.audioStop, 'tắt micro', t);
    await _safe(isHost ? NativeBridge.hotspotStop : NativeBridge.wifiLeave, 'tắt Wi-Fi', t);
    await _safe(() => NativeBridge.keepScreenOn(false), null, t);
    await _safe(NativeBridge.serviceStop, 'tắt chạy nền', t);
    // 2. Phần Dart: ngắt nghe sự kiện, đóng kết nối hai máy, chốt câu cuối, đóng Soniox + biên bản.
    for (final s in _subs) {
      try {
        await s.cancel();
      } catch (_) {}
    }
    _subs.clear();
    try {
      await _host?.close();
    } catch (_) {}
    try {
      await _guest?.close();
    } catch (_) {}
    try {
      await pipeline?.stop().timeout(const Duration(seconds: 6));
    } catch (e) {
      _logEvent('Lỗi khi dừng nhận dạng/dịch: $e');
    }
    await forget.timeout(const Duration(seconds: 1), onTimeout: () {
      _logEvent('Kho bảo mật chậm khi xóa thông tin nối lại');
    });
    final f = _eventFile;
    _eventFile = null;
    try {
      f?.closeSync();
    } catch (_) {}
  }

  void setSendMic(bool value) {
    sendMic = value;
    notifyListeners();
  }

  void setPlayIncoming(bool value) {
    playIncoming = value;
    notifyListeners();
  }

  // ---------------------------------------------------------------- sự kiện

  /// Ảnh chụp trạng thái phiên (giống bảng Chẩn đoán) để đưa vào nhật ký gửi hỗ trợ.
  String diagnosticsText() {
    final p = pipeline;
    final r = route;
    return [
      'Vai trò: ${isHost ? 'máy chủ' : 'máy khách'} · trạng thái: $state${message == null ? '' : ' ($message)'}'
          '${paused ? ' · ĐANG TẠM DỪNG' : ''}${pushToTalk ? ' · Giữ để nói' : ''}',
      'Cách nối: ${tetherMode ? 'Điểm phát di động "${pairing?.ssid ?? ''}"' : 'điểm phát riêng'} · máy kia: ${peerAddress ?? '-'}',
      'Độ trễ khứ hồi: ${rttMs ?? '-'} ms · ping nhận $pongsReceived / gửi $pingsSent · âm thanh gửi $sentAudio, nhận '
          '${receivedAudio.received}, mất ${receivedAudio.lost}',
      'Nối lại: $reconnects · do kẹt: $stallResets · bật lại điểm phát: $hotspotRestarts'
          '${staApConcurrency == null ? '' : ' · Wi-Fi + điểm phát cùng lúc: $staApConcurrency'}',
      'Âm thanh: chạy ${r.running} · thu ${r.input ?? '-'} · phát ${r.output ?? '-'} · tai nghe ${r.headset} · '
          'Bluetooth ${r.bluetooth} · kiểu $audioSource · tự mở lại ${r.restarts} · đợi cuộc gọi ${r.pausedForCall}',
      'Pin: ${health.level ?? '?'}%${health.charging ? ' (sạc)' : ''} · ${health.tempC?.toStringAsFixed(1) ?? '?'}°C · '
          'mức nóng ${health.thermal}',
      if (isHost) 'Internet: ${p?.internetOk ?? '?'} qua ${_networkName(networkType)} · đổi mạng $networkChanges lần',
      if (p != null) ...[
        'Soniox: tôi "${p.sttStatus['host']}" · đối tác "${p.sttStatus['guest']}" · đã gửi '
            '${(p.sonioxBytes / 1e6).toStringAsFixed(1)} MB · chuyển mạng không ngắt ${p.sonioxHandovers}',
        'Tự nghỉ: ${p.autoSleepAfter == null ? 'tắt' : '${p.autoSleepAfter!.inMinutes} phút'} · đang nghỉ ${p.sleeping} · '
            'đã nghỉ ${p.sleeps} / thức ${p.wakes} · số câu ${p.captions.items.length}',
      ],
      'Đọc bản dịch: bỏ $speechDropped câu · đọc nhanh để đuổi kịp ${_speech.fastReads} câu · '
          'ước ${_speech.msPerChar.round()} ms/ký tự · máy kia đang nghe: $peerListening',
      if (warnings.isNotEmpty) 'Cảnh báo đang hiện:\n${warnings.map((w) => '  • $w').join('\n')}',
      'File nhật ký sự kiện: ${eventFileName ?? '-'}',
    ].join('\n');
  }

  static String _networkName(String? t) => switch (t) {
        'wifi' => 'Wi-Fi',
        'cellular' => 'dữ liệu di động',
        null => 'chưa rõ',
        _ => t,
      };

  /// Đọc pin / nhiệt độ; đổi trạng thái thì hiện cảnh báo trên máy này và báo cho máy kia.
  // ---------------------------------------------------------------- đo độ trễ từng chặng (máy chủ)

  /// Mỗi bao nhiêu giây ghi một dòng tóm tắt độ trễ vào nhật ký.
  static int latencySummaryEverySeconds = 300;

  final ArrivalLag guestAudioLag = ArrivalLag();
  final LatencyWindow latency = LatencyWindow();
  int _secMaxGuestLag = -1;
  int _latencyTicks = 0;
  int _lastSlowAudioLogMs = 0;
  final Set<String> _latencyCounted = {};

  void _noteGuestAudioArrival(int packetTimeMs) {
    final lag = guestAudioLag.add(_nowMs(), packetTimeMs);
    if (lag > _secMaxGuestLag) _secMaxGuestLag = lag;
  }

  /// Như [latency] nhưng không xóa mỗi 5 phút: ghi một dòng khi kết thúc phiên.
  final LatencyWindow _sessionLatency = LatencyWindow();
  int _finalSentences = 0;
  int _incompleteSentences = 0;

  void _addLatency(String key, int ms) {
    latency.add(key, ms);
    _sessionLatency.add(key, ms);
  }

  void _logSessionLatency() {
    final s = settings;
    if (!isHost || s == null) return;
    final line = _sessionLatency.sessionSummary('${s.primaryLabel}, suy nghĩ ${s.thinkingMode}, '
        'ngữ cảnh ${s.useContext ? 'bật' : 'tắt'}');
    if (line != null) _logEvent('$line | câu chưa trọn: $_incompleteSentences/$_finalSentences');
  }

  void _noteTranslated(Caption c) {
    final t = c.translatedMs;
    if (!c.isFinal || c.ignored || t == null || c.speechEndMs <= 0) return;
    if (!_latencyCounted.add('tr:${c.id}')) return;
    final side = c.speaker == 'guest' ? 'g' : 'h';
    _addLatency('${side}_tr', t - c.speechEndMs);
    _finalSentences++;
    if (c.flags.contains('incomplete')) _incompleteSentences++;
    final first = c.firstTokenMs;
    if (first != null && first > 0) _addLatency('${side}_first', first);
  }

  /// Bắt đầu đọc bản dịch vào tai (máy chủ đọc câu của máy khách, hoặc máy khách báo đọc câu của máy chủ).
  void _noteReadStart(String id) {
    final c = pipeline?.captions[id];
    if (c == null || c.speechEndMs <= 0) return;
    if (!_latencyCounted.add('read:$id')) return;
    _addLatency(c.speaker == 'guest' ? 'g_read' : 'h_read', _nowMs() - c.speechEndMs);
  }

  void _latencyTick() {
    final p = pipeline;
    final now = _nowMs();
    if (_secMaxGuestLag >= 0) {
      latency.add('g_link', _secMaxGuestLag);
      // Âm thanh máy khách tới chậm hẳn: ghi giờ cụ thể (tối đa mỗi phút một dòng) để đối chiếu nhật ký hai máy
      if (_secMaxGuestLag >= 2000 && now - _lastSlowAudioLogMs > 60000) {
        _lastSlowAudioLogMs = now;
        _logEvent('Âm thanh máy khách tới máy chủ chậm ${(_secMaxGuestLag / 1000).toStringAsFixed(1)} giây '
            '(Wi-Fi giữa hai máy)');
      }
      _secMaxGuestLag = -1;
      if (p != null && !paused) {
        final g = p.sttLagMs('guest');
        if (g != null) latency.add('g_stt', g);
      }
    }
    if (p != null && !paused) {
      final h = p.sttLagMs('host');
      if (h != null) latency.add('h_stt', h);
    }
    if (_latencyCounted.length > 4000) _latencyCounted.clear();
    if (++_latencyTicks % latencySummaryEverySeconds == 0) {
      final line = latency.summary(latencySummaryEverySeconds ~/ 60);
      if (line != null) _logEvent(line);
      latency.clear();
    }
  }

  /// Dịch vụ chạy nền đã bật được lúc bắt đầu phiên (để [_checkService] biết cần giữ nó).
  bool _serviceWanted = false;
  bool _serviceRestarting = false;
  int _serviceRestarts = 0;

  /// Mỗi 10 giây: dịch vụ chạy nền còn chạy không. Bị tắt giữa phiên (máy thật 29/11: phiên khác kết thúc đã tắt
  /// nó) thì micro bị Android tắt mỗi khi app xuống nền và app dễ bị dọn → bật lại ngay.
  Future<void> _checkService({bool foreground = false}) async {
    if (_stopped || _serviceRestarting) return;
    _serviceRestarting = true;
    try {
      final mode = await _safe(NativeBridge.serviceMode);
      if (_stopped) return;
      if (mode == 'microphone' || mode == 'plain') {
        _serviceRestarts = 0;
        if (localStatus.remove('service') != null) notifyListeners();
        return;
      }
      if (mode != null && !(foreground && mode == 'connected_device')) return;
      if (_serviceRestarts >= 3) return;
      _serviceRestarts++;
      _logEvent('Khôi phục chạy nền (lần $_serviceRestarts, kiểu ${mode ?? "chưa chạy"})');
      final ok = await _safe(
              () => NativeBridge.serviceStart(_serviceText, wifiScan: _guestScans, stopLabel: _stopLabel),
              'bật lại chạy nền') ??
          false;
      if (_stopped) return;
      if (!ok) {
        localStatus['service'] = 'Chưa bật được chạy nền. Mở lại app để thử lại.';
        _logEvent('Không bật lại được dịch vụ chạy nền');
        notifyListeners();
        return;
      }
      await _checkServiceMode();
    } finally {
      _serviceRestarting = false;
    }
  }

  Future<void> _checkHealth() async {
    final m = await _safe(NativeBridge.deviceHealth);
    if (m == null || _stopped) return;
    final power = _power.add(m, _powerLabel, _nowMs());
    if (power != null) _logEvent(power);
    final wasHot = health.hot;
    final changed = health.update(m);
    if (health.hot != wasHot) {
      // Nóng máy: chỉ ghi nhật ký (không hiện, không bíp, không báo máy kia)
      _logEvent('Nhiệt độ ${health.tempC?.toStringAsFixed(1) ?? '?'}°C, mức nóng Android ${health.thermal}'
          '${health.hot ? ' – NÓNG' : ' – đã nguội'}');
    }
    if (!changed) return;
    final own = isHost ? health.ownOnHost() : health.ownOnGuest();
    if (own == null) {
      localStatus.remove('battery');
    } else {
      localStatus['battery'] = own;
    }
    _logEvent('Pin ${health.level ?? '?'}%${health.charging ? ' (đang sạc)' : ''}, '
        '${health.tempC?.toStringAsFixed(1) ?? '?'}°C, mức nóng Android ${health.thermal}'
        '${health.lowBattery ? ' – PIN YẾU' : ''}${health.hot ? ' – NÓNG' : ''}');
    _sendHealth();
    notifyListeners();
  }

  /// Gói thông báo gửi sang máy khách: chữ tiếng Việt (máy khách tự đổi sang ngôn ngữ nó đang hiển thị) và chữ tiếng
  /// Hàn ở 'text' cho máy khách bản cũ (≤ 5.29), vốn chỉ hiện đúng chữ nhận được.
  static Map<String, Object?> _guestNotice(String key, String? vi) =>
      {'key': key, 'text': vi == null ? null : koreanOf(vi), 'vi': vi};

  /// Dòng chữ và nút trên thông báo của Android (theo ngôn ngữ hiển thị đang chọn).
  String get _serviceText => loc(isHost
      ? (paused ? 'Máy chủ – đang tạm dừng dịch' : 'Máy chủ – đang dịch hội thoại')
      : 'Máy khách – đang dịch hội thoại');
  static String get _stopLabel => tr('Kết thúc', '끝내기');

  /// Máy chủ → máy khách: xem [_guestNotice]. Máy khách → máy chủ: gói thông báo tiếng Việt
  /// (máy chủ bản cũ cũng hiện được, không cần sửa gì bên đó).
  void _sendHealth() {
    if (!connected) return;
    if (isHost) {
      _send(jsonPacket(PacketType.notice, _nowMs(), _guestNotice('host_device', health.hostForGuest())));
    } else {
      _send(jsonPacket(PacketType.notice, _nowMs(), {'key': 'guest_device', 'text': health.guestForHost()}));
    }
  }

  void _setState(String newState, [String? newMessage]) {
    state = newState;
    message = newMessage;
    notifyListeners();
  }

  void _onWifiEvent(Map<Object?, Object?> event) {
    final type = event['type'];
    final st = event['state'] as String?;
    final msg = event['message'] as String?;
    if (type == 'network') {
      if (!isHost) return;
      final id = '${event['id']}';
      final transport = event['transport'] as String?;
      final previousId = _networkId;
      final previousType = networkType;
      _networkId = id;
      networkType = transport;
      if (previousId != null && previousId != id) {
        networkChanges++;
        _logEvent('Đổi mạng internet: ${_networkName(previousType)} → ${_networkName(transport)} '
            '– chuyển nhận dạng và dịch sang mạng mới');
        pipeline?.networkChanged();
      }
      notifyListeners();
      return;
    }
    if (type == 'internet') {
      if (!isHost) return;
      final ok = st == 'available';
      _logEvent(ok ? 'Có internet' : 'Mất internet');
      if (!ok && staApConcurrency == false) {
        localStatus['sta_ap'] = 'Máy này không chạy được Wi-Fi và điểm phát cùng lúc: nếu máy chủ lấy internet qua '
            'Wi-Fi thì bật điểm phát sẽ mất internet. Hãy dùng dữ liệu di động (4G/5G) trên máy chủ.';
      } else if (ok) {
        localStatus.remove('sta_ap');
      }
      pipeline?.setInternet(ok);
      notifyListeners();
      return;
    }
    if (type == 'hotspot') {
      // Chỉ phản ứng khi điểm phát đang chạy bị tắt; lỗi lúc bật đã được báo qua kết quả của lệnh bật
      if (isHost && st == 'stopped' && !_stopped && !_restartingHotspot && pairing != null) {
        _logEvent('Android tắt điểm phát Wi-Fi (${msg ?? st})');
        _setState('hotspot_stopped', 'Điểm phát Wi-Fi bị tắt – đang bật lại…');
        Future<void>.delayed(const Duration(seconds: 1), _restartHotspot);
      }
      return;
    }
    if (type == 'wifi_scan') {
      _noteWifiScan(event);
      return;
    }
    if (type == 'host_join') {
      if (!isHost && !_stopped) _onHostJoin(st);
      return;
    }
    if (type != 'wifi' || isHost) return;
    final guest = _guest;
    if (st != 'available' || state != 'connected') _logEvent('Wi-Fi máy khách: $st${msg == null ? '' : ' ($msg)'}');
    if (st == 'available') {
      if (!_wifiReady) {
        _logEvent('Đã vào Wi-Fi${tetherMode ? '' : ' của máy chủ'} (cổng mạng ${event['gateway'] ?? '?'})');
        _wifiReadySinceMs = _nowMs();
        _wifiSearching = false;
      }
      _wifiReady = true;
      _rejoinTimer?.cancel();
      _rejoinAttempts = 0;
      final gateway = event['gateway'] as String?;
      if (gateway != null && gateway != _gateway) {
        if (_gateway != null && !connected) {
          // Chuyển thẳng từ Wi-Fi này sang Wi-Fi khác: tính giờ lại, bỏ lần nối dở qua mạng cũ, thử địa chỉ mới ngay
          _wifiReadySinceMs = _nowMs();
          guest?.networkReady = false;
        }
        _gateway = gateway;
      }
      if (gateway != null && _joinFresh) {
        _joinFresh = false;
        _joinedGateway = gateway;
      }
      guest?.addCandidate(event['gateway'] as String?, preferred: true);
      guest?.networkReady = true;
      if (!hostJoinBusy && (state == 'joining_wifi' || state == 'wifi_lost' || state == 'wifi_unavailable')) {
        _setState('connecting', 'Đã vào Wi-Fi, đang nối tới máy chủ…');
      }
    } else if (st == 'lost') {
      if (_wifiReady) _logWifiTrail();
      _wifiReady = false;
      _wifiSearching = false;
      _gateway = null;
      guest?.networkReady = false;
      // Kết nối TCP cũ đi qua mạng vừa mất: đóng ngay, không chờ hết hạn "kẹt"
      guest?.reconnectNow();
      _wifiReadySinceMs = null;
      if (tetherMode) {
        // Mạng đã lưu như Wi-Fi thường: Android tự nối lại khi ở gần, trừ khi nó nhảy sang Wi-Fi khác có internet
        // (xem [_tetherHealth]). Đang chờ Android chuyển mạng thì giữ lời nhắc "bấm Kết nối".
        if (!hostJoinBusy) {
          _setState('wifi_lost', 'Mất Wi-Fi "${pairing?.ssid}" – đang chờ vào lại. Chờ lâu thì bấm "Nối lại", không cần quét mã.');
        }
      } else if (_wasConnected) {
        // Thường do Samsung tự chuyển về Wi-Fi có internet: xin vào lại ngay, không chờ
        _scheduleRejoin();
      } else {
        _setState('wifi_lost', 'Mất Wi-Fi của máy chủ – đang chờ vào lại…');
      }
    } else if (st == 'unavailable') {
      if (_wasConnected) {
        // Đã từng nối được: tự xin vào lại trong 1 phút trước khi bắt quét lại mã
        _scheduleRejoin();
      } else {
        _setState('wifi_unavailable', msg ?? 'Chưa vào được Wi-Fi của máy chủ.');
      }
    } else if (st == 'wifi_off') {
      message = msg;
      notifyListeners();
    }
  }

  Future<void> _updateRecovery({bool clear = false}) async {
    if (isHost || (!clear && (_stopped || pairing == null))) return;
    try {
      if (clear) {
        await GuestRecovery.clear();
      } else {
        await GuestRecovery.remember(pairing!);
      }
    } catch (_) {
      _logEvent('Không cập nhật được thông tin nối lại trong kho bảo mật');
    }
  }

  void _onLinkState(String linkState) {
    if (_stopped) return;
    _dropAudioOut();
    if (linkState == 'connected') unawaited(_updateRecovery());
    _logEvent('Kết nối với máy kia: ${linkState == 'connected' ? 'đã nối' : 'mất – đang chờ nối lại'}');
    if (linkState == 'connected') {
      if (_wasConnected) reconnects++;
      _wasConnected = true;
      rttMs = null;
      lastReceivedMs = _nowMs();
      _lastPacketTick = _heartbeatClock.elapsedMilliseconds;
      _probeSent = false;
      peerAddress = isHost ? null : _guest?.connectedHost;
      if (!isHost) {
        _lastHostIp = _guest?.connectedHost;
        if (hostJoinBusy) unawaited(_safe(NativeBridge.wifiCancelJoinHost));
        _resetHostJoin();
      }
      receivedAudio.reset();
      if (isHost) _guestKbps = _wantedGuestKbps ?? _guestKbps;
      _send(Packet.hello(isHost ? 'host' : 'guest', _nowMs(), extra: {
        if (isHost) 'kbps': _guestKbps,
        if (!isHost) 'stream': _audioStream,
        if (isHost && _guestAudio.stream != null) ...{'stream': _guestAudio.stream, 'last': _guestAudio.last},
      }));
      if (!isHost) {
        _seqAtConnect = _audioSeq;
        _resumeTimer?.cancel();
        _resumeTimer = Timer(resumeWait, () => _resumeAudio(null));
      }
      if (isHost) {
        // Máy khách vừa nối (lại): gửi lại phụ đề gần đây và cảnh báo
        final items = pipeline?.captions.items ?? const <Caption>[];
        for (final c in items.length > 30 ? items.sublist(items.length - 30) : items) {
          _send(jsonPacket(PacketType.caption, _nowMs(), _captionJson(c)));
        }
        _sendPauseState();
        // Thông báo đang có hiệu lực (mất internet, đang tự nghỉ…)
        for (final e in (pipeline?.guestNotices ?? const <String, String>{}).entries) {
          _send(jsonPacket(PacketType.notice, _nowMs(), _guestNotice(e.key, e.value)));
        }
      } else {
        _send(jsonPacket(PacketType.control, _nowMs(), {'ptt': pushToTalk, 'pressed': false}));
      }
      _setState('connected');
      _sendMicWait();
      if (_speech.busy) _sendListening(true);
      if (health.lowBattery) _sendHealth();
    } else if (state == 'connected') {
      _linkLostAtMs = _nowMs();
      if (!isHost && _nowMs() - _trailLoggedMs > 30000) _logWifiTrail();
      unawaited(_logLinkLossContext());
      peerListening = false;
      _setState(isHost ? 'waiting' : 'connecting', 'Mất kết nối – đang nối lại…');
    }
  }

  void _onMic(Uint8List pcm) {
    if (_stopped) return;
    final open = _micOpen();
    _micStats.add(pcmLevel(pcm), pcm: pcm, held: !open);
    // Chưa có tai nghe: gửi im lặng thay cho tiếng thu được, để luồng âm thanh vẫn liền
    if (!open) pcm = Uint8List(pcm.length);
    micLevel = pcmLevel(pcm);
    myBandwidth.add(pcm, micLevel);
    _myRecent.add(pcm);
    try {
      pipeline?.addHostAudio(pcm);
    } catch (e) {
      _logEvent('Lỗi gửi âm thanh cho nhận dạng: $e');
    }
    if (!isHost) {
      if (sendMic && !paused) {
        // Đánh số và giữ lại cả lúc đang mất kết nối; nối lại thì gửi tiếp từ chỗ máy chủ đã nhận
        final a = SentAudio(_audioSeq++, _nowMs(), pcm, pushToTalk ? pressed : null);
        _resendBuffer.add(a);
        if (connected && _resumeTimer == null) _sendAudio(a);
      }
    } else if (sendMic && connected) {
      if (_send(Packet(PacketType.audio, _audioSeq, _nowMs(), pcm))) {
        _audioSeq++;
        sentAudio++;
      }
    }
    _notifySoon();
  }

  void _sendAudio(SentAudio a) {
    if (_micKbps == 0 && _audioOutWaiting == 0) {
      if (_send(Packet(PacketType.audio, a.seq, a.timeMs, a.pcm))) sentAudio++;
      return;
    }
    _queueAudioOut((fresh) async {
      final packets = await _micOpus?.encode(a.pcm).timeout(const Duration(seconds: 2), onTimeout: () => null);
      if (!fresh()) return;
      if (packets == null && _micOpus != null) {
        _logEvent('Bộ mã hóa Opus báo lỗi – gửi âm thanh không nén');
        _micOpus?.close();
        _micOpus = null;
      }
      final p = packets == null
          ? Packet(PacketType.audio, a.seq, a.timeMs, a.pcm)
          : Packet(PacketType.audioOpus, a.seq, a.timeMs, OpusChunk(packets, pcmLevel(a.pcm)).encode());
      if (_send(p)) sentAudio++;
    });
  }

  // ---------------- máy khách tự nén âm thanh (5.40)
  /// Máy khách: đang nén ở mức này (kbps) theo lời máy chủ; 0 = gửi âm thanh gốc.
  int _micKbps = 0;
  OpusEncoder? _micOpus;

  /// Máy chủ: mức đã xin máy khách.
  int _guestKbps = 0;

  /// Bộ mã hóa chạy bất đồng bộ: âm thanh và lệnh "giữ để nói" đi qua một hàng đợi để giữ đúng thứ tự. Kết nối đổi thì bỏ
  /// phần còn chờ – bộ đệm gửi bù vẫn giữ âm thanh gốc và sẽ gửi lại đúng từ gói máy chủ thiếu.
  Future<void> _audioOut = Future<void>.value();
  int _audioOutWaiting = 0;
  int _audioOutEpoch = 0;

  void _dropAudioOut() => _audioOutEpoch++;

  void _queueAudioOut(Future<void> Function(bool Function() fresh) step) {
    final epoch = _audioOutEpoch;
    bool fresh() => epoch == _audioOutEpoch && !_stopped;
    _audioOutWaiting++;
    _audioOut = _audioOut.then((_) => fresh() ? step(fresh) : null).catchError((Object _) {}).whenComplete(() {
      _audioOutWaiting--;
    });
  }

  void _sendInOrder(Packet p) {
    if (_audioOutWaiting == 0) {
      _send(p);
    } else {
      _queueAudioOut((_) async => _send(p));
    }
  }

  /// Máy khách: làm theo cách gửi máy chủ xin.
  void _setMicCodec(Object? kbps) {
    final want = kbps is int && kbps > 0 && SonioxStream.opusFactory != null ? kbps.clamp(16, 128) : 0;
    if (want == _micKbps) return;
    _micKbps = want;
    // Không bỏ được bước này kể cả khi kết nối đổi, nên tự nối vào hàng đợi (không qua [_queueAudioOut])
    _audioOutWaiting++;
    _audioOut = _audioOut.then((_) async {
      _micOpus?.close();
      _micOpus = null;
      if (want == 0 || _stopped || want != _micKbps) return;
      final opening = Future<OpusEncoder?>.value(SonioxStream.opusFactory!(want * 1000));
      final enc = await opening.timeout(const Duration(seconds: 3), onTimeout: () {
        unawaited(opening.then((e) => e?.close(), onError: (Object _) {})); // mở được muộn thì đóng, không để sót
        return null;
      });
      if (_stopped) {
        enc?.close();
        return;
      }
      _micOpus = enc;
      _logEvent(enc == null ? 'Máy không nén được Opus – gửi âm thanh không nén' : 'Tự nén âm thanh gửi máy chủ: Opus $want kbps');
    }).catchError((Object e) {
      _logEvent('Không mở được bộ mã hóa Opus: $e');
    }).whenComplete(() {
      _audioOutWaiting--;
    });
  }

  /// Máy chủ: đang nghe trực tiếp tiếng máy khách ([playIncoming]) thì cần âm thanh gốc.
  int? get _wantedGuestKbps => playIncoming ? 0 : pipeline?.guestOpusKbps;

  void _syncGuestCodec() {
    final want = _wantedGuestKbps;
    if (want == null || want == _guestKbps) return;
    _guestKbps = want;
    _send(jsonPacket(PacketType.control, _nowMs(), {'codec': want == 0 ? 'pcm' : 'opus', 'kbps': want}));
  }

  double? _bandSent;

  /// Máy khách: máy chủ không còn âm thanh gốc để đo chất lượng micro → gửi số đo của máy này.
  void _sendMicBand() {
    final r = myBandwidth.ratio;
    if (_micKbps == 0 || r == null || r == _bandSent) return;
    if (_send(jsonPacket(PacketType.control, _nowMs(), {'mic_band': r}))) _bandSent = r;
  }

  /// Máy khách vừa nối (lại): gửi phần âm thanh máy chủ chưa nhận rồi gửi trực tiếp như thường.
  /// [lastReceived]: gói cuối máy chủ đã nhận của luồng này; null = máy chủ không biết (lần nối đầu, máy chủ bản cũ
  /// hoặc vừa mở lại app) → chỉ gửi từ lúc vừa nối.
  void _resumeAudio(int? lastReceived) {
    if (_resumeTimer == null) return;
    _resumeTimer?.cancel();
    _resumeTimer = null;
    if (_stopped || !connected) return;
    final from = lastReceived == null ? _seqAtConnect : lastReceived + 1;
    final kept = _resendBuffer.from(from, _nowMs());
    final missed = lastReceived == null ? 0 : _seqAtConnect - from;
    final items = dropUnpressed(kept);
    if (missed > 0) {
      final ms = [for (final a in items) if (a.seq < _seqAtConnect) a.ms].fold(0, (a, b) => a + b);
      final gone = (kept.isEmpty ? _seqAtConnect : kept.first.seq) - from;
      if (ms > 0) {
        final until = items.lastWhere((a) => a.seq < _seqAtConnect).seq;
        _send(jsonPacket(PacketType.control, _nowMs(), {'resend': until, 'ms': ms}));
        resentAudioMs += ms;
      }
      _logEvent('Gửi bù ${(ms / 1000).toStringAsFixed(1)} giây âm thanh thu lúc mất kết nối'
          '${gone > 0 ? ' (mất hẳn ${(gone / 10).toStringAsFixed(1)} giây đầu)' : ''}');
    }
    // Máy chủ đang ở trạng thái "chưa bấm nút" (gửi lúc vừa nối); bật / tắt lại đúng như lúc thu
    var ptt = pushToTalk;
    var down = false;
    void mode(bool p, bool d) {
      if (p == ptt && d == down) return;
      _sendInOrder(jsonPacket(PacketType.control, _nowMs(), {'ptt': p, 'pressed': d}));
      ptt = p;
      down = d;
    }

    for (final a in items) {
      mode(a.pressed != null, a.pressed ?? false);
      _sendAudio(a);
    }
    mode(pushToTalk, pressed);
  }

  /// Gộp các lần cập nhật giao diện dồn dập (10 gói micro + 10 gói của máy kia mỗi giây) thành tối đa
  /// ~6 lần/giây: đỡ nóng máy, đỡ giật khi danh sách phụ đề dài.
  Timer? _notifyTimer;

  void _notifySoon() {
    if (!_onScreen || (_notifyTimer?.isActive ?? false)) return; // màn hình tắt: không ai nhìn
    _notifyTimer = Timer(const Duration(milliseconds: 160), notifyListeners);
  }

  void _onPacket(Packet packet) {
    lastReceivedMs = _nowMs();
    _lastPacketTick = _heartbeatClock.elapsedMilliseconds;
    _probeSent = false;
    try {
      _handlePacket(packet);
    } catch (e) {
      // Gói hỏng / lạ không được làm hỏng cả phiên
      _logEvent('Bỏ qua gói ${packet.type.name} lỗi: $e');
    }
    if (packet.type == PacketType.audio || packet.type == PacketType.audioOpus || packet.type == PacketType.ping || packet.type == PacketType.pong) {
      _notifySoon();
    } else {
      notifyListeners();
    }
  }

  void _handlePacket(Packet packet) {
    switch (packet.type) {
      case PacketType.audio || PacketType.audioOpus:
        final opus = packet.type == PacketType.audioOpus ? OpusChunk.decode(packet.body) : null;
        if (packet.type == PacketType.audioOpus && (!isHost || opus == null)) return;
        final resent = isHost && _guestAudio.isResent(packet.seq);
        if (isHost && !_guestAudio.accept(packet.seq)) return;
        if (!resent) receivedAudio.add(packet.seq);
        incomingLevel = opus?.level ?? pcmLevel(packet.body);
        if (isHost) _guestStats.add(incomingLevel, pcm: opus == null ? packet.body : null);
        if (isHost) {
          // Âm thanh gửi bù cũ sẵn vài giây: không tính vào độ trễ đường truyền
          if (!resent) _noteGuestAudioArrival(packet.timeMs);
          if (opus != null) {
            pipeline?.addGuestOpus(opus);
            _guestRecentOpus.add(opus);
            if (_guestRecentOpus.length > clipSeconds * 10) _guestRecentOpus.removeAt(0);
            return;
          }
          _guestRecentOpus.clear();
          pipeline?.addGuestAudio(packet.body);
          guestBandwidth.add(packet.body, incomingLevel);
          _guestRecent.add(packet.body);
        }
        if (playIncoming) unawaited(NativeBridge.audioPlay(packet.body).catchError((Object _) {}));
      case PacketType.caption:
        final capJson = packetJson(packet);
        if (!isHost && capJson != null) {
          final caption = Caption.fromJson(capJson);
          _guestCaptions.upsert(caption);
          final ownAge = (capJson['speech_age_ms'] as num?)?.toInt();
          if (ownAge != null) _noteOwnSentence(caption, _nowMs() - ownAge);
          _maybeSpeak(caption, (capJson['age_ms'] as num?)?.toInt() ?? 0,
              speechAgeMs: (capJson['speech_age_ms'] as num?)?.toInt());
        }
      case PacketType.live:
        final liveJson = packetJson(packet);
        if (!isHost && liveJson != null) _guestLive['${liveJson['speaker']}'] = '${liveJson['text'] ?? ''}';
      case PacketType.control:
        final ctlJson = packetJson(packet);
        if (ctlJson != null && ctlJson['bye'] == true) {
          if (!_stopped) {
            _logEvent('Máy kia đã bấm Kết thúc → kết thúc phiên trên máy này');
            endedByPeer = true;
            notifyListeners();
            unawaited(stop());
          }
          return;
        }
        if (ctlJson != null && ctlJson['resend'] is int) {
          if (!isHost || _guestAudio.stream == null) return;
          final ms = (ctlJson['ms'] is int ? ctlJson['ms'] as int : 0).clamp(0, 30000);
          _guestAudio.resentUntil = ctlJson['resend'] as int;
          resentAudioMs += ms;
          pipeline?.expectGuestCatchUp(ms);
          _logEvent('Máy khách gửi bù ${(ms / 1000).toStringAsFixed(1)} giây âm thanh thu lúc mất kết nối');
          return;
        }
        if (ctlJson != null && ctlJson['codec'] is String) {
          if (!isHost) _setMicCodec(ctlJson['codec'] == 'opus' ? ctlJson['kbps'] : 0);
          return;
        }
        if (ctlJson != null && ctlJson['mic_band'] is num) {
          guestBandwidth.reported = (ctlJson['mic_band'] as num).toDouble();
          return;
        }
        if (ctlJson != null && ctlJson['listening'] is bool) {
          peerListening = ctlJson['listening'] as bool;
          if (ctlJson['tts'] == 'listening') return;
        }
        if (ctlJson != null && ctlJson['tts'] is String) {
          if (isHost && ctlJson['tts'] == 'start' && ctlJson['id'] is String) _noteReadStart(ctlJson['id'] as String);
          if (isHost) pipeline?.notePlayback('guest', playing: ctlJson['tts'] == 'start', captionId: ctlJson['id'] is String ? ctlJson['id'] as String : null);
          return;
        }
        if (!isHost && ctlJson != null && ctlJson['paused'] is bool) {
          unawaited(_onPeerPaused(ctlJson['paused'] as bool));
          return;
        }
        final pipe = pipeline;
        if (isHost && ctlJson != null && pipe != null) {
          final ptt = ctlJson['ptt'] == true;
          if (pipe.streamOf('guest')?.pushToTalk != ptt) pipe.setPushToTalk('guest', ptt);
          if (ctlJson['pressed'] == true) {
            pipe.press('guest');
          } else {
            pipe.release('guest');
          }
        }
      case PacketType.notice:
        final noticeJson = packetJson(packet);
        final key = '${noticeJson?['key'] ?? 'general'}';
        final text = noticeJson?['vi'] ?? noticeJson?['text'];
        if (text is String && text.isNotEmpty) {
          if (key == 'peer_mic' && notices[key] == null) _logEvent('Máy kia đang chờ tai nghe – giọng bên đó chưa được dịch');
          notices[key] = text;
        } else {
          notices.remove(key);
        }
      case PacketType.ping:
        _send(Packet(PacketType.pong, packet.seq, packet.timeMs, Uint8List(0)));
      case PacketType.pong:
        pongsReceived++;
        rttMs = _nowMs() - packet.timeMs;
      case PacketType.hello:
        receivedAudio.reset();
        Map<String, dynamic> info = const {};
        try {
          info = jsonDecode(utf8.decode(packet.body)) as Map<String, dynamic>;
          peerRole = info['role'] as String?;
        } catch (_) {
          peerRole = null;
        }
        final stream = info['stream'];
        final last = info['last'];
        if (isHost) {
          _guestAudio.open(stream is String ? stream : null);
        } else {
          _setMicCodec(info['kbps']);
          _resumeAudio(stream == _audioStream && last is int ? last : null);
        }
      case PacketType.auth:
      case PacketType.authOk:
      case PacketType.authProof:
        break; // đã xử lý ở tầng TCP
    }
  }

  final _heartbeatClock = Stopwatch()..start();
  int? _previousTick;
  bool _probeSent = false;
  int? _lastPacketTick;

  void _pingPeer() {
    _send(Packet(PacketType.ping, _pingSeq++, _nowMs(), Uint8List(0)));
    pingsSent++;
  }

  void _tick() {
    final tick = _heartbeatClock.elapsedMilliseconds;
    final drift = tick - (_previousTick ?? tick) - 1000;
    _previousTick = tick;
    if (_stopped) return;
    if (_onScreen && drift > 2000) _logEvent('App bị đứng khoảng ${(drift / 1000).toStringAsFixed(1)} giây');
    if (errorAlertEnabled) errorAlerter.update(currentProblems(), _nowMs());
    if (++_healthTick % healthEverySeconds == 1 % healthEverySeconds) unawaited(_checkHealth());
    if (_serviceWanted && _healthTick % 10 == 5) unawaited(_checkService());
    if (isHost) _latencyTick();
    if (_healthTick % 60 == 0) _logMicStats();
    if (tetherMode) _tetherHealth();
    if (_healthTick % wifiSampleSeconds == 0) unawaited(_sampleWifi());
    // Micro chưa mở được → thử lại (3 giây, 5 lần đầu; sau đó 10 giây), kể cả khi chưa nối với máy kia.
    // Phần Kotlin đang tự thử thì thôi (tránh hai bên cùng đổi chế độ âm thanh).
    if (_audioFailed && !paused && !_nativeRetrying && ++_audioRetryTick % (_audioRetries < 5 ? 3 : 10) == 0) {
      _audioRetries++;
      unawaited(_startAudio());
    }
    if (!connected) return;
    if (!isHost && _healthTick % 300 == 0) unawaited(_updateRecovery());
    if (isHost) {
      _syncGuestCodec();
    } else if (_healthTick % 30 == 0) {
      _sendMicBand();
    }
    _pingPeer();
    final last = _lastPacketTick;
    // Đang tạm dừng: chỉ còn vài gói ping nhỏ, Wi-Fi của máy tắt màn hình "ngủ" sâu hơn và hay trễ vài giây
    // (máy thật 29/11: 30 lần ngắt / 40 phút tạm dừng, lần nào cũng tự nối lại ngay). Không ai đang nói nên chờ
    // lâu hơn rồi mới ngắt – đỡ ngắt/nối vô ích và đỡ bíp.
    final stallMs = paused ? pausedStallTimeoutMs : stallTimeoutMs;
    if (last != null && tick - last > stallMs) {
      // Không nhận được gì từ máy kia: đóng kết nối, máy khách sẽ tự nối lại
      // The ping above gives buffered packets one turn after Android resumes.
      if (drift > 1000 && !_probeSent) {
        _probeSent = true;
        _logEvent('Timer trễ ${drift}ms, chờ phản hồi ping thêm một nhịp');
        return;
      }
      stallResets++;
      _logEvent('Không nhận được dữ liệu ${stallMs ~/ 1000} giây${paused ? ' (đang tạm dừng)' : ''} → ngắt và nối lại');
      _lastPacketTick = null;
      lastReceivedMs = null;
      if (isHost) {
        _host?.dropConnection();
      } else {
        _guest?.reconnectNow();
      }
    }
    notifyListeners();
  }

  /// Ghi tình trạng Wi-Fi / màn hình lúc vừa mất kết nối (để biết rớt vì đâu: sóng yếu, tắt màn hình, máy chủ
  /// còn bật Wi-Fi riêng…). Hai máy cùng ghi → so nhật ký hai máy.
  Future<void> _logLinkLossContext() async {
    final m = await _safe(NativeBridge.wifiInfo);
    if (m == null || _stopped) return;
    final parts = <String>[
      m['screen_on'] == false ? 'màn hình tắt' : 'màn hình sáng',
      if (m['doze'] == true) 'máy đang ngủ sâu (Doze)',
    ];
    if (isHost) {
      if (m['sta_enabled'] == true) {
        parts.add('Wi-Fi của máy chủ đang BẬT (ngoài điểm phát)'
            '${m['rssi'] != null ? ', nối mạng ${m['freq']} MHz ${m['rssi']} dBm' : ', chưa nối mạng nào – máy có thể đang dò Wi-Fi'}');
      } else {
        parts.add('Wi-Fi của máy chủ tắt');
      }
    } else if (m['rssi'] != null) {
      parts.add('Wi-Fi ${m['rssi']} dBm · ${m['freq']} MHz · ${m['link_mbps']} Mbps');
    }
    _logEvent('Lúc mất kết nối: ${parts.join(' · ')}');
  }

  // ---------------- theo dõi Wi-Fi (bản 5.28)

  /// Đo sóng Wi-Fi mỗi chừng này giây (máy khách: sóng tới điểm phát; máy chủ: Wi-Fi riêng có bật không).
  static int wifiSampleSeconds = 5;
  final WifiTrail _wifiTrail = WifiTrail();
  bool _samplingWifi = false;
  bool _wifiSearching = false;
  int _trailLoggedMs = 0;
  String? _hostWifiText;
  String? _scanKind;
  int _scanLoggedMs = 0;

  Future<void> _sampleWifi() async {
    if (_samplingWifi) return;
    _samplingWifi = true;
    try {
      final m = await _safe(NativeBridge.wifiInfo);
      if (m == null || _stopped) return;
      if (isHost) {
        _noteHostWifi(m);
        return;
      }
      final s = WifiSample.fromInfo(m, _nowMs());
      if (s == null) return;
      final before = _wifiTrail.add(s);
      if (before != null) _logEvent('Wi-Fi máy khách đổi kênh: $before → ${s.freq} MHz');
    } finally {
      _samplingWifi = false;
    }
  }

  void _logWifiTrail() {
    final text = _wifiTrail.summary(_nowMs());
    if (text == null) return;
    _trailLoggedMs = _nowMs();
    _logEvent('Sóng Wi-Fi trước khi mất: $text');
  }

  /// Wi-Fi riêng của máy chủ (khác điểm phát). Máy thật 29/11: 4/9 lần máy khách rớt là lúc nó đang bật, có lần rớt
  /// đúng giây máy chủ vào Wi-Fi khác – máy thường chỉ có một bộ thu phát nên điểm phát phải đổi kênh theo.
  void _noteHostWifi(Map<Object?, Object?> m) {
    final on = m['sta_enabled'] == true;
    final text = !on ? 'tắt' : (m['freq'] == null ? 'BẬT, chưa nối mạng nào' : 'BẬT, nối mạng ${m['freq']} MHz');
    if (text != _hostWifiText) {
      _hostWifiText = text;
      _logEvent('Wi-Fi riêng của máy chủ: $text');
      if (tetherMode && state == 'tether_off') _setTetherOff(on);
    }
    if (on && tetherMode) {
      if (localStatus.containsKey('host_wifi')) return;
      localStatus['host_wifi'] = 'Wi-Fi của máy này đang bật: điểm phát có thể đổi kênh làm máy khách rớt mạng. '
          'Đang có 4G/5G thì nên tắt Wi-Fi (vẫn giữ Điểm phát di động).';
      notifyListeners();
    } else if (localStatus.remove('host_wifi') != null) {
      notifyListeners();
    }
  }

  void _noteWifiScan(Map<Object?, Object?> event) {
    if (isHost || connected || _stopped) return;
    final r = describeWifiScan(event, pairing?.ssid ?? '');
    final now = _nowMs();
    if (r.kind == _scanKind && now - _scanLoggedMs < 60000) return;
    _scanKind = r.kind;
    _scanLoggedMs = now;
    _logEvent(r.text);
  }

  void _stopWifiSearch() {
    _scanKind = null;
    if (!_wifiSearching) return;
    _wifiSearching = false;
    unawaited(_safe(() => NativeBridge.wifiSearch(false), 'thôi dò điểm phát'));
  }

  void _tetherHealth() {
    if (isHost) {
      if (++_tetherTick % 2 == 0) unawaited(_checkTether());
      return;
    }
    if (connected) {
      _stopWifiSearch();
      if (wifiSettingsHint) {
        wifiSettingsHint = false;
        notifyListeners();
      }
      return;
    }
    final now = _nowMs();
    final ready = _wifiReadySinceMs;
    final lost = _linkLostAtMs;
    final since = ready == null ? null : (lost != null && lost > ready ? lost : ready);
    final ssid = pairing?.ssid ?? '';
    if (hostJoinBusy) {
      if (now - _hostJoinStartMs > 60000) _onHostJoin('unavailable'); // Android không báo lại
      return;
    }
    if (since != null && _onHostWifi) {
      // Đúng điểm phát, không nối được máy chủ (máy đứng, Wi-Fi kẹt): 8 giây, rồi 16, 24… gắn lại một lần
      if (now - max(since, _reattachMs) > wrongWifiMs * min(_reattaches + 1, 3)) {
        // Gắn lại rồi vẫn không được (24/12: máy chủ đổi chế độ tối, điểm phát kẹt): rời mạng rồi vào lại, như khi
        // người dùng bấm "Nối lại" lần hai. Vài lần thôi: app máy chủ đã đóng thì vào lại mấy cũng vậy.
        if (_silentJoin && _reattaches.isOdd && _autoJoins < maxAutoJoins) {
          _reattaches++;
          _reattachMs = now;
          unawaited(_requestHostWifi(auto: true));
        } else {
          unawaited(_reattachWifi());
        }
      }
    } else if (_silentJoin) {
      _searchHostWifi(now, since);
      return;
    } else if (since != null &&
        now - since > wrongWifiMs &&
        // Chạy nền mà Android có thể phải hỏi: chỉ một lần cho mỗi lần mất kết nối
        (_onScreen || _autoJoins == 0) &&
        !_savingWifi &&
        !_hostJoinDeclined &&
        _autoJoins < maxAutoJoins &&
        now - _hostJoinEndMs > autoJoinGapMs) {
      // Android nhảy sang Wi-Fi khác và ở lì đó dù điểm phát đã bật lại
      unawaited(_requestHostWifi(auto: true));
      return;
    }
    if (since != null && now - since > 12000 && !_wifiSearching) {
      _wifiSearching = true;
      unawaited(_safe(() => NativeBridge.wifiSearch(true), 'dò lại điểm phát'));
    }
    if (since != null && now - since > 12000 && !wifiSettingsHint) {
      // Có Wi-Fi mà mãi không thấy máy chủ: nhiều khả năng đang nối nhầm mạng khác (Wi-Fi nhà, quán…)
      wifiSettingsHint = true;
      if (_onHostWifi) {
        _logEvent('Đúng Wi-Fi của máy chủ nhưng máy chủ không trả lời');
        _setState(state, 'Đã vào Wi-Fi của máy chủ nhưng máy chủ chưa trả lời. Xem app trên máy chủ có đang mở không, '
            'rồi bấm "Nối lại".');
        return;
      }
      _logEvent('Có Wi-Fi nhưng không thấy máy chủ – có thể đang nối nhầm mạng');
      _setState(state, 'Đã nối Wi-Fi nhưng không thấy máy chủ – có thể đang nối nhầm mạng. '
          'Bấm "Nối lại" để chuyển sang "$ssid". Máy chủ phải đang bật Điểm phát di động.');
    } else if (since == null && now - max(_guestStartMs, lost ?? 0) > 20000 && !wifiSettingsHint) {
      wifiSettingsHint = true;
      _setState(state, 'Chưa vào được Wi-Fi "$ssid". Kiểm tra máy chủ đã bật Điểm phát di động, rồi bấm "Nối lại".');
    }
  }

  /// Android không phải hỏi nữa: cứ xin vào điểm phát của máy chủ tới khi được, app ẩn hay tắt màn hình cũng vậy.
  /// Không có Wi-Fi nào thì cũng xin: tắt màn hình, Android tự dò rất thưa (29/11: 3–7 phút mới vào lại).
  void _searchHostWifi(int now, int? since) {
    final waited = now - (since ?? max(_guestStartMs, _linkLostAtMs ?? 0));
    if (waited > 30000 && !wifiSettingsHint) {
      wifiSettingsHint = true;
      notifyListeners();
    }
    if (_savingWifi || _hostJoinDeclined) return;
    if (waited < (since == null ? wrongWifiMs : silentWaitMs)) return;
    final gap = _autoJoins == 0 ? 0 : (_autoJoins < silentFastTries ? silentGapMs : silentSlowGapMs);
    if (now - _hostJoinEndMs < gap) return;
    unawaited(_requestHostWifi(auto: true));
  }

  Future<void> _refreshRoute() async {
    if (_stopped) return;
    try {
      final previous = route;
      _setRoute(await NativeBridge.audioRoute());
      if (previous.output != route.output || previous.input != route.input) {
        _logEvent('Âm thanh: thu ${route.input ?? '?'} • phát ${route.output ?? '?'}');
        final out = route.output ?? '';
        if (localStatus.containsKey('headset') && out.startsWith('Tai nghe') && !out.contains('nghe nhạc')) {
          localStatus.remove('headset'); // tai nghe đã nhận lại âm thanh
        }
      }
      if (previous.running && !route.running && !_audioFailed && !_nativeRetrying && !paused && !_pausing) {
        // Micro tắt mà không phải do người dùng (lỗi phía Android) → để _tick mở lại
        _logEvent('Micro đang tắt – sẽ thử mở lại');
        _audioFailed = true;
      }
      notifyListeners();
    } catch (_) {}
  }

  bool _send(Packet packet) {
    if (isHost) return _host?.send(packet) ?? false;
    return _guest?.send(packet) ?? false;
  }

  /// Số giây kể từ gói cuối cùng nhận được (null nếu chưa nhận gói nào).
  double? get secondsSinceLastReceived {
    final last = lastReceivedMs;
    return last == null ? null : (_nowMs() - last) / 1000;
  }

  int _nowMs() => DateTime.now().millisecondsSinceEpoch;

  @override
  void notifyListeners() {
    if (!_stopped) super.notifyListeners();
  }
}
