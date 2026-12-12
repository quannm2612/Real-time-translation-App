// SĂN CRASH TRÊN MÁY ANDROID (máy ảo hoặc máy thật): chạy thay cho màn hình chính của app, gọi thẳng vào phần
// Kotlin thật (micro, loa, giọng đọc, điểm phát, Wi-Fi, dịch vụ chạy nền) theo mọi kiểu "phá": gọi dồn dập,
// gọi song song, gọi sai thứ tự, tham số sai kiểu, rồi chạy phiên thật (LinkSession) bị "máy kia" giả phá.
//
// Kết quả in ra logcat, mỗi dòng bắt đầu bằng "CHAOS|":
//   CHAOS|START|<bước>        bắt đầu một bước (nếu app chết, bước cuối cùng in ra là thủ phạm)
//   CHAOS|OK|<bước>|<ms>
//   CHAOS|FAIL|<bước>|<lý do>
//   CHAOS|UNCAUGHT|<bước>|<lỗi> lỗi lọt ra ngoài (Dart)
//   CHAOS|DONE|<số đạt>|<số trượt>
// Script tool/emulator_crash_test/run.sh đọc logcat, kèm các dòng "FATAL EXCEPTION" / ANR của Android.
import 'dart:async';
import 'dart:convert';
import 'dart:ui' show PlatformDispatcher;
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/link/protocol.dart';
import 'package:kovi_talk/native/native_bridge.dart';
import 'package:kovi_talk/settings/app_settings.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:kovi_talk/translation/translation_router.dart';

import 'chaos_kit.dart';
import 'pair_hunt.dart';

const MethodChannel _raw = MethodChannel('kovi/native');
String _step = '-';
int _ok = 0;
int _fail = 0;
final List<String> _lines = [];
final ValueNotifier<int> _tick = ValueNotifier(0);

void _log(String line) {
  // ignore: avoid_print
  print('CHAOS|$line');
  _lines.add(line);
  if (_lines.length > 400) _lines.removeAt(0);
  _tick.value++;
}

class _Fail implements Exception {
  final String msg;
  _Fail(this.msg);
  @override
  String toString() => msg;
}

void check(bool ok, String msg) {
  if (!ok) throw _Fail(msg);
}

/// Lệnh Android được phép báo lỗi (PlatformException) – chỉ không được làm chết app / treo.
Future<Object?> tolerate(Future<Object?> Function() f, {Duration timeout = const Duration(seconds: 15)}) async {
  try {
    return await f().timeout(timeout);
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  } on TimeoutException {
    throw _Fail('lệnh Android không trả lời sau ${timeout.inSeconds} giây');
  }
}

Future<void> step(String name, Future<void> Function() body, {Duration timeout = const Duration(seconds: 90)}) async {
  _step = name;
  _log('START|$name');
  final sw = Stopwatch()..start();
  try {
    await body().timeout(timeout);
    _ok++;
    _log('OK|$name|${sw.elapsedMilliseconds}');
  } catch (e, st) {
    _fail++;
    final where = st.toString().split('\n').take(4).join(' / ');
    _log('FAIL|$name|$e @ $where');
  }
  await Future<void>.delayed(const Duration(milliseconds: 300));
}

void main() {
  runZonedGuarded(() {
    WidgetsFlutterBinding.ensureInitialized();
    FlutterError.onError = (d) => _log('UNCAUGHT|$_step|${d.exceptionAsString()}');
    PlatformDispatcher.instance.onError = (e, st) {
      _log('UNCAUGHT|$_step|$e');
      return true;
    };
    runApp(const _HuntApp());
    unawaited(Future<void>.delayed(const Duration(seconds: 2), _runAll));
  }, (e, st) => _log('UNCAUGHT|$_step|$e @ ${st.toString().split('\n').take(3).join(' / ')}'));
}

class _HuntApp extends StatelessWidget {
  const _HuntApp();

