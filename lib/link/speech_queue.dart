import 'dart:async';

/// Một câu chờ đọc vào tai nghe.
class SpeechItem {
  final String id;
  final String text;

  /// Tốc độ đọc người dùng chọn (khi phải đuổi kịp, hàng đợi đọc nhanh hơn mức này).
  final double rate;

  /// Lúc người kia nói xong câu này (đồng hồ máy này, mili giây).
  final int speechEndMs;

  /// Quá mốc này mà vẫn chưa tới lượt đọc thì bỏ: cuộc nói chuyện đã sang chuyện khác.
  final int deadlineMs;

  const SpeechItem({
    required this.id,
    required this.text,
    required this.rate,
    required this.speechEndMs,
    required this.deadlineMs,
  });
}

/// Hàng đợi đọc bản dịch, làm cho hội thoại thật giữa hai người.
///
/// Một lượt nói thường có vài câu (app tách câu theo dấu câu / chỗ ngừng), các bản dịch đến sát nhau. Người nghe cần
/// nghe ĐỦ cả lượt (câu cuối hay là câu hỏi cần trả lời), còn người nói thì im chờ – nên trong một lượt: không bỏ câu,
/// chậm một chút thì đọc nhanh hơn để đuổi kịp. Bản 5.17 bỏ câu khi có quá 2 câu chờ / chờ quá 10 giây → lượt 4 câu
/// mất câu giữa, câu hỏi cuối dễ bị bỏ.
/// - Mỗi lần chỉ đưa MỘT câu xuống bộ đọc Android; đọc xong (hoặc lỗi / bị dừng) mới đưa câu sau.
/// - Đuổi kịp: phần còn phải đọc (ước theo độ dài chữ) hoặc độ trễ của câu sắp đọc vượt [catchUpMs] → đọc nhanh
///   ×[catchUpFactor]; vượt [fastMs] → ×[fastFactor] (tối đa [maxRate]). Hết dồn thì về tốc độ người dùng chọn.
/// - Người nghe đã trả lời ([listenerReplied]): các câu cũ của người kia (nói trước lúc người nghe nói xong) đang chờ
///   thì bỏ – người nghe đã hiểu ý hoặc chen vào; câu đang đọc thì đọc nốt.
/// - Câu quá hạn ([SpeechItem.deadlineMs] – mặc định nói xong quá 30 giây) tới lượt thì bỏ.
/// - Chặn an toàn: quá [maxPending] câu chờ thì bỏ câu cũ nhất (gần như không xảy ra trong hội thoại).
/// - Android không báo bắt đầu đọc sau [startTimeout], hoặc đọc mãi không báo xong → chuyển câu sau (dịch vụ đọc
///   chết giữa chừng không làm kẹt cả hàng).
/// Câu bị bỏ vẫn hiện chữ trên màn hình.
class SpeechQueue {
  final void Function(SpeechItem item, double rate) speak;
  final void Function(SpeechItem item, String reason) onDrop;

  /// Hàng chuyển giữa có / không có câu cần đọc (để báo máy kia "đối tác đang nghe bản dịch").
  final void Function(bool busy)? onBusyChanged;

  final Future<bool> Function()? routeReady;
  final Duration routeTimeout;

  /// Tai nghe vẫn nối với máy nhưng âm thanh chưa sang (app đang chuyển lại / mở lại âm thanh, ví dụ sau cuộc gọi):
  /// câu đang chờ được giữ tới [routeRecoveryTimeout] thay vì [routeTimeout]. Chỉ một câu được chờ lâu cho mỗi lần
  /// kẹt: kẹt hẳn (máy thật 29/11: 16 phút) thì các câu sau không phải nối đuôi nhau chờ.
  final bool Function()? routeRecovering;
  final Duration routeRecoveryTimeout;
  final int maxPending;
  final Duration startTimeout;
  final int catchUpMs;
  final int fastMs;
  final double catchUpFactor;
  final double fastFactor;
  final double maxRate;
  final int Function() _now;

  /// Ước lượng thời gian đọc một ký tự ở tốc độ 1.0 (mili giây). Tự chỉnh theo thời gian đọc thật đo được.
  double msPerChar;

