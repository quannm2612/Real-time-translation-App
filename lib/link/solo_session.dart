import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:translator_core/translator_core.dart' show Glossary, loadGlossary;

import '../diagnostics/session_logs.dart';
import '../native/native_bridge.dart';
import '../pipeline/caption.dart';
import '../pipeline/host_pipeline.dart';
import '../settings/app_settings.dart';
import '../stt/stt_source.dart';
import '../translation/translation_router.dart';
import '../version.dart';
import 'link_session.dart';
import 'speech_queue.dart';

int _nowMs() => DateTime.now().millisecondsSinceEpoch;

/// Chế độ MỘT MÁY: hai người dùng chung một điện thoại, không tai nghe, nói lần lượt.
///
/// - Mỗi người một nút. Bấm nút nào thì micro của máy được coi là micro của người đó (ngôn ngữ đã biết chắc từ nút,
///   không phải đoán). Phần nhận dạng / dịch dùng lại nguyên [HostPipeline] ở chế độ "Giữ để nói" cho cả hai người.
/// - Bản dịch đọc ra loa ngoài, CHỈ khi không ai đang nói: câu dịch xong giữa lượt được giữ lại tới lúc buông nút
///   (nếu không, tiếng loa lọt ngay vào micro đang mở).
/// - Bấm nói trong lúc đang đọc: dừng đọc ngay. Người kia bấm (trả lời) → bỏ phần chưa đọc; chính người vừa nói bấm
///   tiếp (nói thêm) → phần chưa đọc được đọc lại sau khi nói xong.
/// - Chỉ chạy khi app đang hiện: xuống nền là tắt micro và nhận dạng.
///
/// Kiểu TỰ ĐỘNG ([auto]): không có nút, micro mở suốt, một luồng nhận dạng tự phân biệt tiếng Việt / tiếng Hàn.
/// - Đọc ra loa: chờ mọi người ngừng nói ([quietBeforeSpeech]) mới đọc, và KHÔNG NGHE trong lúc đọc ([reading]) – nếu
///   nghe thì máy dịch lại chính tiếng loa của nó. Đọc xong [listenAfterSpeech] thì nghe tiếp.
/// - Chỉ hiện chữ ([speakEnabled] = false): nghe liên tục, dịch xong câu nào hiện câu đó.
class SoloSession extends ChangeNotifier with WidgetsBindingObserver {
  final AppSettings settings;

  /// Chỉ dùng trong test: thay Soniox / model dịch bằng nguồn giả.
  final SttSource Function(String speaker, String ownLanguage)? sttFactory;
  final TranslationRouter? routerOverride;

  /// Tự động nghe cả hai người (không có nút nói).
  final bool auto;

  SoloSession(this.settings, {this.auto = false, this.speakEnabled = true, this.sttFactory, this.routerOverride});

  static const Duration nativeTimeout = Duration(seconds: 8);

  /// Bấm nói rồi quên tắt: không nghe thấy chữ nào chừng này thì tự kết thúc lượt.
  static Duration silentTurnLimit = const Duration(seconds: 10);

  /// Buông nút, micro còn thu thêm 300 ms (xem SpeakerStream.pttTail) – chờ hết đoạn đó mới đọc ra loa.
  static Duration speakAfterTurn = const Duration(milliseconds: 350);

  /// Câu nói xong quá chừng này mới dịch được (vừa có mạng lại…) thì chỉ hiện chữ, không đọc.
  static const int maxSpeechAgeMs = 30000;

  /// Tự động: không ai nói chừng này mới đọc ra loa; đọc xong chừng này mới nghe lại (hết tiếng vang trong phòng).
  static Duration quietBeforeSpeech = const Duration(milliseconds: 1000);
  static Duration listenAfterSpeech = const Duration(milliseconds: 500);

  /// Tự động: micro thấy tiếng động / còn chữ dở dang mà chừng này không ra thêm chữ nào → là tiếng ồn, cứ đọc.
  static const int noiseLimitMs = 3000;

  HostPipeline? pipeline;