  @override
  Widget build(BuildContext context) => MaterialApp(
        home: Scaffold(
          appBar: AppBar(title: const Text('KoVi – săn crash')),
          body: ValueListenableBuilder<int>(
            valueListenable: _tick,
            builder: (_, __, ___) => ListView(
              reverse: true,
              children: [for (final l in _lines.reversed) Text(l, style: const TextStyle(fontSize: 11))],
            ),
          ),
        ),
      );
}

Future<void> _runAll() async {
  final only = const String.fromEnvironment('ONLY');
  final groups = <String, Future<void> Function()>{
    'native': _nativeChaos,
    'session': _sessionChaos,
    'net': _networkSwitch,
  };
  // Hai máy ảo nối nhau (pair_test.sh) – chỉ chạy khi chọn riêng ONLY=pair
  if (only == 'pair') groups['pair'] = runPair;
  for (final e in groups.entries) {
    if (only.isNotEmpty && !only.split(',').contains(e.key)) continue;
    await e.value();
  }
  _log('DONE|$_ok|$_fail');
}

// ============================================================================ phần Kotlin
Future<void> _nativeChaos() async {
  final rnd = Random(1);

  await step('quyền/thông tin: sdkInt, logDir, appDir, serviceMode, batteryExempt, wifiCheck', () async {
    for (var i = 0; i < 20; i++) {
      await Future.wait([
        tolerate(NativeBridge.sdkInt),
        tolerate(NativeBridge.logDir),
        tolerate(NativeBridge.appDir),
        tolerate(NativeBridge.serviceMode),
        tolerate(NativeBridge.batteryExempt),
        tolerate(NativeBridge.otherWifiWithInternet),
        tolerate(NativeBridge.deviceHealth),
      ]);
    }
    final h = await tolerate(NativeBridge.deviceHealth);
    _log('INFO|pin / nhiệt độ: $h');
    check(h is Map && h['level'] is int, 'deviceHealth không trả về mức pin: $h');
  });

  await step('micro: bật/tắt 20 lần, 10 lệnh bật cùng lúc, 10 lệnh tắt cùng lúc, kiểu thu lạ', () async {
    for (var i = 0; i < 20; i++) {
      await tolerate(() => NativeBridge.audioStart(i.isEven ? 'communication' : 'recognition'));
      await tolerate(NativeBridge.audioStop);
    }
    await Future.wait([for (var i = 0; i < 10; i++) tolerate(() => NativeBridge.audioStart('xyz$i'))]);
    await Future.wait([for (var i = 0; i < 10; i++) tolerate(NativeBridge.audioStop)]);
    await Future.wait([
      for (var i = 0; i < 20; i++) i.isEven ? tolerate(NativeBridge.audioStart) : tolerate(NativeBridge.audioStop),
    ]);
    await tolerate(NativeBridge.audioStop);
  });

  await step('loa: phát dữ liệu rỗng / 1 byte / lẻ / 1 MB, khi đang chạy và khi đã tắt; chọn thiết bị bậy', () async {
    for (final running in [true, false]) {
      if (running) await tolerate(NativeBridge.audioStart);
      for (final size in [0, 1, 3, 3201, 32000, 1000000]) {
        await tolerate(() => NativeBridge.audioPlay(Uint8List(size)));
      }
      for (var i = 0; i < 300; i++) {
        unawaited(tolerate(() => NativeBridge.audioPlay(Uint8List(3200))));
      }
      for (final id in [null, -1, 0, 999999, 1 << 31 - 1]) {
        await tolerate(() => NativeBridge.audioSelect(id));
      }
      await tolerate(NativeBridge.audioReselect);
      await Future.wait([for (var i = 0; i < 50; i++) tolerate(NativeBridge.audioRoute)]);
      await tolerate(NativeBridge.audioStop);
    }
  });

  await step('giọng đọc: chuẩn bị ngôn ngữ lạ, đọc chữ rỗng / 5.000 ký tự / ký tự hỏng, tốc độ bậy, dừng dồn dập', () async {
    await Future.wait([for (final l in ['vi', 'ko', 'xx-INVALID', '', 'vi', 'ko', 'en', 'zz']) tolerate(() => NativeBridge.ttsPrepare(l))]);
    for (final text in ['', ' ', 'Xin chào', 'a' * 5000, '한' * 4100, '\u0000', '\uD800', '😀' * 50]) {
      for (final rate in [1.0, 0.0, -1.0, 100.0]) {
        await tolerate(() => NativeBridge.ttsSpeak(text, 'id${rnd.nextInt(99)}', rate));
      }
    }
    for (var i = 0; i < 30; i++) {
      unawaited(tolerate(NativeBridge.ttsStop));
    }
    await tolerate(() => NativeBridge.ttsSetVoice('giong-khong-co'));
    await tolerate(() => NativeBridge.ttsSetVoice(''));
    await tolerate(() => NativeBridge.ttsVoices('zz'));
    await tolerate(() => NativeBridge.ttsVoices('vi'));
    await tolerate(() => NativeBridge.ttsPreview('thử', 1.0));
    await tolerate(NativeBridge.ttsStop);
  });

  await step('chạy nền: bật/tắt dịch vụ 15 lần liền không chờ, bật rồi tắt ngay', () async {
    for (var i = 0; i < 15; i++) {
      unawaited(tolerate(() => NativeBridge.serviceStart('thử $i')));
      unawaited(tolerate(NativeBridge.serviceStop));
    }
    await Future<void>.delayed(const Duration(seconds: 2));
    await tolerate(() => NativeBridge.serviceStart('thử'));
    await tolerate(NativeBridge.serviceStop);
    await tolerate(() => NativeBridge.serviceStart('thử'));
    await Future<void>.delayed(const Duration(seconds: 1));
    await tolerate(NativeBridge.serviceStop);
    // Android báo lỗi "không gọi startForeground kịp" sau ~10 giây → chờ đủ lâu để thấy crash nếu có
    await Future<void>.delayed(const Duration(seconds: 12));
  });

  await step('điểm phát riêng: bật 2 lệnh cùng lúc, bật rồi tắt ngay, tắt dồn dập', () async {
    await Future.wait([tolerate(NativeBridge.hotspotStart), tolerate(NativeBridge.hotspotStart)]);
    await tolerate(NativeBridge.hotspotStop);
    unawaited(tolerate(NativeBridge.hotspotStart));
    await tolerate(NativeBridge.hotspotStop);
    for (var i = 0; i < 5; i++) {
      await tolerate(NativeBridge.hotspotStop);
    }
    await Future<void>.delayed(const Duration(seconds: 2));
  });

  await step('Wi-Fi: theo dõi / bỏ dồn dập, dò điểm phát, theo dõi internet', () async {
    for (var i = 0; i < 10; i++) {
      await tolerate(NativeBridge.wifiWatch);
      if (i.isOdd) await tolerate(NativeBridge.wifiLeave);
    }
    await Future.wait([for (var i = 0; i < 20; i++) tolerate(NativeBridge.tetherIp)]);
    for (var i = 0; i < 10; i++) {
      await tolerate(NativeBridge.internetWatch);
    }
    await tolerate(NativeBridge.wifiLeave);
    await tolerate(NativeBridge.hotspotStop);
  });

  await step('Wi-Fi: xin vào mạng với tên rỗng / null / ký tự lạ / mật khẩu sai độ dài', () async {
    final cases = <Map<String, Object?>>[
      {'ssid': '', 'passphrase': '12345678', 'security': 'wpa2'},
      {'ssid': null, 'passphrase': null, 'security': null},
      {'ssid': 'X' * 40, 'passphrase': 'ngan', 'security': 'wpa2'},
      {'ssid': 'Ok', 'passphrase': 'p' * 70, 'security': 'wpa3'},
      {'ssid': '😀\u0000', 'passphrase': null, 'security': 'open'},
      {'ssid': 'Ok', 'passphrase': '12345678', 'security': 'la'},
    ];
    for (final c in cases) {
      await tolerate(() => _raw.invokeMethod<Object?>('wifiJoin', c));
      await tolerate(NativeBridge.wifiLeave);
    }
  });

  await step('tham số sai kiểu cho mọi lệnh', () async {
    const methods = [
      'sdkInt', 'logDir', 'appDir', 'keepScreenOn', 'audioStart', 'audioStop', 'audioPlay', 'audioRoute', 'audioSelect',
      'audioReselect', 'hotspotStop', 'wifiCheck', 'wifiLeave', 'tetherIp', 'wifiWatch', 'internetWatch', 'ttsPrepare',
      'ttsSpeak', 'ttsStop', 'ttsVoices', 'ttsSetVoice', 'ttsPreview', 'serviceMode', 'batteryExempt', 'deviceHealth', 'deviceInfo', 'ownLogcat', 'shareDir', 'saveToDownloads', 'shareFile',
      'abnormalExit', 'reportBadNetwork', 'khong_co_lenh_nay',
    ];
    final args = <Object?>[
      null, 123, -1, 3.5, 'chuỗi', true, [1, 2], {'x': 1}, {'text': 5, 'id': 7, 'rate': 'nhanh'}, {'rate': 2},
      Uint8List(3), Int32List(2), Float64List(1), {'ssid': 1},
    ];
    for (final m in methods) {
      for (final a in args) {
        await tolerate(() => _raw.invokeMethod<Object?>(m, a));
      }
    }
    await tolerate(NativeBridge.audioStop);
    await tolerate(NativeBridge.ttsStop);
    await tolerate(() => NativeBridge.keepScreenOn(false));
  });

  await step('kênh sự kiện: nghe / bỏ nghe 50 lần mỗi kênh', () async {
    final streams = <Stream<Object?>>[
      const EventChannel('kovi/mic').receiveBroadcastStream(),
      const EventChannel('kovi/wifi_events').receiveBroadcastStream(),
      const EventChannel('kovi/tts_events').receiveBroadcastStream(),
      const EventChannel('kovi/audio_events').receiveBroadcastStream(),
      const EventChannel('kovi/service_events').receiveBroadcastStream(),
    ];
    for (var i = 0; i < 50; i++) {
      for (final s in streams) {
        final sub = s.listen((_) {}, onError: (Object _) {});
        if (i.isEven) await Future<void>.delayed(Duration.zero);
        await sub.cancel();
      }
    }
  });
}

