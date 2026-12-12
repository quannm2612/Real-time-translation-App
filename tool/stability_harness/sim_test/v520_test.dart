// BẢN 5.20 – máy khách rớt rồi nối lại (thử thật 28/11, máy khách Galaxy Tab S10+, máy chủ Galaxy S20 FE): mỗi lần
// rớt, 1 giây sau máy khách đã báo "Có Wi-Fi nhưng không thấy máy chủ – có thể đang nối nhầm mạng" + bíp + rung,
// vì 12 giây chờ được tính từ lúc VÀO Wi-Fi (đầu phiên), không phải từ lúc mất kết nối.
import 'dart:io';

import 'package:kovi_talk/link/link_session.dart';
import 'package:flutter/services.dart';
import 'package:kovi_talk/link/protocol.dart';
import 'package:test/test.dart';

import 'chaos_kit.dart' show RawServer, waitFor;
import 'link_session_sim_test.dart' as sim show FakeNative, native, tmp, wifiEvent;

void main() {
  setUp(() {
    sim.tmp = Directory.systemTemp.createTempSync('kovi_v520');
    sim.native = sim.FakeNative(sim.tmp.path);
    FakePlatform.reset();
    FakePlatform.methodHandlers['kovi/native'] = sim.native.handle;
    LinkSession.stallTimeoutMs = 5000;
  });
  tearDown(() {
    try {
      sim.tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('đúng mạng, nối lâu rồi mới rớt → KHÔNG báo "nối nhầm mạng" ngay; mất máy chủ hẳn quá 12 giây mới báo',
      () async {
    final server = await RawServer.start();
    final guest = LinkSession.guest(PairingInfo(
      ssid: 'Galaxy S202',
      passphrase: 'matkhau123',
      security: 'wpa2',
      hostIp: '127.0.0.1',
      port: server.port,
      secret: '0123456789abcdef',
      code: 'ABCDEF',
      mode: 'tether',
    ));
    await guest.start();
    sim.wifiEvent('available', gateway: '127.0.0.1');
    await waitFor(() => guest.connected);
    // Đã ở đúng mạng hơn 12 giây
    await Future<void>.delayed(const Duration(seconds: 13));
    expect(guest.wifiSettingsHint, isFalse);
    // Không tới được máy chủ nữa (giống sóng nghẽn: máy khách vẫn còn Wi-Fi)
    await server.close();
    await waitFor(() => !guest.connected, timeout: const Duration(seconds: 8));
    for (var i = 0; i < 8; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(guest.wifiSettingsHint, isFalse, reason: 'mới mất ${(i + 1) * 0.5} giây – chưa được báo nhầm mạng');
    }
    expect(guest.events.any((e) => e.contains('nối nhầm mạng')), isFalse);
    // Mất hẳn quá 12 giây thì vẫn gợi ý như cũ
    await waitFor(() => guest.wifiSettingsHint, timeout: const Duration(seconds: 15));
    await guest.stop();
  }, timeout: const Timeout(Duration(seconds: 60)));
}