  /// Ai đang nói: 'host' (tiếng Việt) | 'guest' (tiếng Hàn) | null.
  String? active;

  /// Câu đang đọc ra loa.
  String? speakingId;
  bool speakEnabled;

  /// Lượt vừa rồi của người này nghe ra ngôn ngữ của người kia (bấm nhầm nút) – hiện lời nhắc tới lượt sau.
  String? wrongButton;

  String? _audioProblem;
  bool _inCall = false;
  bool _micSilenced = false;

  /// Ngôn ngữ → lý do không đọc được.
  final Map<String, String> _ttsProblems = {};

  bool _stopped = false;
  final List<StreamSubscription<Object?>> _subs = [];
  Timer? _tick;
  Timer? _afterTurn;
  int _lastUseMs = 0;
  int _lastHeardMs = 0;

  List<Caption> get captions => [for (final c in pipeline?.captions.items ?? const <Caption>[]) if (!c.ignored) c];
  String liveOf(String speaker) => pipeline?.live[speaker] ?? '';

  /// Các vấn đề cần báo cho chủ máy, quan trọng nhất trước.
  List<String> get problems {
    final p = pipeline;
    final audio = _audioProblem;
    final weak = p?.status['weak'];
    return [
      if (_inCall) 'Đang có cuộc gọi – tạm dừng dịch.',
      if (audio != null) audio,
      if (_micSilenced) 'Micro đang bị app khác dùng – tắt app đó để dịch tiếp.',
      if (p != null && p.warnings.isNotEmpty) p.warnings.last,
      if (p != null && p.status.containsKey('internet'))
        'Mất internet – chưa nhận dạng và dịch được. Có mạng lại sẽ tự chạy tiếp.',
      if (speakEnabled) ..._ttsProblems.values,
      if (weak != null) weak,
    ];
  }

  // ---------------------------------------------------------------- nhật ký

  final List<String> events = [];
  RandomAccessFile? _eventFile;

  void _logEvent(String text) {
    final line = '${DateTime.now().toIso8601String().substring(11, 19)}  $text';
    events.add(line);
    if (events.length > 200) events.removeAt(0);
    try {
      _eventFile?.writeStringSync('$line\n');
    } catch (_) {}
  }

  void _openEventLog(String dir) {
    try {
      final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
      final f = File('$dir${Platform.pathSeparator}su_kien_mot_may_$stamp.txt').openSync(mode: FileMode.append);
      f.writeStringSync(events.map((e) => '$e\n').join());
      _eventFile = f;
      pruneSessionLogs(dir);
    } catch (_) {}
  }

  Future<T?> _safe<T>(Future<T> Function() call, [String? what, Duration timeout = nativeTimeout]) async {
    try {
      return await call().timeout(timeout);
    } catch (e) {
      if (what != null) _logEvent('Lỗi $what: $e');
      return null;
    }
  }

  // ---------------------------------------------------------------- bắt đầu / kết thúc

