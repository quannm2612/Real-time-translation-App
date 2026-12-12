import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kovi_talk/link/protocol.dart';

void main() {
  test('đóng gói rồi mở gói giữ nguyên nội dung', () {
    final body = Uint8List.fromList(List.generate(3200, (i) => i % 256));
    final p = Packet(PacketType.audio, 4000000000, 1729758000123, body);
    final back = Packet.decode(p.encode())!;
    expect(back.type, PacketType.audio);
    expect(back.seq, 4000000000);
    expect(back.timeMs, 1729758000123);
    expect(back.body, body);
  });

  test('gói hỏng hoặc khác phiên bản bị bỏ qua', () {
    expect(Packet.decode(Uint8List(5)), isNull);
    final bad = Packet(PacketType.ping, 1, 2, Uint8List(0)).encode()..[0] = 9;
    expect(Packet.decode(bad), isNull);
  });

  test('đếm gói mất theo số thứ tự', () {
    final t = SequenceTracker();
    for (final seq in [0, 1, 2, 5, 6, 9]) {
      t.add(seq);
    }
    expect(t.received, 6);
    expect(t.lost, 4);
    t.reset();
    t.add(0);
    expect(t.lost, 4);
  });

  test('mã QR mang đủ thông tin ghép đôi', () {
    final (code, secret) = newSessionKeys();
    final info = PairingInfo(
      ssid: 'AndroidShare_1234|"x"',
      passphrase: 'p@ss:|word',
      security: 'wpa2',
      hostIp: '192.168.49.1',
      port: 40123,
      secret: secret,
      code: code,
    );
    final back = PairingInfo.fromQr(info.toQr())!;
    expect(back.ssid, info.ssid);
    expect(back.passphrase, info.passphrase);
    expect(back.security, 'wpa2');
    expect(back.hostIp, '192.168.49.1');
    expect(back.port, 40123);
    expect(back.secret, secret);
    expect(back.code, code);
  });

  test('mã QR sai hoặc của phiên bản cũ bị từ chối', () {
    expect(PairingInfo.fromQr(null), isNull);
    expect(PairingInfo.fromQr('https://example.com'), isNull);
    expect(PairingInfo.fromQr('KOVI1|ABCDEF|0123456789abcdef'), isNull);
    expect(PairingInfo.fromQr('KOVI2:không-phải-base64'), isNull);
    final noIp = PairingInfo(
      ssid: 'x', passphrase: null, security: 'open', hostIp: null, port: 1, secret: '0123456789abcdef', code: 'ABCDEF',
    );
    expect(PairingInfo.fromQr(noIp.toQr())!.hostIp, isNull);
  });

  test('mã QR ghi cách nối: Điểm phát di động hoặc điểm phát riêng (mã cũ = điểm phát riêng)', () {
    final tether = PairingInfo(
      ssid: 'Galaxy S24', passphrase: 'matkhau 123', security: 'wpa2', hostIp: null, port: 4000,
      secret: '0123456789abcdef', code: 'ABCDEF', mode: 'tether',
    );
    final back = PairingInfo.fromQr(tether.toQr())!;
    expect(back.isTether, isTrue);
    expect(back.passphrase, 'matkhau 123');
    final old = PairingInfo(
      ssid: 'DIRECT-x', passphrase: 'p', security: 'wpa2', hostIp: '192.168.49.1', port: 4000,
      secret: '0123456789abcdef', code: 'ABCDEF',
    );
    expect(old.toQr().length, lessThan(tether.toQr().length + 40));
    expect(PairingInfo.fromQr(old.toQr())!.isTether, isFalse);
  });

  test('độ lớn âm thanh', () {
    expect(pcmLevel(Uint8List(3200)), 0);
    final loud = ByteData(3200);
    for (var i = 0; i < 1600; i++) {
      loud.setInt16(i * 2, i.isEven ? 32767 : -32767, Endian.little);
    }
    expect(pcmLevel(loud.buffer.asUint8List()), closeTo(1.0, 0.01));
  });
}
