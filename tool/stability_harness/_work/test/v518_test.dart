// BẢN 5.18 – hàng đợi đọc bản dịch cho hội thoại thật giữa hai người.
// Bản 5.17 bỏ câu khi có quá 2 câu chờ / chờ quá 10 giây → một lượt nói 4 câu mất câu giữa, câu hỏi cuối dễ bị bỏ.
// Giờ: trong một lượt nói không bỏ câu (dồn thì đọc nhanh hơn); người nghe trả lời rồi thì bỏ câu cũ còn chờ;
// máy kia hiện "đối tác đang nghe bản dịch".
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/pipeline/caption.dart';
import 'package:test/test.dart';

import 'chaos_kit.dart' show waitFor;
import 'link_session_sim_test.dart' as sim show FakeNative, connectedPair, native, tmp;

void tts(String id, String state) => FakePlatform.emit('kovi/tts_events', {'id': id, 'state': state});

Future<void> idle(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

int _order = 0;

Caption _cap(String id, String speaker, String src, String tr, {bool translated = true}) {
  final now = DateTime.now().millisecondsSinceEpoch;
  return Caption(
    id: id,
    order: ++_order,
    speaker: speaker,
    sourceLang: speaker == 'host' ? 'vi' : 'ko',
    sourceText: src,
    speechEndMs: now - 300,
    targetLang: speaker == 'host' ? 'ko' : 'vi',
    translatedText: translated ? tr : '',
    isFinal: translated,
    translatedMs: translated ? now : null,
  );
}

/// Người dùng máy chủ nói (tiếng Việt) → bản dịch tiếng Hàn, máy khách đọc.
Caption hostSays(String id, String ko, {String vi = 'Câu nói của máy chủ.'}) => _cap(id, 'host', vi, ko);

/// Người dùng máy khách nói (tiếng Hàn) → bản dịch tiếng Việt, máy chủ đọc. [translated] = false: câu vừa chốt,
/// chưa dịch xong (lúc này máy khách đã biết người dùng của nó vừa nói).
Caption guestSays(String id, String ko, {String vi = 'Bản dịch câu của đối tác.', bool translated = true}) =>
    _cap(id, 'guest', ko, vi, translated: translated);

/// Đọc xong câu [id] (Android báo bắt đầu rồi xong).
Future<void> readOut(String id) async {
  tts(id, 'start');
  await idle(30);
  tts(id, 'done');
  await idle(30);
}

const String longKo = '이번 계약서에 있는 가격 조건과 납품 일정을 다시 한 번 확인해 주시겠어요';

void main() {
  setUp(() {
    sim.tmp = Directory.systemTemp.createTempSync('kovi_v518');
    sim.native = sim.FakeNative(sim.tmp.path);
    FakePlatform.reset();
    FakePlatform.methodHandlers['kovi/native'] = sim.native.handle;
    LinkSession.stallTimeoutMs = 5000;
  });
  tearDown(() {
    LinkSession.maxQueuedSpeechAgeMs = 30000;
    try {
      sim.tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('máy chủ nói một lượt 5 câu dài → máy khách đọc ĐỦ cả 5 câu theo thứ tự, câu sau đọc nhanh hơn để đuổi kịp',
      () async {
    final (host, guest) = await sim.connectedPair();
    for (var i = 1; i <= 5; i++) {
      host.pipeline!.onCaption(hostSays('t$i', '$i번. $longKo'));
    }
    await waitFor(() => guest.captions.length >= 5 && sim.native.spoken.isNotEmpty);
    await idle(100);
    expect(sim.native.spoken, ['1번. $longKo'], reason: 'mỗi lần chỉ giao một câu cho bộ đọc Android');
    for (var i = 1; i <= 5; i++) {
      await waitFor(() => sim.native.spoken.length == i);
      await readOut('t$i');
    }
    expect(sim.native.spoken, [for (var i = 1; i <= 5; i++) '$i번. $longKo']);
    expect(guest.speechDropped, 0);
    final base = sim.native.spokenRates.first;
    expect(sim.native.spokenRates.skip(1).first, greaterThan(base), reason: 'còn dồn ~4 câu dài → đọc nhanh hơn');
    expect(sim.native.spokenRates.last, lessThanOrEqualTo(1.6));
    expect(guest.events.any((e) => e.contains('Đọc nhanh hơn để đuổi kịp')), isTrue);
    await guest.stop();
    await host.stop();
  });

  test('máy khách đang nghe thì người dùng máy khách trả lời → bỏ các câu cũ còn chờ, câu đang đọc đọc nốt', () async {
    final (host, guest) = await sim.connectedPair();
    for (var i = 1; i <= 3; i++) {
      host.pipeline!.onCaption(hostSays('r$i', '질문 $i 입니다'));
    }
    await waitFor(() => sim.native.spoken.isNotEmpty && guest.captions.length >= 3);
    tts('r1', 'start');
    await idle(50);
    // Người dùng máy khách nói một câu thật – máy khách biết ngay khi câu được chốt (chưa cần dịch xong)
    host.pipeline!.onCaption(guestSays('g1', '그럼 가격은 얼마예요?', translated: false));
    await waitFor(() => guest.speechDropped == 2);
    tts('r1', 'done');
    await idle(200);
    expect(sim.native.spoken, ['질문 1 입니다'], reason: 'câu 2, 3 đã bỏ; câu 1 không bị cắt giữa chừng');
    expect(guest.events.where((e) => e.contains('đã trả lời')).length, 2);
    // Máy chủ đáp lại câu trả lời → vẫn đọc bình thường
    host.pipeline!.onCaption(hostSays('r4', '네, 알려 드릴게요'));
    await waitFor(() => sim.native.spoken.contains('네, 알려 드릴게요'));
    await guest.stop();
    await host.stop();
  });

  test('câu đáp ngắn ("네.") trong lúc đang nghe KHÔNG làm bỏ câu', () async {
    final (host, guest) = await sim.connectedPair();
    host.pipeline!.onCaption(hostSays('b1', '첫 번째 문장이에요'));
    host.pipeline!.onCaption(hostSays('b2', '두 번째 문장이에요'));
    await waitFor(() => sim.native.spoken.isNotEmpty && guest.captions.length >= 2);
    tts('b1', 'start');
    host.pipeline!.onCaption(guestSays('g2', '네.', translated: false));
    await idle(200);
    await readOut('b1');
    await waitFor(() => sim.native.spoken.contains('두 번째 문장이에요'));
    expect(guest.speechDropped, 0);
    await guest.stop();
    await host.stop();
  });

  test('máy chủ đang nghe thì người dùng máy chủ trả lời → máy chủ bỏ các câu cũ của đối tác còn chờ', () async {
    final (host, guest) = await sim.connectedPair();
    for (var i = 1; i <= 3; i++) {
      host.pipeline!.onCaption(guestSays('h$i', '문장 $i', vi: 'Câu đối tác số $i.'));
    }
    await waitFor(() => sim.native.spoken.isNotEmpty);
    expect(sim.native.spoken, ['Câu đối tác số 1.']);
    tts('h1', 'start');
    host.pipeline!.onCaption(hostSays('m1', '좋아요', vi: 'Được, tôi đồng ý với giá đó.'));
    await waitFor(() => host.speechDropped == 2);
    expect(guest.speechDropped, 0);
    await guest.stop();
    await host.stop();
  });

  test('"đối tác đang nghe bản dịch": máy kia còn câu đọc thì hiện, đọc xong thì tắt (cả hai chiều)', () async {
    final (host, guest) = await sim.connectedPair();
    expect(host.peerListening, isFalse);
    host.pipeline!.onCaption(hostSays('l1', '듣고 있어요'));
    await waitFor(() => host.peerListening, timeout: const Duration(seconds: 3));
    await readOut('l1');
    await waitFor(() => !host.peerListening, timeout: const Duration(seconds: 3));

    host.pipeline!.onCaption(guestSays('l2', '네 알겠습니다', vi: 'Vâng, tôi hiểu rồi ạ.'));
    await waitFor(() => guest.peerListening, timeout: const Duration(seconds: 3));
    await readOut('l2');
    await waitFor(() => !guest.peerListening, timeout: const Duration(seconds: 3));
    await guest.stop();
    await host.stop();
  });

  test('máy chủ tạm dừng → bỏ các câu đang chờ đọc trên máy khách; tiếp tục rồi câu mới đọc ngay', () async {
    final (host, guest) = await sim.connectedPair();
    for (var i = 1; i <= 3; i++) {
      host.pipeline!.onCaption(hostSays('p$i', '멈춤 $i'));
    }
    await waitFor(() => sim.native.spoken.isNotEmpty && guest.captions.length >= 3);
    await host.setPaused(true);
    await waitFor(() => guest.paused);
    await idle(200);
    tts('p1', 'done'); // Android báo câu bị dừng
    await idle(200);
    expect(sim.native.spoken, ['멈춤 1'], reason: 'câu chờ đã bị bỏ khi tạm dừng');
    expect(host.peerListening, isFalse);
    await host.setPaused(false);
    await waitFor(() => !guest.paused);
    host.pipeline!.onCaption(hostSays('p4', '다시 시작'));
    await waitFor(() => sim.native.spoken.contains('다시 시작'));
    await guest.stop();
    await host.stop();
  });

  test('câu đã nói quá lâu (mạng chậm làm dồn) tới lượt thì bỏ', () async {
    LinkSession.maxQueuedSpeechAgeMs = 1000;
    final (host, guest) = await sim.connectedPair();
    host.pipeline!.onCaption(hostSays('s1', '아주 긴 문장'));
    host.pipeline!.onCaption(hostSays('s2', '기다린 문장'));
    await waitFor(() => sim.native.spoken.isNotEmpty);
    tts('s1', 'start');
    await idle(1200);
    tts('s1', 'done');
    await idle(200);
    expect(sim.native.spoken, ['아주 긴 문장']);
    expect(guest.events.any((e) => e.contains('đã nói xong quá')), isTrue);
    await guest.stop();
    await host.stop();
  });

  test('bộ đọc không báo gì (dịch vụ đọc chết) → hàng không kẹt, câu sau vẫn được giao', () async {
    final (host, guest) = await sim.connectedPair();
    host.pipeline!.onCaption(hostSays('x', '첫 문장'));
    host.pipeline!.onCaption(hostSays('y', '둘째 문장'));
    await waitFor(() => sim.native.spoken.isNotEmpty);
    await waitFor(() => sim.native.spoken.length == 2, timeout: const Duration(seconds: 12));
    expect(sim.native.spoken.last, '둘째 문장');
    await guest.stop();
    await host.stop();
  }, timeout: const Timeout(Duration(seconds: 30)));
}