  Future<void> start() async {
    // Phiên hai máy vừa kết thúc còn đang tắt micro: chờ xong, nếu không lệnh tắt đó tắt luôn micro của phiên này
    try {
      await LinkSession.pendingStop?.timeout(const Duration(seconds: 8));
    } catch (_) {}
    if (_stopped) return;
    _logEvent('Bắt đầu phiên (một máy, ${auto ? 'tự động' : 'bấm nút'}, ${speakEnabled ? 'đọc ra loa' : 'chỉ hiện chữ'}) '
        '· KoVi Talk $appVersion');
    _subs
      ..add(NativeBridge.micFrames.listen(_onMic, onError: (Object e) => _logEvent('Lỗi kênh micro: $e')))
      ..add(NativeBridge.ttsEvents.listen(_onTtsEvent, onError: (Object e) => _logEvent('Lỗi kênh đọc: $e')))
      ..add(NativeBridge.audioEvents.listen(_onAudioEvent, onError: (Object e) => _logEvent('Lỗi kênh âm thanh: $e')))
      ..add(NativeBridge.wifiEvents.listen(_onNetworkEvent, onError: (Object e) => _logEvent('Lỗi kênh mạng: $e')));
    WidgetsBinding.instance.addObserver(this);
    await _safe(() => NativeBridge.keepScreenOn(settings.keepScreenOn), 'giữ màn hình sáng');
    await _setAudio(true);
    final dir = await _safe(NativeBridge.logDir, 'tìm thư mục nhật ký');
    if (_stopped) return;
    if (dir != null) _openEventLog(dir);
    final glossary = await _loadGlossary();
    await _safe(NativeBridge.internetWatch, 'theo dõi internet');
    if (_stopped) return;
    _lastUseMs = _nowMs();
    final p = HostPipeline(
      settings: settings,
      logDir: dir,
      glossary: glossary,
      sttFactory: sttFactory,
      routerOverride: routerOverride,
      sharedPhone: true,
      autoLanguage: auto,
      onCaption: _onCaption,
      onLive: (speaker, text) {
        if (text.isNotEmpty && (auto || speaker == active)) _lastHeardMs = _nowMs();
      },
      onChanged: notifyListeners,
      onEvent: _logEvent,
      onBadNetwork: () => unawaited(_safe(NativeBridge.reportBadNetwork, 'báo mạng hỏng')),
    );
    pipeline = p;
    p.start();
    if (auto) {
      _autoTimer = Timer.periodic(const Duration(milliseconds: 100), (_) => _autoTick());
      // Bấm Tạm dừng / app xuống nền trong lúc đang khởi động
      if (paused || _background) unawaited(p.pause());
    } else {
      p
        ..setPushToTalk('host', true)
        ..setPushToTalk('guest', true);
    }
    // Người dùng đã bấm nói trong lúc đang khởi động
    if (active != null) p.press(active!);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
    // Thử cả hai giọng ngay từ đầu để báo sớm nếu máy thiếu giọng
    for (final lang in const ['vi', 'ko']) {
      unawaited(_selectVoice(lang));
    }
    notifyListeners();
  }

  Future<Glossary?> _loadGlossary() async {
    try {
      final appDir = await NativeBridge.appDir().timeout(nativeTimeout);
      final path = '$appDir${Platform.pathSeparator}glossary.csv';
      if (!File(path).existsSync()) return null;
      final (g, _) = loadGlossary(path);
      return g.length > 0 ? g : null;
    } catch (e) {
      _logEvent('Không đọc được file từ khóa: $e');
      return null;
    }
  }

  Future<void>? _stopFuture;

  /// Kết thúc. Gọi nhiều lần cũng chỉ chạy một lần; xong thì micro đã tắt hẳn.
  Future<void> stop() => _stopFuture ??= _stopInner();

  Future<void> _stopInner() async {
    _logEvent('Kết thúc phiên');
    _stopped = true;
    active = null;
    _tick?.cancel();
    _afterTurn?.cancel();
    _autoTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    await _stopSpeaking();
    await _setAudio(false);
    // Lần mở micro bị quá giờ vẫn có thể xong muộn ở phía Android: luôn gửi thêm một lệnh tắt (tắt hai lần không sao)
    await _safe(NativeBridge.audioStop, 'tắt micro');
    await _safe(() => NativeBridge.keepScreenOn(false), 'cho màn hình tắt');
    await _safe(NativeBridge.hotspotStop, 'thôi theo dõi internet'); // lệnh này cũng tắt việc theo dõi internet
    for (final s in _subs) {
      try {
        await s.cancel();
      } catch (_) {}
    }
    _subs.clear();
    try {
      await pipeline?.stop().timeout(const Duration(seconds: 6));
    } catch (e) {
      _logEvent('Lỗi khi dừng nhận dạng/dịch: $e');
    }
    final f = _eventFile;
    _eventFile = null;
    try {
      f?.closeSync();
    } catch (_) {}
  }

  // ---------------------------------------------------------------- lượt nói