// ============================================================================ phiên thật bị phá
Future<void> _sessionChaos() async {
  final rnd = Random(2);
  AppSettings tether() =>
      AppSettings(linkMode: 'tether', tetherSsid: 'KoviTest', tetherPassword: 'matkhau123', keepScreenOn: true);
  AppSettings local() => AppSettings(linkMode: 'local');

  void useChaosPipeline() {
    LinkSession.debugSttFactory = (_, __) => ChaosStt(rnd);
    LinkSession.debugRouterFactory = () => TranslationRouter(
          primary: ChaosTranslator(rnd, 'chinh'),
          fallback: ChaosTranslator(rnd, 'du-phong'),
          firstTokenTimeout: const Duration(milliseconds: 80),
          totalTimeout: const Duration(milliseconds: 300),
          retryDelay: const Duration(milliseconds: 5),
        );
  }

  Future<void> stopped(LinkSession s) async {
    try {
      await s.stop().timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw _Fail('kết thúc phiên bị treo');
    }
  }

  await step('máy chủ (điểm phát di động) bị máy khách hư phá: rác, JSON hỏng, âm thanh lạ, dồn dập', () async {
    useChaosPipeline();
    final host = LinkSession.host(tether());
    await host.start().timeout(const Duration(seconds: 20));
    final port = host.pairing?.port ?? 0;
    check(port > 0, 'máy chủ không mở cổng (trạng thái ${host.state}: ${host.message})');
    for (var i = 0; i < 10; i++) {
      final p = await RawPeer.connect(port);
      p.raw(List<int>.generate(20000, (_) => rnd.nextInt(256)));
      await p.close();
    }
    final p = await RawPeer.connect(port);
    check(await p.auth(host.secret), 'không xác thực được');
    for (final type in [PacketType.control, PacketType.notice, PacketType.hello, PacketType.caption, PacketType.live]) {
      for (final body in badJsonBodies) {
        p.frame(rawPacket(type.code, body));
      }
      for (final c in badCaptions(type.code)) {
        p.sendJson(type, c);
      }
    }
    for (final size in [0, 1, 3, 3201, 1500000]) {
      p.frame(rawPacket(PacketType.audio.code, List<int>.filled(size, 3), seq: rnd.nextInt(1 << 30)));
    }
    for (var i = 0; i < 5000; i++) {
      p.send(Packet(PacketType.ping, i, nowMs(), Uint8List(0)));
      if (i % 3 == 0) p.sendJson(PacketType.control, {'ptt': i % 7 != 0, 'pressed': i.isEven});
      if (i % 2 == 0) p.send(Packet(PacketType.audio, i, nowMs(), Uint8List(3200)));
    }
    await Future<void>.delayed(const Duration(seconds: 5));
    check(!p.closed, 'gói hỏng làm đứt kết nối');
    await p.close();
    final good = await RawPeer.connect(port);
    check(await good.auth(host.secret), 'sau khi bị phá máy chủ không nhận máy khách tử tế');
    await good.close();
    await stopped(host);
  });

  await step('máy khách bị máy chủ hư phá: phụ đề hỏng, 3.000 phụ đề, ngắt 15 lần', () async {
    final server = await RawServer.start();
    final guest = LinkSession.guest(PairingInfo(
      ssid: 'KoviTest',
      passphrase: 'matkhau123',
      security: 'wpa2',
      hostIp: '127.0.0.1',
      port: server.port,
      secret: '0123456789abcdef',
      code: 'ABCDEF',
      mode: 'tether',
    ));
    await guest.start().timeout(const Duration(seconds: 20));
    // Máy ảo: Wi-Fi giả "AndroidWifi" có sẵn → app tự thấy mạng; máy không có Wi-Fi thì không nối được
    try {
      await waitFor(() => guest.connected, timeout: const Duration(seconds: 30));
    } on TimeoutException {
      throw _Fail('máy khách không nối được (trạng thái ${guest.state}: ${guest.message})');
    }
    var p = server.peers.last;
    for (final type in [PacketType.caption, PacketType.notice, PacketType.live, PacketType.hello]) {
      for (final body in badJsonBodies) {
        p.frame(rawPacket(type.code, body));
      }
      for (final c in badCaptions(type.code)) {
        p.sendJson(type, c);
      }
    }
    guest.speakEnabled = true;
    for (var i = 0; i < 3000; i++) {
      p.sendJson(PacketType.caption, {
        'id': 'c$i',
        'order': i,
        'speaker': 'host',
        'src_lang': 'vi',
        'tgt_lang': 'ko',
        'src': nastyTexts[i % nastyTexts.length],
        'tr': nastyTexts[(i * 7) % nastyTexts.length],
        'final': i % 3 == 0,
        'speech_end_ms': nowMs(),
        'speech_age_ms': 0,
      });
    }
    await Future<void>.delayed(const Duration(seconds: 3));
    check(guest.connected, 'dữ liệu hỏng làm đứt kết nối');
    for (var i = 0; i < 15; i++) {
      await waitFor(() => guest.connected, timeout: const Duration(seconds: 15));
      await server.peers.last.close();
    }
    await waitFor(() => guest.connected, timeout: const Duration(seconds: 15));
    p = server.peers.last;
    await stopped(guest);
    await server.close();
  });

  await step('hai phiên thật nối nhau trên cùng máy, dịch phá phách 20 giây, bấm lung tung, tạm dừng / tiếp tục 20 lần', () async {
    useChaosPipeline();
    final host = LinkSession.host(tether());
    await host.start().timeout(const Duration(seconds: 20));
    final info = host.pairing;
    check(info != null, 'máy chủ không có mã QR (${host.state})');
    final guest = LinkSession.guest(PairingInfo(
      ssid: info!.ssid,
      passphrase: info.passphrase,
      security: info.security,
      hostIp: '127.0.0.1',
      port: info.port,
      secret: info.secret,
      code: info.code,
      mode: 'tether',
    ));
    await guest.start().timeout(const Duration(seconds: 20));
    await waitFor(() => host.connected && guest.connected, timeout: const Duration(seconds: 30));
    final end = DateTime.now().add(const Duration(seconds: 20));
    final escaped = <String>{};
    while (DateTime.now().isBefore(end)) {
      final s = rnd.nextBool() ? host : guest;
      final actions = <String, Future<void> Function()>{
        'ptt': () async => s.setPushToTalk(rnd.nextBool()),
        'press': () async => s.pressToTalk(),
        'release': () async => s.releaseToTalk(),
        'speak': () async => s.setSpeakEnabled(rnd.nextBool()),
        'source': () => s.setAudioSource(rnd.nextBool() ? 'recognition' : 'communication'),
        'device': () => s.selectAudioDevice(const [null, -1, 999999][rnd.nextInt(3)]),
        'reselect': s.reselectAudio,
        'save': s.saveRecentAudio,
        'voices': () async => s.voices(),
        'voice': () => s.chooseVoice('khong-co'),
        'preview': s.previewVoice,
        'tether': s.openTetherSettings,
        'internet': () async => host.pipeline?.setInternet(rnd.nextBool()),
      };
      final name = actions.keys.elementAt(rnd.nextInt(actions.length));
      if (name == 'tether') continue; // mở màn hình Cài đặt – làm ở bước riêng
      try {
        await actions[name]!().timeout(const Duration(seconds: 10));
      } catch (e) {
        escaped.add('$name: $e');
      }
      await Future<void>.delayed(Duration(milliseconds: rnd.nextInt(60)));
    }
    host.pipeline?.setInternet(true);
    // Tạm dừng / tiếp tục 20 lần (có lúc dồn dập), rồi kiểm tra micro mở lại được
    for (var i = 0; i < 20; i++) {
      final f = host.setPaused(i.isEven);
      if (i % 4 != 3) await f.timeout(const Duration(seconds: 15));
      await Future<void>.delayed(Duration(milliseconds: rnd.nextInt(300)));
    }
    await host.setPaused(true);
    await waitFor(() => guest.paused, timeout: const Duration(seconds: 5));
    final off = await NativeBridge.audioRoute();
    await host.setPaused(false);
    await waitFor(() => !guest.paused, timeout: const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(seconds: 1));
    final on = await NativeBridge.audioRoute();
    _log('INFO|tạm dừng: micro ${off.running ? 'VẪN BẬT' : 'tắt'}; tiếp tục: micro ${on.running ? 'bật' : 'TẮT'}');
    await stopped(guest);
    await stopped(host);
    check(escaped.isEmpty, 'nút ném lỗi ra giao diện: ${escaped.join(' | ')}');
  });

  await step('bắt đầu / kết thúc phiên thật 15 lần liền (kết thúc giữa lúc đang bắt đầu)', () async {
    for (var i = 0; i < 15; i++) {
      final s = LinkSession.host(i.isEven ? tether() : local());
      final starting = s.start();
      await Future<void>.delayed(Duration(milliseconds: rnd.nextInt(400)));
      await stopped(s);
      await starting.timeout(const Duration(seconds: 20), onTimeout: () => throw _Fail('bắt đầu bị treo lần $i'));
    }
    final s = LinkSession.host(tether());
    await s.start().timeout(const Duration(seconds: 20));
    final r = await NativeBridge.audioRoute();
    await stopped(s);
    check(r.running, 'micro của phiên mới không chạy (lượt CHƯA cấp quyền micro thì trượt bước này là bình thường)');
  });

  await step('máy chủ điểm phát riêng của app (LocalOnlyHotspot) bật / tắt 5 lần', () async {
    for (var i = 0; i < 5; i++) {
      final s = LinkSession.host(local());
      await s.start().timeout(const Duration(seconds: 40));
      _log('INFO|điểm phát riêng lần $i: ${s.state} ${s.message ?? ''}');
      await stopped(s);
    }
  });
}

