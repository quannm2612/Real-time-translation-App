// 5.41 – gửi nhật ký theo ngày / khoảng ngày; giữ nhật ký 14 ngày (ít nhất 10, tối đa 100 phiên).
import 'dart:io';

import 'package:kovi_talk/diagnostics/log_bundle.dart';
import 'package:kovi_talk/diagnostics/session_logs.dart';
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  late Directory logs;
  String two(int n) => n.toString().padLeft(2, '0');
  String iso(DateTime t) => '${t.year}-${two(t.month)}-${two(t.day)}T${two(t.hour)}-${two(t.minute)}-${two(t.second)}';
  String compact(DateTime t) => '${t.year}${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}${two(t.second)}';

  void write(String name, String text, DateTime at) =>
      File('${logs.path}/$name')
        ..writeAsStringSync(text)
        ..setLastModifiedSync(at);

  void session(String id, DateTime start, {int minutes = 30}) {
    final end = start.add(Duration(minutes: minutes));
    write('su_kien_may_chu_${iso(start)}.txt', 'PHIEN-$id.\n', end);
    write('session_${compact(start)}.md', 'LOI-NOI-$id.\n', end);
    write('metrics_${iso(start)}.jsonl', 'DO-TRE-$id.\n', end);
  }

  Future<String> bundle(DateTime from, {DateTime? to, bool talk = false, int? maxBytes, String? logcat}) async {
    final f = await buildLogBundle(LogBundleOptions(
      logDir: logs.path,
      outDir: '${tmp.path}/share',
      device: const {'model': 'SM-G780G'},
      fromDay: from,
      toDay: to,
      includeConversation: talk,
      maxBytes: maxBytes,
      logcat: logcat,
      sessionSnapshot: 'DANG-CHAY',
      now: DateTime(2026, 12, 24, 20),
    ));
    return '${f.uri.pathSegments.last}\n${f.readAsStringSync()}';
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kovi_541');
    logs = Directory('${tmp.path}/logs')..createSync();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  void sample() {
    session('22', DateTime(2026, 12, 22, 9));
    session('23', DateTime(2026, 12, 23, 9));
    session('DEM', DateTime(2026, 12, 23, 23, 50)); // tới 00:20 ngày 24
    session('24A', DateTime(2026, 12, 24, 8));
    session('24B', DateTime(2026, 12, 24, 18));
    write('ly_do_app_tat.txt', '2026-12-22 10:00:00  TAT-22\n2026-12-24 12:00:00  TAT-24\n', DateTime(2026, 12, 24, 12));
    write('crash_2026-12-23_12-00-00.txt', 'CRASH-23', DateTime(2026, 12, 23, 12));
    write('loi_app.txt', '2026-12-24T07:00:00.000 [nền] DART-24\n\n2026-12-23T07:00:00.000 [nền] DART-23\n\n', DateTime(2026, 12, 24, 7));
  }

  void check(String t, List<String> has, List<String> no) {
    for (final x in has) {
      expect(t, contains(x), reason: x);
    }
    for (final x in no) {
      expect(t, isNot(contains(x)), reason: x);
    }
  }

  test('một ngày: mọi phiên của ngày đó (kể cả phiên qua nửa đêm), lỗi ngoài phiên cũng có, ngày khác thì không', () async {
    sample();
    final t = await bundle(DateTime(2026, 12, 24, 15), logcat: '12-24 07:00:00.000 I/flutter (1): CAT-24\n12-22 09:00:00.000 I/flutter (1): CAT-22\n');
    check(t, ['PHIEN-24A.', 'PHIEN-24B.', 'PHIEN-DEM.', 'TAT-24', 'DART-24', 'CAT-24', 'DANG-CHAY', 'ngay_24-12_luc_', '24/12 – 3 phiên'],
        ['PHIEN-22.', 'PHIEN-23.', 'TAT-22', 'CRASH-23', 'DART-23', 'CAT-22', 'LOI-NOI', 'DO-TRE']);
  });

  test('khoảng ngày: tính cả hai đầu, hội thoại đi đúng phiên', () async {
    sample();
    final t = await bundle(DateTime(2026, 12, 22), to: DateTime(2026, 12, 23), talk: true);
    check(t, ['PHIEN-22.', 'PHIEN-23.', 'PHIEN-DEM.', 'LOI-NOI-22.', 'LOI-NOI-23.', 'LOI-NOI-DEM.', 'DO-TRE-23.', 'TAT-22', 'CRASH-23', 'DART-23', 'ngay_22-12_den_23-12'],
        ['PHIEN-24A.', 'PHIEN-24B.', 'LOI-NOI-24', 'TAT-24', 'DANG-CHAY']);
    // Mới nhất trước, hội thoại nằm ngay sau nhật ký của phiên mình
    final order = ['PHIEN-DEM.', 'LOI-NOI-DEM.', 'PHIEN-23.', 'LOI-NOI-23.', 'PHIEN-22.', 'LOI-NOI-22.'].map(t.indexOf).toList();
    expect(order, [...order]..sort());
  });

  test('ngày không có phiên: vẫn ra file, nói rõ là không có', () async {
    sample();
    final t = await bundle(DateTime(2026, 12, 20));
    check(t, ['20/12 – 0 phiên', '(không có phiên nào)'], ['PHIEN-', 'TAT-', 'DANG-CHAY']);
  });

  test('file quá lớn: giữ phiên mới, bỏ phiên cũ và ghi rõ chỗ bỏ', () async {
    for (var h = 8; h < 14; h++) {
      session('$h', DateTime(2026, 12, 24, h));
      File('${logs.path}/su_kien_may_chu_${iso(DateTime(2026, 12, 24, h))}.txt')
        ..writeAsStringSync('PHIEN-$h.\n${'x' * 4000}\n')
        ..setLastModifiedSync(DateTime(2026, 12, 24, h, 30));
    }
    final t = await bundle(DateTime(2026, 12, 24), maxBytes: 16000);
    check(t, ['PHIEN-13.', 'PHIEN-12.', 'bỏ – file đã quá lớn'], ['PHIEN-8.']);
  });

  test('danh sách ngày có phiên: mới nhất trước, không trùng', () {
    sample();
    expect(sessionDays(listSessionLogs(logs.path)), [DateTime(2026, 12, 24), DateTime(2026, 12, 23), DateTime(2026, 12, 22)]);
  });

  test('giữ 14 ngày: một ngày 25 phiên vẫn còn đủ, phiên quá 14 ngày bị xóa cùng file đi kèm (cả mẫu .ogg)', () {
    session('CU', DateTime(2026, 12, 10, 9));
    write('mau_doi_tac_${iso(DateTime(2026, 12, 10, 9, 5))}.ogg', 'x', DateTime(2026, 12, 10, 9, 5));
    session('GIU', DateTime(2026, 12, 11, 9));
    for (var i = 0; i < 25; i++) {
      session('$i', DateTime(2026, 12, 24, 0, i * 40), minutes: 20);
    }
    pruneSessionLogs(logs.path, now: DateTime(2026, 12, 24, 20));
    final left = listSessionLogs(logs.path);
    expect(left, hasLength(26));
    expect(left.last.start, DateTime(2026, 12, 11, 9));
    expect(logs.listSync().where((f) => f.path.contains('2026-12-10') || f.path.contains('20261210')), isEmpty);
  });

  test('tối đa 100 phiên', () {
    for (var i = 0; i < 105; i++) {
      session('$i', DateTime(2026, 12, 23, 0, i * 10), minutes: 5);
    }
    pruneSessionLogs(logs.path, now: DateTime(2026, 12, 24, 20));
    expect(listSessionLogs(logs.path), hasLength(100));
  });
}