  void startTurn(String speaker) {
    if (auto || _stopped || _inCall || active == speaker) return;
    final previous = active;
    if (previous != null) pipeline?.release(previous);
    _afterTurn?.cancel();
    _afterTurn = null;
    // Câu chưa đọc của chính người này: để dành, đọc sau khi nói xong. Câu của người kia: đã hiểu / đang trả lời → bỏ.
    final keep = [for (final i in _unread.values) if (_speakerOf(i.id) == speaker) i];
    _unread.clear();
    _held.removeWhere((i) => _speakerOf(i.id) != speaker);
    _held.insertAll(0, keep);
    unawaited(_stopSpeaking(keepHeld: true));
    active = speaker;
    wrongButton = null;
    _lastUseMs = _lastHeardMs = _nowMs();
    final p = pipeline;
    if (p != null) {
      if (p.paused) _wake(p);
      p.press(speaker);
    }
    if (!_audioOn) unawaited(_setAudio(true));
    notifyListeners();
  }

  void endTurn() {
    final speaker = active;
    if (speaker == null) return;
    pipeline?.release(speaker);
    active = null;
    _lastUseMs = _nowMs();
    _afterTurn?.cancel();
    _afterTurn = Timer(speakAfterTurn, () {
      _afterTurn = null;
      final ready = List<SpeechItem>.of(_held);
      _held.clear();
      ready.forEach(_enqueue);
    });
    notifyListeners();
  }

  void _onTick() {
    if (auto) return _autoSecond();
    final now = _nowMs();
    if (active != null && now - _lastHeardMs > silentTurnLimit.inMilliseconds) {
      _logEvent('Không nghe thấy gì ${silentTurnLimit.inSeconds} giây – tự kết thúc lượt');
      endTurn();
      return;
    }
    // Để máy đó không nói gì lâu: đóng Soniox (tính tiền theo thời gian mở) và cho màn hình tắt. Bấm nói là chạy lại.
    final p = pipeline;
    if (p == null || p.paused || active != null || settings.autoSleepMin <= 0) return;
    if (now - _lastUseMs > settings.autoSleepMin * 60000) {
      _logEvent('Không ai nói ${settings.autoSleepMin} phút – tạm đóng nhận dạng');
      unawaited(p.pause());
      unawaited(_safe(() => NativeBridge.keepScreenOn(false), 'cho màn hình tắt'));
    }
  }

  void _wake(HostPipeline p) {
    p.resume();
    unawaited(_safe(() => NativeBridge.keepScreenOn(settings.keepScreenOn), 'giữ màn hình sáng'));
  }

  // ---------------------------------------------------------------- tự động

  /// Người dùng bấm Tạm dừng: tắt micro và nhận dạng tới khi bấm Tiếp tục.
  bool paused = false;

  /// Loa đang (hoặc sắp) đọc bản dịch: micro không nghe.
  bool get reading => _muted;

  /// Lâu không ai nói nên nhận dạng đang nghỉ; nói là tự chạy lại.
  bool get sleeping => pipeline?.sleeping ?? false;

  bool _muted = false;
  bool _background = false;
  bool _wasSleeping = false;
  int _quietSinceMs = 0;
  int _retryTick = 0;
  Timer? _autoTimer;

  void _setMuted(bool on) {
    if (_muted == on) return;
    _muted = on;
    _quietSinceMs = _nowMs();
    pipeline?.setMuted(on);
    notifyListeners();
  }

  void _autoTick() {
    final p = pipeline;
    if (p == null || _stopped || paused || _background || _inCall) return;
    final now = _nowMs();
    if (_muted) {
      if (_unread.isNotEmpty) {
        _quietSinceMs = now;
      } else if (_held.isNotEmpty) {
        _readHeld();
      } else if (now - _quietSinceMs >= listenAfterSpeech.inMilliseconds) {
        _setMuted(false);
      }
      return;
    }
    if (_held.isEmpty) return;
    final quietMs = now - _lastHeardMs;
    if (quietMs < quietBeforeSpeech.inMilliseconds) return;
    final talking = p.live.values.any((t) => t.isNotEmpty) || p.voiceNow;
    if (talking && quietMs < noiseLimitMs) return;
    _setMuted(true);
    _readHeld();
  }