  SpeechQueue({
    required this.speak,
    required this.onDrop,
    this.onBusyChanged,
    this.routeReady,
    this.routeTimeout = const Duration(seconds: 2),
    this.routeRecovering,
    this.routeRecoveryTimeout = const Duration(seconds: 10),
    this.maxPending = 12,
    this.startTimeout = const Duration(seconds: 8),
    this.catchUpMs = 8000,
    this.fastMs = 15000,
    this.catchUpFactor = 1.15,
    this.fastFactor = 1.3,
    this.maxRate = 1.6,
    this.msPerChar = 90,
    int Function()? now,
  }) : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  final List<SpeechItem> _pending = [];
  SpeechItem? _current;
  double _currentRate = 1;
  bool _started = false;
  bool _waitingRoute = false;
  bool _longRouteWaitUsed = false;
  int _startedAtMs = 0;
  Timer? _watchdog;
  bool _busy = false;

  /// Số câu đã đọc nhanh để đuổi kịp (ghi vào Chẩn đoán).
  int fastReads = 0;

  /// Câu đang giao cho Android (đang đọc hoặc chờ Android bắt đầu đọc).
  SpeechItem? get current => _current;
  int get pendingCount => _pending.length;
  bool get busy => _busy;

  /// Thời gian ước tính để đọc [item] ở tốc độ người dùng chọn.
  int estimateMs(SpeechItem item) {
    final rate = item.rate <= 0 ? 1.0 : item.rate;
    return (item.text.length * msPerChar / rate).round();
  }

  /// Thời gian đọc tối đa của một câu trước khi coi như xong (bộ đọc không báo "xong").
  static Duration maxDuration(SpeechItem item, double rate) {
    final r = rate <= 0 ? 1.0 : rate;
    final ms = 8000 + item.text.length * 150 ~/ r;
    return Duration(milliseconds: ms.clamp(8000, 60000).toInt());
  }

  void add(SpeechItem item) {
    if (_current == null) {
      _speak(item);
    } else {
      _pending.add(item);
      while (_pending.length > maxPending) {
        onDrop(_pending.removeAt(0), 'too_many');
      }
    }
    _updateBusy();
  }

  /// Người đeo tai nghe này vừa nói xong một câu thật (lúc [replyEndMs], đồng hồ máy này): bỏ các câu của người kia
  /// nói TRƯỚC lúc đó mà còn đang chờ. Câu người kia nói sau đó (đáp lại người nghe) vẫn giữ.
  void listenerReplied(int replyEndMs) {
    final stale = _pending.where((i) => i.speechEndMs <= replyEndMs).toList();
    _pending.removeWhere((i) => i.speechEndMs <= replyEndMs);
    for (final i in stale) {
      onDrop(i, 'replied');
    }
    final waiting = _current;
    if (_waitingRoute && waiting != null && waiting.speechEndMs <= replyEndMs) {
      onDrop(waiting, 'replied');
      _next();
      return;
    }
    _updateBusy();
  }

  /// Android báo bắt đầu đọc câu [id].
  void onStart(String? id) {
    final c = _current;
    if (c == null || id != c.id || _started) return;
    _started = true;
    _startedAtMs = _now();
    _watchdog?.cancel();
    _watchdog = Timer(maxDuration(c, _currentRate), () {
      if (identical(_current, c)) {
        onDrop(c, 'no_finish');
        _next();
      }
    });
  }

  /// Android báo đọc xong / bị dừng / lỗi câu [id]. Sự kiện của câu khác (đọc thử giọng…) bị bỏ qua.
  void onFinished(String? id, {bool completed = true}) {
    final c = _current;
    if (c == null || id != c.id) return;
    if (completed && _started) _learn(c, _now() - _startedAtMs);
    _next();
  }

  /// Bỏ hết (tắt đọc, tạm dừng, kết thúc phiên).
  void clear() {
    _watchdog?.cancel();
    _watchdog = null;
    _pending.clear();
    _current = null;
    _waitingRoute = false;
    _started = false;
    _updateBusy();
  }

  /// Học tốc độ đọc thật của máy (giọng, ngôn ngữ khác nhau đọc nhanh chậm khác nhau).
  void _learn(SpeechItem item, int durationMs) {
    if (item.text.length < 6 || durationMs < 300) return;
    final sample = durationMs * _currentRate / item.text.length;
    msPerChar = (msPerChar * 0.7 + sample * 0.3).clamp(30.0, 400.0).toDouble();
  }