// ============================================================================ đổi mạng thật
/// Chạy riêng (ONLY=net) cùng máy chủ Soniox giả trên máy tính (fake_soniox_server.dart) và script bật / tắt
/// Wi-Fi của máy ảo (run.sh net). Phiên Soniox giả phải chuyển sang mạng mới mà không ngắt / không mất âm thanh.
Future<void> _networkSwitch() async {
  const url = String.fromEnvironment('NET_URL');
  if (url.isEmpty) return;
  const seconds = int.fromEnvironment('NET_SECONDS', defaultValue: 90);
  await step('đổi mạng thật Wi-Fi ↔ 4G: phiên Soniox chuyển mạng', () async {
    final stt = SonioxStream(apiKey: 'k', label: 'net', startRequest: const {'model': 'fake'}, url: url);
    var tokens = 0;
    var lastStatus = '';
    String? netId;
    var changes = 0;
    final subs = <StreamSubscription<Object?>>[
      stt.tokens.listen((_) => tokens++),
      stt.status.listen((st) {
        lastStatus = st;
        _log('INFO|NET|soniox: $st');
      }),
      NativeBridge.wifiEvents.listen((e) {
        if (e['type'] == 'network') {
          _log('INFO|NET|mạng mặc định: ${e['transport']} ${e['id']}');
          final id = '${e['id']}';
          if (netId != null && netId != id) {
            changes++;
            stt.networkChanged();
          }
          netId = id;
        } else if (e['type'] == 'internet') {
          _log('INFO|NET|internet: ${e['state']}');
        }
      }),
    ];
    await tolerate(NativeBridge.internetWatch);
    stt.start();
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (!stt.connected && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    check(stt.connected, 'không nối được máy chủ giả $url ($lastStatus)');
    _log('INFO|NETREADY');
    var sent = 0;
    final audio = Timer.periodic(const Duration(milliseconds: 100), (_) {
      stt.sendAudio(Uint8List(3200));
      sent++;
    });
    for (var i = 0; i < seconds; i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      if (i % 10 == 9) {
        _log('INFO|NET|${i + 1}s: đã gửi $sent gói, nhận $tokens chữ, đổi mạng $changes lần, '
            'chuyển phiên không ngắt ${stt.handovers} lần, nối: ${stt.connected}');
      }
    }
    audio.cancel();
    _log('INFO|NETRESULT|sent=$sent changes=$changes handovers=${stt.handovers} connected=${stt.connected}');
    for (final s in subs) {
      await s.cancel();
    }
    await stt.stop();
    check(changes >= 2, 'Android không báo đổi mạng (chỉ $changes lần) – Wi-Fi có được bật / tắt không?');
    check(stt.handovers >= 1, 'đổi mạng $changes lần mà không chuyển phiên lần nào');
  }, timeout: Duration(seconds: seconds + 60));
}

// Dùng cho nhật ký
// ignore: unused_element
String _j(Object? o) => jsonEncode(o);
