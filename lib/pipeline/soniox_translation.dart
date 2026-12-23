/// Gán bản dịch Soniox (dịch thẳng từ giọng nói) cho từng câu.
///
/// Soniox gửi chữ gốc trước, chữ dịch theo sau từng đoạn, KHÔNG khớp từng từ với chữ gốc và không có mốc thời gian
/// (docs.soniox.com/stt/rt/real-time-translation). App chốt câu theo chữ gốc, nên mỗi câu vừa chốt "nhận" phần chữ dịch
/// đã tới, chờ thêm chút cho phần dịch của đoạn cuối câu:
/// - đã có chữ dịch kết thúc bằng dấu hết câu, và [quiet] không có thêm chữ dịch mới → xong;
/// - có chữ dịch nhưng không dấu hết câu, im lặng [stall] và không còn chữ tạm nào vừa thấy ([partialHold]) → xong;
/// - quá [maxWait] tính từ lúc câu được chốt → lấy những gì đang có (có thể rỗng → app dùng model dự phòng).
/// Người nói vẫn đang nói tiếp (câu bị cắt ở dấu chấm giữa lượt) → chỉ lấy tới hết câu dịch đầu tiên, phần sau để
/// dành cho câu kế.
///
/// Mỗi bộ chỉ giữ chữ dịch của MỘT ngôn ngữ đích (HostPipeline tạo một bộ cho mỗi micro × ngôn ngữ đích): câu tiếng
/// Hàn không thể "nhận" nhầm bản dịch sang tiếng Hàn của câu tiếng Việt nói ngay sau (thử trên máy ảo 18/12).
library;

import 'dart:async';

import 'package:translator_core/translator_core.dart' show SttToken;

class SonioxTranslationCollector {
  static Duration quiet = const Duration(milliseconds: 350);
  static Duration stall = const Duration(milliseconds: 1000);
  static Duration maxWait = const Duration(milliseconds: 2500);

  /// Chữ dịch tạm (chưa chốt) vừa thấy được coi là "còn đang dịch" chừng này, kể cả khi gói sau chỉ có chữ gốc nên
  /// không nhắc lại nó (5.34). Bản cũ xóa ngay: chữ trên màn hình nháy, và câu bị cắt sớm – phần đuôi dính sang câu
  /// sau. Không giữ mãi: Soniox có thể rút chữ tạm mà không chốt.
  static Duration partialHold = const Duration(milliseconds: 1500);

  /// Câu không cần dịch (tiếng người kia, nhiễu…): chỉ dọn phần chữ dịch của nó, chờ ngắn.
  static Duration ignoredWait = const Duration(milliseconds: 700);

  /// Câu sau đã chốt mà câu này chờ chừng này vẫn chưa có chữ dịch nào → coi như Soniox không dịch câu này, thôi chờ
  /// (nếu chờ tiếp, chữ dịch của câu sau sẽ bị lấy nhầm).
  static Duration giveUpWhenNext = const Duration(milliseconds: 1200);

  static const List<String> _enders = ['.', '?', '!', '。', '？', '！', '…'];

  final StringBuffer _final = StringBuffer();
  String _partial = '';
  int _partialMs = 0;
  int _lastFinalMs = 0;
  bool _endSeen = false;
  Future<void> _chain = Future.value();
  bool _closed = false;
  int _latestClaimMs = 0;

  /// Lần nhận đang chạy (để báo chữ dịch đang hiện dần).
  void Function(String text)? _progress;

  int _now() => DateTime.now().millisecondsSinceEpoch;

  /// Một token dịch của Soniox (đã chốt hoặc đang nghe).
  void add(SttToken t) {
    if (t.isFinal) {
      if (t.isEndpoint) {
        _endSeen = true;
      } else if (t.text.isNotEmpty) {
        _final.write(t.text);
        _lastFinalMs = _now();
        _endSeen = false;
      }
      _partial = '';
    } else if (t.text.isNotEmpty) {
      _partial = t.text;
      _partialMs = _now();
    } else if (!_partialFresh) {
      _partial = '';
    }
    _progress?.call(_visible);
  }

  /// Có chữ dịch tạm vừa thấy (Soniox còn đang dịch dở).
  bool get _partialFresh => _partial.isNotEmpty && _now() - _partialMs < partialHold.inMilliseconds;

  String get _visible => '${_final.toString()}$_partial'.trim();

  bool _endsSentence(String text) => _enders.any(text.trimRight().endsWith);

  /// Câu vừa chốt (theo thứ tự). [moreComing]: người nói còn đang nói tiếp (bộ đếm chữ gốc chưa trống).
  /// Trả về bản dịch, hoặc null nếu Soniox không dịch kịp.
  Future<String?> claim({
    required bool Function() moreComing,
    bool ignored = false,
    void Function(String text)? onProgress,
  }) {
    final createdMs = _latestClaimMs = _now();
    final result = _chain.then((_) => _take(createdMs, moreComing, ignored, onProgress));
    _chain = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<String?> _take(
      int createdMs, bool Function() moreComing, bool ignored, void Function(String text)? onProgress) async {
    final limit = ignored ? ignoredWait : maxWait;
    _progress = onProgress;
    if (!ignored) onProgress?.call(_visible);
    try {
      while (!_closed) {
        final now = _now();
        final text = _final.toString().trim();
        final quietMs = now - _lastFinalMs;
        if (text.isNotEmpty) {
          final done = (_endSeen || _endsSentence(text)) && quietMs >= quiet.inMilliseconds;
          if (done || (quietMs >= stall.inMilliseconds && !_partialFresh)) break;
        } else if (ignored && now - createdMs >= quiet.inMilliseconds) {
          break;
        } else if (_latestClaimMs > createdMs && now - createdMs >= giveUpWhenNext.inMilliseconds) {
          break;
        }
        if (now - createdMs >= limit.inMilliseconds) break;
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
    } finally {
      _progress = null;
    }
    return _cut(moreComing());
  }

  /// Lấy phần dịch của câu này ra khỏi bộ đệm.
  String? _cut(bool moreComing) {
    final all = _final.toString();
    var take = all;
    if (moreComing) {
      // Chỉ lấy tới hết câu dịch đầu tiên; phần sau thuộc câu kế (đang nói tiếp)
      final m = RegExp(r'[.?!。？！…]+["”’)\]]*\s').firstMatch(all);
      if (m != null && m.end < all.trimRight().length) take = all.substring(0, m.end);
    }
    _final.clear();
    _final.write(all.substring(take.length));
    if (_final.isEmpty) _endSeen = false;
    final out = take.trim();
    return out.isEmpty ? null : out;
  }

  void close() => _closed = true;
}