  void _readHeld() {
    final ready = List<SpeechItem>.of(_held);
    _held.clear();
    ready.forEach(_enqueue);
  }

  /// Chạm để dừng đọc: bỏ mọi câu đang chờ đọc (chữ vẫn còn trên màn hình) và nghe tiếp.
  void stopReading() {
    if (!auto || !_muted) return;
    unawaited(_stopSpeaking());
    _quietSinceMs = _nowMs();
    notifyListeners();
  }

  void setPaused(bool on) {
    if (!auto || _stopped || paused == on) return;
    paused = on;
    _logEvent(on ? 'Tạm dừng' : 'Tiếp tục');
    if (on) {
      _suspend();
      unawaited(_safe(() => NativeBridge.keepScreenOn(false), 'cho màn hình tắt'));
    } else {
      _resumeAuto();
    }
    notifyListeners();
  }

  void _suspend() {
    unawaited(_stopSpeaking());
    _setMuted(false);
    unawaited(_setAudio(false));
    unawaited(pipeline?.pause());
  }

  void _resumeAuto() {
    _lastHeardMs = _nowMs();
    unawaited(_setAudio(true));
    final p = pipeline;
    if (p != null && p.paused) _wake(p);
  }

  /// Mỗi giây: thử mở lại micro nếu bị lỗi; lúc nhận dạng đang nghỉ thì cho màn hình tắt.
  void _autoSecond() {
    if (paused || _background || _inCall) return;
    if (!_audioOn && !_wantAudio && ++_retryTick % 3 == 0) unawaited(_setAudio(true));
    if (sleeping == _wasSleeping) return;
    _wasSleeping = sleeping;
    unawaited(_safe(() => NativeBridge.keepScreenOn(!sleeping && settings.keepScreenOn), 'giữ / thôi giữ màn hình sáng'));
  }

  // ---------------------------------------------------------------- micro

  /// Cả hai luồng nhận cùng một âm thanh; luồng nào không được bấm thì tự bỏ (SpeakerStream.addAudio).
  void _onMic(Uint8List pcm) {
    if (auto) {
      if (!paused) pipeline?.addHostAudio(pcm);
      return;
    }
    pipeline
      ?..addHostAudio(pcm)
      ..addGuestAudio(pcm);
  }

  bool _audioOn = false;
  bool _wantAudio = false;
  Future<void>? _audioLoop;

  /// Bật / tắt lần lượt, luôn kết thúc theo lệnh cuối (xuống nền rồi mở lại ngay).
  Future<void> _setAudio(bool on) {
    _wantAudio = on;
    return _audioLoop ??= _runAudio().whenComplete(() => _audioLoop = null);
  }

  Future<void> _runAudio() async {
    while (_wantAudio != _audioOn) {
      if (_wantAudio) {
        try {
          await NativeBridge.audioStart('communication', true).timeout(nativeTimeout);
          _audioOn = true;
          _audioProblem = null;
        } catch (e) {
          _logEvent('Không mở được micro: $e');
          _audioProblem = auto
              ? 'Không mở được micro (app khác đang dùng micro?) – đang thử lại…'
              : 'Không mở được micro (app khác đang dùng?). Bấm nút nói để thử lại.';
          if (_wantAudio) {
            _wantAudio = false;
            endTurn();
            notifyListeners();
            return;
          }
        }
      } else {
        await _safe(NativeBridge.audioStop, 'tắt micro');
        _audioOn = false;
      }
    }
    notifyListeners();
  }