  /// Tốc độ đọc cho [item]: còn dồn nhiều (gồm cả câu này) hoặc câu này đã trễ thì đọc nhanh hơn.
  double _rateFor(SpeechItem item) {
    var backlog = estimateMs(item);
    for (final p in _pending) {
      backlog += estimateMs(p);
    }
    final late = _now() - item.speechEndMs;
    final pressure = backlog > late ? backlog : late;
    final factor = pressure > fastMs ? fastFactor : (pressure > catchUpMs ? catchUpFactor : 1.0);
    if (factor > 1) fastReads++;
    final r = item.rate * factor;
    return r > maxRate ? (item.rate > maxRate ? item.rate : maxRate) : r;
  }

  void _speak(SpeechItem item) {
    if (_now() > item.deadlineMs) {
      onDrop(item, 'stale');
      _next();
      return;
    }
    _current = item;
    _started = false;
    if (routeReady != null) {
      _waitingRoute = true;
      void giveUp() {
        if (identical(_current, item) && _waitingRoute) {
          onDrop(item, 'route_timeout');
          _next();
        }
      }

      _watchdog = Timer(routeTimeout, () {
        if (!identical(_current, item) || !_waitingRoute) return;
        final more = routeRecoveryTimeout - routeTimeout;
        if (more > Duration.zero && !_longRouteWaitUsed && (routeRecovering?.call() ?? false)) {
          _longRouteWaitUsed = true;
          _watchdog = Timer(more, giveUp);
        } else {
          giveUp();
        }
      });
      unawaited(_checkRoute(item));
      return;
    }
    _submit(item);
  }

  Future<void> _checkRoute(SpeechItem item) async {
    while (identical(_current, item) && _waitingRoute) {
      bool ready;
      try {
        ready = await routeReady!();
      } catch (_) {
        ready = false; // Unknown route must never enable speaker output.
      }
      if (!identical(_current, item) || !_waitingRoute) return;
      if (_now() > item.deadlineMs) {
        onDrop(item, 'stale');
        _next();
        return;
      }
      if (ready) {
        _waitingRoute = false;
        _longRouteWaitUsed = false;
        _submit(item);
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }

  void _submit(SpeechItem item) {
    _currentRate = _rateFor(item);
    _watchdog?.cancel();
    _watchdog = Timer(startTimeout, () {
      if (identical(_current, item) && !_started) {
        onDrop(item, 'no_start');
        _next();
      }
    });
    speak(item, _currentRate);
  }

  void _next() {
    _watchdog?.cancel();
    _watchdog = null;
    _current = null;
    _waitingRoute = false;
    _started = false;
    while (_pending.isNotEmpty) {
      final item = _pending.removeAt(0);
      if (_now() > item.deadlineMs) {
        onDrop(item, 'stale');
        continue;
      }
      _speak(item);
      break;
    }
    _updateBusy();
  }

  void _updateBusy() {
    final b = _current != null || _pending.isNotEmpty;
    if (b == _busy) return;
    _busy = b;
    onBusyChanged?.call(b);
  }
}

/// Câu của người nghe có phải là "trả lời thật" không (không tính câu đáp ngắn kiểu "네", "Vâng", "OK", "Ừ").
bool isRealReply(String text) {
  final t = text.toLowerCase().replaceAll(RegExp(r'[\s.,!?…~"“”·\-]+'), ' ').trim();
  if (t.isEmpty) return false;
  if (_backchannels.contains(t)) return false;
  final letters = t.replaceAll(' ', '').runes.length;
  return letters >= 4;
}

const Set<String> _backchannels = {
  // tiếng Hàn
  '네', '네 네', '예', '응', '어', '아', '음', '그래', '그래요', '맞아', '맞아요', '알았어', '알겠어요', '좋아요', '네 알겠어요',
  '아 네', '네 맞아요', '그렇군요', '그렇구나',
  // tiếng Việt
  'vâng', 'dạ', 'ừ', 'ừm', 'ờ', 'à', 'ok', 'okay', 'được', 'đúng', 'đúng rồi', 'vâng ạ', 'dạ vâng', 'ừ được', 'thế à',
  'vậy à', 'à vâng', 'ok ạ',
  // tiếng Anh
  'yes', 'yeah', 'yep', 'ok ok', 'right', 'i see', 'uh huh', 'mm', 'hmm',
};
