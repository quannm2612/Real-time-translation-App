// Máy chủ đổi mạng (vào / ra Wi-Fi): chuyển phiên Soniox sang mạng mới mà không ngắt, không mất chữ.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:translator_core/translator_core.dart';

import 'soniox_resilience_test.dart' show FakeSoniox, tokenMsg, waitFor;

/// Máy chủ giả cư xử giống Soniox: nhận khung văn bản rỗng (kết thúc) → trả chữ còn lại + finished rồi đóng.
FakeSoniox drainingServer({String tail = 'đuôi câu', bool neverFinish = false, Map<int, List<int>>? audioBy}) {
  final server = FakeSoniox();
  server.onMessage = (ws, i, m) {
    if (m is List<int>) audioBy?.putIfAbsent(i, () => []).add(m.length);
    if (m == '' && !neverFinish) {
      try {
        ws.add(jsonEncode(tokenMsg(tail)));
        ws.add(jsonEncode({'tokens': [], 'finished': true}));
        ws.close();
      } catch (_) {} // app đã đóng trước (lúc kết thúc test)
    }
  };
  return server;
}

SonioxStream newStream(FakeSoniox server) =>
    SonioxStream(apiKey: 'k', label: 'host', startRequest: const {}, url: server.url);

void main() {
  setUp(() => SonioxStream.drainTimeout = const Duration(seconds: 3));

  test('đổi mạng khi đang nói: mở phiên mới, âm thanh chuyển sang đó, phiên cũ trả nốt chữ rồi đóng', () async {
    final audioBy = <int, List<int>>{};
    final server = drainingServer(audioBy: audioBy);
    await server.start();
    final stt = newStream(server);
    final tokens = <SttToken>[];
    final statuses = <String>[];
    stt.tokens.listen(tokens.add);
    stt.status.listen(statuses.add);
    stt.start();
    await waitFor(() => stt.connected);
    stt.sendAudio(Uint8List(3200));
    await waitFor(() => (audioBy[0]?.length ?? 0) >= 1);

    stt.networkChanged();
    await waitFor(() => stt.handovers == 1);
    // Máy chủ giả đếm kết nối SAU khi bắt tay xong – lúc máy bận có thể chậm hơn app một chút → chờ, không so ngay
    await waitFor(() => server.connections == 2);
    expect(server.connections, 2);
    stt.sendAudio(Uint8List(3200));
    stt.sendAudio(Uint8List(3200));
    await waitFor(() => (audioBy[1]?.length ?? 0) >= 2);
    expect(audioBy[0]!.length, 1, reason: 'âm thanh sau khi chuyển không gửi vào phiên cũ');
    await waitFor(() => tokens.any((t) => t.text == 'đuôi câu'), timeout: const Duration(seconds: 3));
    await waitFor(() => server.openNow == 1);
    expect(statuses.where((s) => s.startsWith('reconnecting')), isEmpty, reason: 'không có lúc "mất kết nối"');
    expect(stt.connected, isTrue);

    // Phiên mới vẫn nhận chữ bình thường
    server.sockets[1].add(jsonEncode(tokenMsg('câu mới')));
    await waitFor(() => tokens.any((t) => t.text == 'câu mới'));
    await stt.stop();
    await server.close();
  });

  test('phiên cũ không chịu đóng → tự đóng sau thời gian chờ, không để mở (tốn tiền)', () async {
    SonioxStream.drainTimeout = const Duration(milliseconds: 400);
    final server = drainingServer(neverFinish: true);
    await server.start();
    final stt = newStream(server);
    stt.start();
    await waitFor(() => stt.connected);
    stt.networkChanged();
    await waitFor(() => stt.handovers == 1);
    await waitFor(() => server.openNow == 1, timeout: const Duration(seconds: 3));
    expect(stt.connected, isTrue);
    await stt.stop();
    await server.close();
  });

  test('mạng mới chưa dùng được → giữ nguyên phiên cũ, không ngắt', () async {
    final server = drainingServer();
    await server.start();
    final stt = newStream(server);
    final tokens = <SttToken>[];
    stt.tokens.listen(tokens.add);
    stt.start();
    await waitFor(() => stt.connected);
    server.rejectUpgrade = (_) => true;
    stt.networkChanged();
    await waitFor(() => server.attempts == 2);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(stt.handovers, 0);
    expect(stt.connected, isTrue);
    server.sockets[0].add(jsonEncode(tokenMsg('vẫn nghe')));
    await waitFor(() => tokens.any((t) => t.text == 'vẫn nghe'));
    await stt.stop();
    await server.close();
  });

  test('đang chờ nối lại (mất Wi-Fi) mà có mạng mới → nối ngay, không chờ hết giờ', () async {
    final server = drainingServer();
    server.rejectUpgrade = (i) => i < 3; // 3 lần đầu thất bại → lần chờ kế tiếp là 4 giây
    await server.start();
    final stt = newStream(server);
    stt.start();
    await waitFor(() => server.attempts == 3, timeout: const Duration(seconds: 8));
    server.rejectUpgrade = null;
    final watch = Stopwatch()..start();
    stt.networkChanged();
    await waitFor(() => stt.connected, timeout: const Duration(seconds: 3));
    expect(watch.elapsedMilliseconds, lessThan(1500));
    await stt.stop();
    await server.close();
  });

  test('đổi mạng 2 lần liền (Wi-Fi chập chờn) → lần sau làm sau khi lần trước xong, cuối cùng chỉ còn 1 phiên', () async {
    final server = drainingServer();
    await server.start();
    final stt = newStream(server);
    stt.start();
    await waitFor(() => stt.connected);
    stt.networkChanged();
    stt.networkChanged();
    await waitFor(() => stt.handovers >= 1);
    stt.networkChanged();
    // Lần gọi thứ ba có thể rơi đúng lúc lần chuyển thứ hai đang chạy → thêm một lần chuyển nữa (3), không phải lúc nào cũng 2
    await waitFor(() => stt.handovers >= 2, timeout: const Duration(seconds: 5));
    await waitFor(() => server.openNow == 1, timeout: const Duration(seconds: 5));
    expect(stt.connected, isTrue);
    await stt.stop();
    await server.close();
  });

  test('đổi mạng dồn dập 20 lần + bấm dừng giữa chừng → không phiên nào còn mở', () async {
    SonioxStream.drainTimeout = const Duration(milliseconds: 300);
    final server = drainingServer();
    await server.start();
    final stt = newStream(server);
    stt.start();
    await waitFor(() => stt.connected);
    for (var i = 0; i < 20; i++) {
      stt.networkChanged();
      stt.sendAudio(Uint8List(3200));
      await Future<void>.delayed(Duration(milliseconds: i * 7 % 40));
    }
    await stt.stop();
    await waitFor(() => server.openNow == 0, timeout: const Duration(seconds: 4));
    await server.close();
  });

  test('phiên cũ đứt (mất Wi-Fi) ngay lúc đang mở phiên mới → vẫn nối được, không kẹt', () async {
    final server = drainingServer()..upgradeDelay = Duration.zero;
    await server.start();
    final stt = newStream(server);
    stt.start();
    await waitFor(() => stt.connected);
    server.upgradeDelay = const Duration(milliseconds: 300);
    stt.networkChanged();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await server.sockets[0].close(); // mạng cũ chết
    await waitFor(() => stt.connected && server.openNow == 1, timeout: const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(server.openNow, 1);
    expect(server.attempts, 2, reason: 'dùng luôn phiên vừa mở trên mạng mới, không mở thêm');
    await stt.stop();
    await server.close();
  });
}
