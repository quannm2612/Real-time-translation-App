// Bản 5.37: điểm phát có lại là máy khách tự nối, không ai phải chạm vào máy khách – kể cả khi app bị ẩn, tắt màn
// hình, hoặc điểm phát tắt lâu. Máy thật 24/12 (bản 5.36): app bị ẩn thì chờ 43–96 giây tới lúc người dùng mở app.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/link/protocol.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:test/test.dart';

import 'chaos_kit.dart' show RawServer, waitFor;
import 'link_session_sim_test.dart' as sim;

void main() {
  late Directory tmp;
  late RawServer server;
  late LinkSession guest;
  late PairingInfo info;

  /// Điểm phát của máy chủ đang bật không (Android chỉ vào được khi đang bật)
  var hotspotOn = true;
  var sdk = 34;
  var joins = 0;
  var watches = 0;
  const hostGateway = '127.0.0.1';

  bool has(String s) => guest.events.any((e) => e.contains(s));
  int count(String s) => guest.events.where((e) => e.contains(s)).length;

  Future<void> begin({bool approved = true}) async {
    if (approved) SharedPreferences.store['approvedHostWifi'] = LinkSession.savedWifiKey(info);
    guest = LinkSession.guest(info);
    await guest.start();
    sim.wifiEvent('available', gateway: hostGateway);
    await waitFor(() => guest.connected);
  }

  void hide() {
    guest.didChangeAppLifecycleState(AppLifecycleState.inactive);
    guest.didChangeAppLifecycleState(AppLifecycleState.hidden);
    guest.didChangeAppLifecycleState(AppLifecycleState.paused);
  }

  /// Điểm phát tắt; [other] = Android nhảy sang Wi-Fi khác và ở lì đó, không thì không còn Wi-Fi nào.
  Future<void> hotspotOff({bool other = true}) async {
    hotspotOn = false;
    server.acceptAuth = (_) => false;
    sim.wifiEvent('lost');
    if (other) sim.wifiEvent('available', gateway: '192.0.2.1');
    await waitFor(() => !guest.connected);
  }

  void hotspotBack() => hotspotOn = true;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('kovi_537');
    sim.native = sim.FakeNative(tmp.path);
    hotspotOn = true;
    sdk = 34;
    joins = 0;
    watches = 0;
    FakePlatform.reset();
    SharedPreferences.store.clear();
    FakePlatform.methodHandlers['kovi/native'] = (method, args) async {
      if (method == 'sdkInt') return sdk;
      if (method == 'wifiWatch') watches++;
      if (method == 'wifiJoinHost') {
        joins++;
        Timer(const Duration(milliseconds: 100), () {
          if (hotspotOn) server.acceptAuth = (_) => true; // phải vào được điểm phát mới tới được máy chủ
          FakePlatform.emit('kovi/wifi_events', {'type': 'host_join', 'state': hotspotOn ? 'joined' : 'unavailable'});
          if (hotspotOn) sim.wifiEvent('available', gateway: hostGateway);
        });
        return true;
      }
      return sim.native.handle(method, args);
    };
    LinkSession.wrongWifiMs = 2000;
    LinkSession.silentWaitMs = 500;
    LinkSession.silentGapMs = 300;
    LinkSession.quickFailMs = 0;
    server = await RawServer.start();
    info = PairingInfo(
        ssid: 'Galaxy S202',
        passphrase: 'matkhau123',
        security: 'wpa2',
        hostIp: hostGateway,
        port: server.port,
        secret: server.secret,
        code: 'ABCDEF',
        mode: 'tether');
    SharedPreferences.store['savedTetherWifi'] = LinkSession.savedWifiKey(info);
  });
  tearDown(() async {
    await guest.stop();
    await server.close();
    LinkSession.wrongWifiMs = 8000;
    LinkSession.silentWaitMs = 3000;
    LinkSession.silentGapMs = 5000;
    LinkSession.silentSlowGapMs = 60000;
    LinkSession.silentFastTries = 15;
    LinkSession.quickFailMs = 15000;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  const long = Timeout(Duration(seconds: 60));

  test('app bị ẩn, máy nhảy sang Wi-Fi khác, điểm phát tắt lâu rồi bật lại → tự nối, không ai chạm vào máy khách',
      () async {
    await begin();
    hide();
    await hotspotOff();
    await waitFor(() => joins >= 5, timeout: const Duration(seconds: 15)); // bản 5.36 thôi hẳn sau 3 lần
    expect(guest.connected, isFalse);
    expect(guest.message, contains('không cần bấm gì'));
    hotspotBack();
    await waitFor(() => guest.connected, timeout: const Duration(seconds: 6));
    expect(has('App hiện lên màn hình'), isFalse);
    expect(has('Bấm "Nối lại"'), isFalse);
    expect(has('app đang chạy nền'), isTrue);
  }, timeout: long);

  test('không còn Wi-Fi nào, tắt màn hình → vẫn tự xin vào lại, không chờ Android tự dò', () async {
    await begin();
    hide();
    await hotspotOff(other: false);
    hotspotBack();
    await waitFor(() => guest.connected, timeout: const Duration(seconds: 8));
    expect(joins, 1);
  }, timeout: long);

  test('rớt liên tiếp nhiều lần → lần nào cũng tự nối lại', () async {
    await begin();
    hide();
    for (var i = 0; i < 4; i++) {
      await hotspotOff();
      hotspotBack();
      await waitFor(() => guest.connected, timeout: const Duration(seconds: 6));
    }
    expect(joins, greaterThanOrEqualTo(4));
    expect(guest.reconnects, 4);
  }, timeout: long);

  test('điểm phát tắt hẳn: tìm thưa dần, nhật ký không bị lấp đầy', () async {
    LinkSession.silentFastTries = 6;
    await begin();
    await hotspotOff();
    await waitFor(() => joins == 6, timeout: const Duration(seconds: 20));
    await Future<void>.delayed(const Duration(seconds: 4));
    expect(joins, 6, reason: 'từ đây nghỉ 60 giây giữa hai lần');
    expect(count('Xin Android chuyển'), 3);
    expect(count('sẽ tự tìm tiếp'), 3);
  }, timeout: long);

  test('sự cho phép đã bị xóa (Android hỏi lại, người dùng bấm Hủy) → thôi hỏi dồn; "Nối lại" vẫn dùng được', () async {
    LinkSession.quickFailMs = 15000;
    await begin();
    await hotspotOff();
    await waitFor(() => joins == 2, timeout: const Duration(seconds: 8));
    await Future<void>.delayed(const Duration(seconds: 4));
    expect(joins, 2);
    expect(SharedPreferences.store.containsKey('approvedHostWifi'), isFalse);
    hotspotBack();
    await guest.reconnect();
    await waitFor(() => guest.connected);
    expect(SharedPreferences.store['approvedHostWifi'], LinkSession.savedWifiKey(info));
  }, timeout: long);

  test('Android 12 trở xuống (lần nào cũng hỏi): chạy nền chỉ hỏi một lần', () async {
    sdk = 32;
    await begin();
    hide();
    await hotspotOff();
    await waitFor(() => joins == 1, timeout: const Duration(seconds: 6));
    await Future<void>.delayed(const Duration(seconds: 4));
    expect(joins, 1);
  }, timeout: long);

  test('lần đầu người dùng bấm "Kết nối" → nhớ lại, từ đó không cần hỏi nữa', () async {
    await begin(approved: false);
    await hotspotOff();
    hotspotBack();
    await waitFor(() => guest.connected, timeout: const Duration(seconds: 8));
    expect(SharedPreferences.store['approvedHostWifi'], LinkSession.savedWifiKey(info));
    hide();
    await hotspotOff();
    await waitFor(() => joins >= 6, timeout: const Duration(seconds: 15));
    hotspotBack();
    await waitFor(() => guest.connected, timeout: const Duration(seconds: 6));
  }, timeout: long);

  test('đổi điểm phát khác → sự cho phép cũ không được dùng nhầm', () async {
    SharedPreferences.store['approvedHostWifi'] = 'sha256:mang-khac';
    await begin(approved: false);
    hide();
    await hotspotOff();
    await Future<void>.delayed(const Duration(seconds: 6));
    expect(joins, 1);
  }, timeout: long);

  test('vào đúng điểm phát nhưng địa chỉ đã đổi, app máy chủ chưa trả lời → ở yên chờ, không rời ra vào lại liên tục', () async {
    info = PairingInfo(
        ssid: 'Galaxy S202',
        passphrase: 'matkhau123',
        security: 'wpa2',
        hostIp: '192.0.2.9', // địa chỉ lúc quét mã, nay điểm phát đã đổi
        port: server.port,
        secret: server.secret,
        code: 'ABCDEF',
        mode: 'tether');
    SharedPreferences.store['savedTetherWifi'] = LinkSession.savedWifiKey(info);
    SharedPreferences.store['approvedHostWifi'] = LinkSession.savedWifiKey(info);
    guest = LinkSession.guest(info);
    await guest.start();
    sim.wifiEvent('available', gateway: '192.0.2.1');
    await waitFor(() => joins == 1, timeout: const Duration(seconds: 6));
    server.acceptAuth = (_) => false;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (guest.connected) await server.peers.last.close();
    await Future<void>.delayed(const Duration(milliseconds: 3500));
    expect(joins, 1);
    server.acceptAuth = (_) => true;
    await waitFor(() => guest.connected, timeout: const Duration(seconds: 12));
  }, timeout: long);

  test('đúng Wi-Fi mà máy chủ im (đổi chế độ tối): gắn lại không được → tự rời mạng rồi vào lại', () async {
    await begin();
    hide();
    final before = watches;
    server.acceptAuth = (_) => false;
    await server.peers.last.close();
    await waitFor(() => joins == 1, timeout: const Duration(seconds: 15));
    expect(watches, greaterThan(before), reason: 'thử gắn lại trước');
    await waitFor(() => guest.connected, timeout: const Duration(seconds: 10));
  }, timeout: long);
}
