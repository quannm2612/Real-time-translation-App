// "Gửi nhật ký lỗi": gộp mọi nhật ký thành một file, che key / mật khẩu, không kèm hội thoại nếu không chọn.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:kovi_talk/diagnostics/log_bundle.dart';
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/settings/app_settings.dart';
import 'package:test/test.dart';

import 'chaos_kit.dart' show waitFor;
import 'link_session_sim_test.dart' show FakeNative, wifiEvent, localSettings;

late Directory tmp;
late Directory logs;
late Directory out;

void write(String name, String text, {DateTime? at}) {
  final f = File('${logs.path}/$name')..writeAsStringSync(text);
  if (at != null) f.setLastModifiedSync(at);
}

AppSettings secretSettings() => AppSettings(
      sonioxKey: 'soniox-SECRET-1234567890abcdef',
      anthropicKey: 'sk-ant-api03-SECRETSECRETSECRET',
      openaiKey: 'sk-proj-OPENAISECRETOPENAISECRET',
      tetherPassword: 'matkhauWifi99',
      tetherSsid: 'Galaxy S24',
    );

void main() {
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kovi_bundle');
    logs = Directory('${tmp.path}/logs')..createSync();
    out = Directory('${tmp.path}/share');
  });
  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('gộp đủ các loại nhật ký của phiên gần nhất (không kèm phiên cũ), có thông tin máy và cài đặt', () async {
    final base = DateTime(2026, 11, 27, 9);
    write('ly_do_app_tat.txt', '2026-11-27 10:10:00  ANR (app treo, Android đóng)\n');
    write('crash_2026-11-27_10-10-00.txt', 'java.lang.IllegalStateException: hỏng\n  at Foo.bar');
    write('loi_app.txt', '2026-11-27T10:15:00.000 [nền] Bad state: lỗi dart\n');
    write('su_kien_may_chu_cu.txt', 'PHIEN-CU\n', at: base);
    write('su_kien_may_chu_moi.txt', 'PHIEN-MOI\n', at: base.add(const Duration(hours: 1)));
    write('session_20261127_090000.md', 'Tôi: Xin chào anh (bí mật)\n');
    write('metrics_2026.jsonl', '{"source_text":"Xin chào anh"}\n');
    final f = await buildLogBundle(LogBundleOptions(
      logDir: logs.path,
      outDir: out.path,
      device: const {'manufacturer': 'samsung', 'model': 'SM-S921N', 'android': '15', 'sdk': 35},
      logcat: '11-27 10:20:00.000 I/KoviWifi(1): dòng logcat',
      settings: secretSettings(),
      sessionSnapshot: 'Vai trò: máy chủ',
      note: 'Rớt lúc 8 giờ',
      now: DateTime(2026, 11, 27, 10, 30),
    ));
    expect(f.path, contains('kovi_nhat_ky_SM-S921N_2026-11-27_10-30-00.txt'));
    final t = f.readAsStringSync();
    for (final want in [
      'samsung SM-S921N',
      'Android 15',
      'Rớt lúc 8 giờ',
      'Vai trò: máy chủ',
      'ANR (app treo',
      'IllegalStateException',
      'lỗi dart',
      'PHIEN-MOI',
      'dòng logcat',
      'Model dịch chính',
      'Soniox đã nhập',
    ]) {
      expect(t, contains(want), reason: want);
    }
    expect(t, isNot(contains('PHIEN-CU')), reason: 'mỗi lần gửi chỉ một phiên');
    expect(t, isNot(contains('Xin chào anh')), reason: 'không kèm hội thoại khi không chọn');
  });

  test('không lộ API key / mật khẩu Wi-Fi dù chúng nằm trong nhật ký', () async {
    write('su_kien_x.txt', 'lỗi với key soniox-SECRET-1234567890abcdef và sk-ant-api03-SECRETSECRETSECRET\n'
        'Authorization: Bearer abcdefghijklmnopqrstuvwxyz\n"api_key": "zzzzzzzzzzzz"\npassword=matkhauWifi99\n');
    final f = await buildLogBundle(LogBundleOptions(
      logDir: logs.path,
      outDir: out.path,
      settings: secretSettings(),
      logcat: 'sk-proj-OPENAISECRETOPENAISECRET xuất hiện trong logcat',
    ));
    final t = f.readAsStringSync();
    for (final secret in [
      'soniox-SECRET-1234567890abcdef',
      'SECRETSECRETSECRET',
      'OPENAISECRET',
      'matkhauWifi99',
      'abcdefghijklmnopqrstuvwxyz',
      'zzzzzzzzzzzz',
    ]) {
      expect(t, isNot(contains(secret)), reason: secret);
    }
    expect(t, contains('***'));
  });

  test('kèm hội thoại khi người dùng chọn', () async {
    write('su_kien_may_chu_2026-11-27T08-59-59.txt', 'Bắt đầu phiên\n');
    write('session_20261127_090000.md', 'Tôi: Xin chào anh\n');
    write('metrics_2026.jsonl', '{"latency": 900}\n');
    final f = await buildLogBundle(LogBundleOptions(logDir: logs.path, outDir: out.path, includeConversation: true));
    final t = f.readAsStringSync();
    expect(t, contains('Xin chào anh'));
    expect(t, contains('"latency": 900'));
  });

  test('nhật ký khổng lồ / hỏng / thư mục không có → vẫn tạo được file, không quá giới hạn', () async {
    final big = StringBuffer();
    for (var i = 0; i < 200000; i++) {
      big.writeln('dòng $i ${'x' * 40}');
    }
    write('su_kien_lon.txt', big.toString());
    File('${logs.path}/loi_app.txt').writeAsBytesSync([0xff, 0xfe, 0xc3, 0x28, 0x0a, 0x41, 0, 0, 0, 0, 0x0a]);
    final f = await buildLogBundle(LogBundleOptions(
      logDir: logs.path,
      outDir: out.path,
      maxBytes: 600 * 1024,
      logcat: 'L\n' * 50000,
    ));
    expect(f.lengthSync(), lessThan(620 * 1024));
    final t = f.readAsStringSync();
    expect(t, contains('dòng 199999'), reason: 'giữ phần mới nhất');
    expect(t.contains('\u0000'), isFalse, reason: 'byte 0 (file bị cắt) không lọt vào file gửi');
    expect(t, contains('byte rỗng'));
    final none = await buildLogBundle(LogBundleOptions(logDir: '${tmp.path}/khong_co', outDir: out.path));
    expect(none.readAsStringSync(), contains('trống hoặc không đọc được'));
  });

  test('chỉ giữ vài file gộp gần nhất (không đầy bộ nhớ)', () async {
    for (var i = 0; i < 8; i++) {
      await buildLogBundle(LogBundleOptions(logDir: logs.path, outDir: out.path, now: DateTime(2026, 1, 1, 0, i)));
    }
    expect(out.listSync().length, lessThanOrEqualTo(4));
  });

  test('phiên thật: nhật ký sự kiện ghi xuống file NGAY (app bị tắt đột ngột vẫn còn), ảnh chụp trạng thái đủ ý', () async {
    final native = FakeNative(logs.path);
    FakePlatform.reset();
    FakePlatform.methodHandlers['kovi/native'] = native.handle;
    final host = LinkSession.host(localSettings());
    await host.start();
    final guest = LinkSession.guest(host.pairing!);
    await guest.start();
    wifiEvent('available', gateway: '127.0.0.1');
    await waitFor(() => host.connected && guest.connected);
    final path = host.eventFilePath!;
    // Không dừng phiên (giống app bị tắt đột ngột): file đã có các dòng
    final text = File(path).readAsStringSync();
    expect(text, contains('Bắt đầu phiên (máy chủ)'));
    final snap = host.diagnosticsText();
    for (final want in ['Vai trò: máy chủ', 'trạng thái: connected', 'Độ trễ', 'Âm thanh:', 'Pin:', 'Internet:']) {
      expect(snap, contains(want), reason: want);
    }
    expect(guest.diagnosticsText(), contains('máy khách'));
    // Hai máy giả ghi chung một thư mục: chỉ đúng phiên máy chủ (file máy khách có thể mới hơn vài ms)
    final f = await buildLogBundle(LogBundleOptions(
        logDir: logs.path,
        outDir: out.path,
        sessionSnapshot: snap,
        settings: host.settings,
        sessionFile: File(path).uri.pathSegments.last));
    expect(f.readAsStringSync(), contains('Bắt đầu phiên (máy chủ)'));
    await guest.stop();
    await host.stop();
  });
}