  void _onAudioEvent(String event) {
    _logEvent('Âm thanh: $event');
    if (event == 'phone_call') {
      _inCall = true;
      endTurn();
      if (auto) {
        unawaited(_stopSpeaking());
        _setMuted(false);
      }
    } else if (event == 'resumed') {
      _inCall = false;
    } else if (event == 'mic_silenced') {
      _micSilenced = true;
    } else if (event == 'mic_ok') {
      _micSilenced = false;
    } else if (event.startsWith('audio_failed')) {
      _audioProblem = 'Micro bị lỗi, đang thử mở lại…';
    } else if (event.startsWith('audio_restarted')) {
      _audioProblem = null;
    }
    notifyListeners();
  }

  // ---------------------------------------------------------------- mạng, chạy nền

  String? _networkId;

  void _onNetworkEvent(Map<Object?, Object?> event) {
    if (event['type'] == 'network') {
      final id = '${event['id']}';
      if (_networkId != null && _networkId != id) pipeline?.networkChanged();
      _networkId = id;
    } else if (event['type'] == 'internet') {
      pipeline?.setInternet(event['state'] == 'available');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_stopped) return;
    switch (state) {
      case AppLifecycleState.resumed:
        _background = false;
        if (auto) {
          if (!paused) _resumeAuto();
          return;
        }
        _lastUseMs = _nowMs();
        unawaited(_setAudio(true));
        final p = pipeline;
        if (p != null && p.paused) _wake(p);
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        final already = _background;
        _background = true;
        if (auto) {
          if (already || paused) return;
          _logEvent('App xuống nền – tắt micro và nhận dạng');
          _suspend();
          return;
        }
        if (!_wantAudio) return;
        _logEvent('App xuống nền – tắt micro và nhận dạng');
        endTurn();
        unawaited(_stopSpeaking());
        unawaited(_setAudio(false));
        unawaited(pipeline?.pause());
      case AppLifecycleState.inactive:
        break;
    }
  }

  // ---------------------------------------------------------------- đọc bản dịch ra loa

  final Set<String> _spoken = {};

  /// Câu đã dịch xong trong lúc có người đang nói, chờ hết lượt mới đọc.
  final List<SpeechItem> _held = [];

  /// Câu đã giao cho hàng đọc mà chưa đọc xong.
  final Map<String, SpeechItem> _unread = {};

  late final SpeechQueue _speech = SpeechQueue(
    speak: (item, rate) => unawaited(_speakNow(item, rate)),
    onDrop: (item, reason) {
      _unread.remove(item.id);
      _logEvent('Bỏ đọc một câu: $reason');
      if (reason == 'no_start' || reason == 'no_finish') unawaited(_safe(NativeBridge.ttsStop, 'dừng câu bị treo'));
    },
  );

  String? _speakerOf(String captionId) => pipeline?.captions[captionId]?.speaker;

  void _onCaption(Caption c) {
    if (_stopped) return;
    if (c.ignored) {
      if (!auto && c.ignoreReason == 'other_language') wrongButton = c.speaker;
      return;
    }
    if (c.speaker == active) _lastHeardMs = _nowMs();
    if (!c.isFinal || !speakEnabled || c.translatedText.trim().isEmpty) return;
    if (c.flags.contains('translation_error')) return;
    // Không đọc bản dịch dài bất thường so với câu gốc (giống chế độ hai máy)
    if (c.translatedText.length > c.sourceText.length * 4 + 60) return;
    final now = _nowMs();
    if (now - c.speechEndMs > maxSpeechAgeMs || !_spoken.add(c.id)) return;
    final item = SpeechItem(
      id: c.id,
      // Còn đáng ngờ sau khi dịch lại: chỉ đọc câu báo xem màn hình (5.33)
      text: c.spokenText,
      rate: settings.ttsRate,
      speechEndMs: c.speechEndMs,
      // Hạn rộng: câu đầu của một lượt nói dài phải chờ hết lượt mới tới lúc đọc
      deadlineMs: now + 120000,
    );
    if (auto) {
      _held.add(item); // đọc khi mọi người đã ngừng nói – xem [_autoTick]
    } else if (active != null || _afterTurn != null) {
      // Người kia đã bắt đầu trả lời trước khi câu này dịch xong: chỉ hiện chữ
      if (active != null && active != c.speaker) return;
      _held.add(item);
    } else {
      _enqueue(item);
    }
  }

