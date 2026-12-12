// Test phần truyền dữ liệu bằng kết nối TCP thật trên chính máy tính (127.0.0.1).
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kovi_talk/link/protocol.dart';
import 'package:kovi_talk/link/tcp_link.dart';

const String secret = '0123456789abcdef';

Packet audio(int seq) => Packet(PacketType.audio, seq, 0, Uint8List.fromList(List.filled(3200, seq % 256)));

Future<void> waitFor(bool Function() condition, {Duration timeout = const Duration(seconds: 5)}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) throw TimeoutException('Hết thời gian chờ');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<TcpHostLink> startHost() async {
  final host = TcpHostLink(secret: secret, authTimeout: const Duration(milliseconds: 500));
  await host.start(address: InternetAddress.loopbackIPv4);
  return host;
}

TcpGuestLink guestFor(TcpHostLink host, {String key = secret, List<String>? candidates}) => TcpGuestLink(
      secret: key,
      port: host.port,
      candidates: candidates ?? ['127.0.0.1'],
      networkReady: true,
      retryDelay: const Duration(milliseconds: 100),
      connectTimeout: const Duration(milliseconds: 500),
      authTimeout: const Duration(milliseconds: 500),
    );

void main() {
  group('Đóng khung gói tin', () {
    test('ghép đúng khi dữ liệu bị cắt nhỏ hoặc dính nhau', () {
      final a = encodeFrame(audio(1).encode());
      final b = encodeFrame(audio(2).encode());
      final all = Uint8List.fromList([...a, ...b]);
      final decoder = FrameDecoder();
      final frames = <Uint8List>[];
      for (var i = 0; i < all.length; i += 7) {
        frames.addAll(decoder.add(Uint8List.sublistView(all, i, (i + 7).clamp(0, all.length))));
      }
      expect(frames.length, 2);
      expect(Packet.decode(frames[0])!.seq, 1);
      expect(Packet.decode(frames[1])!.seq, 2);
    });

    test('khung lớn bất thường bị coi là dữ liệu hỏng', () {
      final bad = Uint8List(8)..buffer.asByteData().setUint32(0, maxFrameBytes + 1);
      expect(() => FrameDecoder().add(bad), throwsFormatException);
    });
  });

  group('Kết nối TCP', () {
    test('nối, xác thực, gửi 500 gói hai chiều không mất và đúng thứ tự', () async {
      final host = await startHost();
      final guest = guestFor(host);
      final atHost = <int>[];
      final atGuest = <int>[];
      host.packets.listen((p) => atHost.add(p.seq));
      guest.packets.listen((p) => atGuest.add(p.seq));
      guest.start();
      await waitFor(() => host.connected && guest.connected);
      for (var i = 0; i < 500; i++) {
        expect(guest.send(audio(i)), isTrue);
        expect(host.send(audio(i)), isTrue);
      }
      await waitFor(() => atHost.length == 500 && atGuest.length == 500);
      expect(atHost, List.generate(500, (i) => i));
      expect(atGuest, List.generate(500, (i) => i));
      await guest.close();
      await host.close();
    });

    test('sai khóa phiên thì không vào được', () async {
      final host = await startHost();
      final guest = guestFor(host, key: 'ffffffffffffffff');
      guest.start();
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(host.connected, isFalse);
      expect(guest.connected, isFalse);
      await guest.close();
      await host.close();
    });

    test('máy chủ cắt kết nối (phát hiện kẹt) thì máy khách tự nối lại', () async {
      final host = await startHost();
      final guest = guestFor(host);
      var guestConnects = 0;
      guest.states.listen((s) {
        if (s == 'connected') guestConnects++;
      });
      guest.start();
      await waitFor(() => guestConnects == 1 && host.connected);
      host.dropConnection();
      await waitFor(() => guestConnects == 2 && host.connected);
      expect(guest.send(audio(7)), isTrue);
      await guest.close();
      await host.close();
    });

    test('máy khách tự nối lại sau khi gọi reconnectNow', () async {
      final host = await startHost();
      final guest = guestFor(host);
      var hostConnects = 0;
      host.states.listen((s) {
        if (s == 'connected') hostConnects++;
      });
      guest.start();
      await waitFor(() => hostConnects == 1);
      guest.reconnectNow();
      await waitFor(() => hostConnects == 2 && guest.connected);
      await guest.close();
      await host.close();
    });

    test('địa chỉ đầu tiên sai thì thử địa chỉ tiếp theo', () async {
      final host = await startHost();
      // 127.0.0.2 không có máy chủ ở cổng này → bị từ chối, chuyển sang 127.0.0.1
      final guest = guestFor(host, candidates: ['127.0.0.2', '127.0.0.1']);
      guest.start();
      await waitFor(() => guest.connected, timeout: const Duration(seconds: 8));
      expect(guest.connectedHost, '127.0.0.1');
      await guest.close();
      await host.close();
    });

    test('chưa vào Wi-Fi thì chưa nối, vào rồi thì nối', () async {
      final host = await startHost();
      final guest = guestFor(host)..networkReady = false;
      guest.start();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(host.connected, isFalse);
      guest.networkReady = true;
      await waitFor(() => guest.connected);
      await guest.close();
      await host.close();
    });

    test('máy chủ tắt hẳn thì máy khách báo đang nối lại, không treo', () async {
      final host = await startHost();
      final guest = guestFor(host);
      final states = <String>[];
      guest.states.listen(states.add);
      guest.start();
      await waitFor(() => guest.connected);
      await host.close();
      await waitFor(() => !guest.connected && states.last == 'connecting');
      await guest.close();
    });
  });
}
