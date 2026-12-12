import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovi_talk/link/speech_queue.dart';

/// Hàng đợi đọc bản dịch cho hội thoại thật (bản 5.18): trong một lượt nói không bỏ câu, dồn thì đọc nhanh hơn,
/// người nghe trả lời rồi thì bỏ câu cũ còn chờ.
void main() {
  late List<String> spoken;
  late List<double> rates;
  late List<String> dropped;
  late List<bool> busy;
  late int now;
  late SpeechQueue q;

  /// Câu người kia nói xong [agoMs] trước, dài [chars] ký tự (mặc định ~3 giây đọc ở 75 ms/ký tự, tốc độ 1.0).
  SpeechItem item(String id, {int agoMs = 1500, int chars = 40, int deadlineIn = 30000}) => SpeechItem(
        id: id,
        text: 'x' * chars,
        rate: 1.0,
        speechEndMs: now - agoMs,
        deadlineMs: now - agoMs + deadlineIn,
      );

  void read(String id, {int ms = 3000}) {
    q.onStart(id);
    now += ms;
    q.onFinished(id);
  }

  setUp(() {
    spoken = [];
    rates = [];
    dropped = [];
    busy = [];
    now = 1000000;
    q = SpeechQueue(
      speak: (i, r) {
        spoken.add(i.id);
        rates.add(r);
      },
      onDrop: (i, reason) => dropped.add('${i.id}:$reason'),
      onBusyChanged: busy.add,
      msPerChar: 75,
      startTimeout: const Duration(milliseconds: 150),
      now: () => now,
    );
  });
  SpeechQueue gated(Future<bool> Function() ready, {int timeout = 1000}) => SpeechQueue(
        routeReady: ready,
        routeTimeout: Duration(milliseconds: timeout),
        speak: (i, _) => spoken.add(i.id),
        onDrop: (i, reason) => dropped.add('${i.id}:$reason'),
        now: () => now,
      );

  test('route recovers before deadline and preserves FIFO', () async {
    var checks = 0;
    q = gated(() async => ++checks > 1);
    q.add(item('a'));
    q.add(item('b'));
    await Future<void>.delayed(const Duration(milliseconds: 320));
    expect(spoken, ['a']);
    q.onFinished('a', completed: false);
    await Future<void>.delayed(Duration.zero);
    expect(spoken, ['a', 'b']);
  });

  test('late route after timeout cannot trigger playback', () async {
    final route = Completer<bool>();
    q = gated(() => route.future, timeout: 20);
    q.add(item('a'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    route.complete(true);
    await Future<void>.delayed(Duration.zero);
    expect(dropped, ['a:route_timeout']);
    expect(spoken, isEmpty);
    expect(q.busy, isFalse);
  });

  test('reply, clear and expiry invalidate pending route checks', () async {
    q = gated(() async => true);
    q.add(item('a'));
    q.listenerReplied(now);
    q.add(item('b'));
    q.clear();
    q.add(item('c', deadlineIn: 1));
    now += 5;
    await Future<void>.delayed(Duration.zero);
    expect(spoken, isEmpty);
    expect(dropped, ['a:replied', 'c:stale']);
  });

  tearDown(() => q.clear());

  test('lượt nói 5 câu: đọc ĐỦ cả 5 câu, lần lượt từng câu, không bỏ câu nào', () {
    for (final id in ['a', 'b', 'c', 'd', 'e']) {
      q.add(item(id));
    }
    expect(spoken, ['a'], reason: 'chỉ giao MỘT câu cho Android');
    for (final id in ['a', 'b', 'c', 'd', 'e']) {
      read(id);
    }
    expect(spoken, ['a', 'b', 'c', 'd', 'e']);
    expect(dropped, isEmpty);
  });

  test('dồn ít (~6 giây) → tốc độ người dùng chọn; dồn nhiều → đọc nhanh hơn, hết dồn thì về tốc độ cũ', () {
    q.add(item('a'));
    q.add(item('b'));
    expect(rates.last, 1.0, reason: '2 câu × 3 giây = 6 giây: chưa cần đuổi');
    read('a');
    read('b');

    for (final id in ['c', 'd', 'e', 'f', 'g', 'h', 'i']) {
      q.add(item(id));
    }
    expect(rates.last, 1.0, reason: 'câu c được đọc ngay khi chưa có câu nào chờ');
    read('c');
    // còn d…i: 6 câu × 3 giây = 18 giây phải đọc → nhanh nhất (×1.3)
    expect(rates.last, closeTo(1.3, 1e-9));
    read('d', ms: 2300); // còn e…i ≈ 15 giây → ×1.15
    expect(rates.last, closeTo(1.15, 1e-9));
    for (final id in ['e', 'f', 'g', 'h', 'i']) {
      read(id, ms: 2600);
    }
    expect(spoken, ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i']);
    expect(dropped, isEmpty);
    expect(q.fastReads, greaterThanOrEqualTo(3));
  });

  test('câu đến trễ (dịch chậm, câu đã nói 12 giây trước) → đọc nhanh hơn', () {
    q.add(item('a', agoMs: 12000));
    expect(rates.last, closeTo(1.15, 1e-9));
  });

  test('không vượt quá tốc độ tối đa; người dùng đã chọn tốc độ cao thì giữ nguyên', () {
    final fast = SpeechItem(id: 'z', text: 'x' * 400, rate: 1.5, speechEndMs: now, deadlineMs: now + 30000);
    q.add(fast);
    expect(rates.last, 1.6);
    q.clear();
    final veryFast = SpeechItem(id: 'w', text: 'x' * 400, rate: 1.8, speechEndMs: now, deadlineMs: now + 30000);
    q.add(veryFast);
    expect(rates.last, 1.8);
  });

  test('người nghe trả lời → bỏ các câu cũ đang chờ, câu đang đọc đọc nốt; câu người kia nói SAU đó vẫn đọc', () {
    q.add(item('a', agoMs: 4000));
    q.add(item('b', agoMs: 3000));
    q.add(item('c', agoMs: 2000));
    q.onStart('a');
    q.listenerReplied(now - 500);
    expect(dropped, ['b:replied', 'c:replied']);
    expect(q.current?.id, 'a', reason: 'câu đang đọc không bị cắt');
    q.add(item('d', agoMs: 0)); // người kia đáp lại câu trả lời
    now += 2000;
    q.onFinished('a');
    expect(spoken, ['a', 'd']);
  });

  test('câu quá hạn (nói xong quá 30 giây) tới lượt thì bỏ', () {
    q.add(item('a'));
    q.add(item('b', agoMs: 25000));
    q.add(item('c'));
    read('a', ms: 6000);
    expect(dropped, ['b:stale']);
    expect(spoken, ['a', 'c']);
  });

  test('báo có / hết câu cần đọc (để máy kia hiện "đối tác đang nghe")', () {
    q.add(item('a'));
    q.add(item('b'));
    expect(busy, [true]);
    read('a');
    expect(busy, [true], reason: 'còn câu b');
    read('b');
    expect(busy, [true, false]);
    q.add(item('c'));
    q.clear();
    expect(busy, [true, false, true, false]);
  });

  test('Android không báo bắt đầu đọc → không kẹt hàng, chuyển câu sau', () async {
    q.add(item('a'));
    q.add(item('b'));
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(dropped, ['a:no_start']);
    expect(spoken, ['a', 'b']);
  });

  test('học tốc độ đọc thật của máy', () {
    q.add(item('a', chars: 40));
    q.onStart('a');
    now += 6000; // đọc thật 150 ms / ký tự (chậm hơn ước lượng 75)
    q.onFinished('a');
    expect(q.msPerChar, greaterThan(90));
  });

  test('sự kiện của câu khác (đọc thử giọng, câu cũ) không làm nhảy hàng', () {
    q.add(item('a'));
    q.add(item('b'));
    q.onStart('a');
    q.onFinished('preview');
    q.onFinished('cu');
    expect(spoken, ['a']);
    q.onFinished('a');
    expect(spoken, ['a', 'b']);
  });

  test('thời gian đọc tối đa một câu nằm trong 8–60 giây', () {
    final short = SpeechQueue.maxDuration(item('x', chars: 10), 1.1);
    expect(short, greaterThanOrEqualTo(const Duration(seconds: 8)));
    expect(short, lessThan(const Duration(seconds: 10)));
    expect(SpeechQueue.maxDuration(item('y', chars: 5000), 1.1), const Duration(seconds: 60));
  });

  test('câu đáp ngắn không tính là trả lời; câu thật thì tính', () {
    for (final t in ['네.', '네 네', 'Vâng.', 'Dạ', 'OK', 'Ừ.', '아', '응', 'Đúng rồi.', 'Yeah']) {
      expect(isRealReply(t), isFalse, reason: t);
    }
    for (final t in ['Không được.', '괜찮아요', '얼마예요?', 'Tôi hiểu rồi, giá bao nhiêu?', 'Ngày mai']) {
      expect(isRealReply(t), isTrue, reason: t);
    }
  });
}