  void _enqueue(SpeechItem item) {
    if (_stopped || !speakEnabled) return;
    _unread[item.id] = item;
    _speech.add(item);
  }

  /// Tăng mỗi lần đọc câu mới / dừng đọc: việc đổi giọng (bất đồng bộ) xong muộn thì không đọc nữa.
  int _speakRound = 0;

  Future<void> _speakNow(SpeechItem item, double rate) async {
    final round = ++_speakRound;
    final lang = pipeline?.captions[item.id]?.targetLang;
    final ok = lang != null && await _selectVoice(lang);
    if (round != _speakRound || _stopped) return;
    if (ok) {
      try {
        await NativeBridge.ttsSpeak(item.text, item.id, rate, allowSpeaker: true);
        return;
      } catch (e) {
        _logEvent('Lỗi đọc câu: $e');
      }
    }
    if (round != _speakRound) return;
    _unread.remove(item.id);
    _speech.onFinished(item.id, completed: false);
  }

  Future<void> _stopSpeaking({bool keepHeld = false}) async {
    _speakRound++;
    _speech.clear();
    _unread.clear();
    if (!keepHeld) _held.clear();
    speakingId = null;
    await _safe(NativeBridge.ttsStop, 'dừng đọc', const Duration(seconds: 3));
  }

  void setSpeakEnabled(bool on) {
    speakEnabled = on;
    if (!on) unawaited(_stopSpeaking());
    notifyListeners();
  }

  void _onTtsEvent(Map<Object?, Object?> event) {
    final id = event['id'] as String?;
    final st = event['state'];
    if (st == 'reinit') {
      _logEvent('Bộ đọc bị tắt – khởi tạo lại (${event['reason'] ?? ''})');
      return;
    }
    if (st == 'start') {
      _speech.onStart(id);
      if (_speech.current?.id == id) speakingId = id;
    } else if (st == 'done' || st == 'error' || st == 'stopped') {
      if (st == 'error') _logEvent('Lỗi đọc câu (mã ${event['code'] ?? '?'})');
      if (speakingId == id) speakingId = null;
      _unread.remove(id);
      _speech.onFinished(id, completed: st == 'done');
    }
    notifyListeners();
  }

  String? _voiceLang;
  Future<void> _voiceChain = Future.value();

  /// Đổi bộ đọc sang [lang]. Các lần đổi chạy LẦN LƯỢT: "chọn giọng Việt" không được rơi vào sau "đổi sang tiếng Hàn".
  Future<bool> _selectVoice(String lang) {
    final done = _voiceChain.then((_) async {
      if (_stopped) return false;
      if (_voiceLang == lang) return true;
      _voiceLang = null;
      final status = await _safe(() => NativeBridge.ttsPrepare(lang), 'chọn ngôn ngữ đọc') ?? 'no_engine';
      final name = lang == 'vi' ? 'tiếng Việt' : 'tiếng Hàn';
      if (status != 'ok') {
        _ttsProblems[lang] = switch (status) {
          'missing_data' => 'Máy chưa tải giọng đọc $name: Cài đặt → Quản lý chung → Chuyển văn bản thành giọng nói '
              '→ chọn Google → tải dữ liệu $name.',
          'not_supported' => 'Bộ đọc của máy không có $name. Cài "Dịch vụ lời nói của Google" từ Play Store.',
          _ => 'Không mở được bộ đọc văn bản của máy. Cài "Dịch vụ lời nói của Google" từ Play Store.',
        };
        notifyListeners();
        return false;
      }
      _ttsProblems.remove(lang);
      try {
        final saved = (await SharedPreferences.getInstance()).getString('ttsVoice_$lang');
        if (saved != null && saved.isNotEmpty) await NativeBridge.ttsSetVoice(saved).timeout(nativeTimeout);
      } catch (_) {}
      _voiceLang = lang;
      return true;
    });
    _voiceChain = done.then((_) {}, onError: (Object _) {});
    return done;
  }
}
