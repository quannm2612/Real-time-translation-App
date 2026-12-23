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

/// Máy chủ giả: nhận kết nối, ghi lại gói xác thực, chỉ trả authOk khi test gọi [release] – để giả lập Wi-Fi mất đúng
/// lúc máy khách đang chờ xác thực (5.28).
class HeldAuthHost {
  final ServerSocket server;
  final List<Socket> clients = [];
  final List<Completer<void>> authReceived = [];
  final List<String?> guestNonces = [];
  final List<bool> clientClosed = [];
  HeldAuthHost._(this.server) {
    server.listen((s) {
      final i = clients.length;
      clients.add(s);
      authReceived.add(Completer<void>());
      guestNonces.add(null);
      clientClosed.add(false);
      final dec = FrameDecoder();
      s.listen((data) {
        for (final f in dec.add(data)) {
          final p = Packet.decode(f);
          if (p?.type == PacketType.auth) guestNonces[i] = LinkAuth.parse(p!.body)?['n'] as String?;
        }
        if (guestNonces[i] != null && !authReceived[i].isCompleted) authReceived[i].complete();
      }, onDone: () => clientClosed[i] = true, onError: (Object _) => clientClosed[i] = true);
      s.done.then((_) {}, onError: (Object _) {});
    });
  }

  static Future<HeldAuthHost> start() async => HeldAuthHost._(await ServerSocket.bind(InternetAddress.loopbackIPv4, 0));

  int get port => server.port;

  /// Chờ tới khi kết nối thứ [i] đã nối vào và gửi gói xác thực.
  Future<void> authOf(int i) async {
    await waitFor(() => authReceived.length > i);
    await authReceived[i].future;
  }

  int get openClients => clientClosed.where((c) => !c).length;

  /// Trả authOk cho kết nối thứ [i], kèm một gói đánh dấu [tag] để biết gói đi theo kết nối nào.
  void release(int i, int tag) {
    try {
      final hostNonce = LinkAuth.nonce();
      clients[i].add(encodeFrame(Packet(PacketType.authOk, 0, 0,
              LinkAuth.body({'v': 2, 'n': hostNonce, 'p': LinkAuth.hostProof(secret, guestNonces[i]!, hostNonce)}))
          .encode()));
      clients[i].add(encodeFrame(audio(tag).encode()));
    } catch (_) {}
  }

  Future<void> close() async {
    for (final c in clients) {
      c.destroy();
    }
    await server.close();
  }
}

TcpGuestLink heldGuest(HeldAuthHost host) => TcpGuestLink(
      secret: secret,
      port: host.port,
      candidates: ['127.0.0.1'],
      networkReady: true,
      retryDelay: const Duration(milliseconds: 20),
      connectTimeout: const Duration(milliseconds: 500),
      authTimeout: const Duration(seconds: 3),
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

  group('Wi-Fi đổi trong lúc đang nối (5.28)', () {
    test('mất Wi-Fi khi đang chờ xác thực: không bao giờ báo "đã nối", socket chờ bị đóng ngay', () async {
      final host = await HeldAuthHost.start();
      final guest = heldGuest(host);
      final states = <String>[];
      guest.states.listen(states.add);
      guest.start();
      await host.authOf(0);
      // Android báo mất Wi-Fi (như LinkSession làm)
      guest.networkReady = false;
      guest.reconnectNow();
      host.release(0, 111);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(states, isNot(contains('connected')));
      expect(guest.connected, isFalse);
      expect(host.openClients, 0);
      await guest.close();
      await host.close();
    });

    test('mạng A mất, mạng B có ngay, A trả lời trễ: chỉ B được công nhận, gói của A không lọt sang', () async {
      final host = await HeldAuthHost.start();
      final guest = heldGuest(host);
      final got = <int>[];
      guest.packets.listen((p) => got.add(p.seq));
      guest.start();
      await host.authOf(0);
      guest.networkReady = false;
      guest.reconnectNow();
      guest.networkReady = true; // mạng B có ngay
      host.release(0, 111); // A trả lời trễ, lúc mạng B đã có
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(guest.connected, isFalse);
      expect(got, isEmpty);
      await host.authOf(1);
      host.release(1, 222);
      await waitFor(() => guest.connected);
      await waitFor(() => got.isNotEmpty);
      expect(got, [222]);
      await guest.close();
      await host.close();
    });

    test('bấm Kết thúc khi đang chờ xác thực: không còn socket chờ', () async {
      final host = await HeldAuthHost.start();
      final guest = heldGuest(host);
      guest.start();
      await host.authOf(0);
      await guest.close();
      await waitFor(() => host.openClients == 0, timeout: const Duration(milliseconds: 500));
      host.release(0, 111);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(guest.connected, isFalse);
      await host.close();
    });

    test('100 lần mất Wi-Fi giữa lúc chờ xác thực: không lần nào báo "đã nối", không dồn socket', () async {
      final host = await HeldAuthHost.start();
      final guest = heldGuest(host);
      final states = <String>[];
      guest.states.listen(states.add);
      guest.start();
      for (var i = 0; i < 100; i++) {
        await host.authOf(i);
        guest.networkReady = false;
        guest.reconnectNow();
        host.release(i, i);
        await waitFor(() => host.openClients == 0);
        guest.networkReady = true;
      }
      expect(states, isNot(contains('connected')));
      await guest.close();
      await host.close();
    });

    test('mất Wi-Fi rồi vào lại đúng máy chủ: tự nối lại, gửi nhận được cả hai chiều', () async {
      final host = await startHost();
      final guest = guestFor(host);
      final hostGot = <int>[];
      final guestGot = <int>[];
      host.packets.listen((p) => hostGot.add(p.seq));
      guest.packets.listen((p) => guestGot.add(p.seq));
      guest.start();
      await waitFor(() => guest.connected && host.connected);
      guest.networkReady = false;
      guest.reconnectNow();
      await waitFor(() => !guest.connected);
      guest.networkReady = true;
      await waitFor(() => guest.connected && host.connected);
      expect(guest.send(audio(7)), isTrue);
      expect(host.send(audio(8)), isTrue);
      await waitFor(() => hostGot.contains(7) && guestGot.contains(8));
      await guest.close();
      await host.close();
    });
  });
}
