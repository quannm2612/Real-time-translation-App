// Hộp thoại "Gửi nhật ký lỗi" (5.41): gửi một phiên hoặc mọi phiên trong khoảng ngày.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovi_talk/l10n/l10n.dart';
import 'package:kovi_talk/screens/send_log.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show leftovers, smallPhone;

void main() {
  late Directory tmp;
  final shared = <String>[];

  void session(String stamp, DateTime end) => File('${tmp.path}/logs/su_kien_may_chu_$stamp.txt')
    ..writeAsStringSync('PHIEN $stamp\n')
    ..setLastModifiedSync(end);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    shared.clear();
    tmp = Directory.systemTemp.createTempSync('kovi_send');
    Directory('${tmp.path}/logs').createSync();
    session('2026-12-22T09-00-00', DateTime(2026, 12, 22, 9, 30));
    session('2026-12-23T09-00-00', DateTime(2026, 12, 23, 9, 30));
    session('2026-12-24T09-00-00', DateTime(2026, 12, 24, 9, 30));
    session('2026-12-24T18-00-00', DateTime(2026, 12, 24, 18, 30));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('kovi/native'), (call) async {
      switch (call.method) {
        case 'logDir':
          return '${tmp.path}/logs';
        case 'shareDir':
          return '${tmp.path}/share';
        case 'shareFile':
          shared.add((call.arguments as Map)['path'] as String);
          return true;
      }
      return null;
    });
  });
  tearDown(() {
    uiLang = UiLang.vi;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {} // Windows: file vừa ghi còn bị giữ một lúc
  });

  Future<void> open(WidgetTester tester) async {
    smallPhone(tester);
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (c) => TextButton(onPressed: () => showSendLogDialog(c), child: const Text('mo')))));
    await tester.tap(find.text('mo'));
    await tester.pumpAndSettle();
  }

  Future<String> send(WidgetTester tester) async {
    await tester.runAsync(() async {
      await tester.tap(find.byIcon(Icons.send));
      for (var i = 0; i < 100 && shared.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    await tester.pumpAndSettle();
    return File(shared.single).readAsStringSync();
  }

  Future<void> pick(WidgetTester tester, int box, String day) async {
    await tester.ensureVisible(find.byType(DropdownButton<DateTime>).at(box)); // màn hình nhỏ: phải cuộn
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<DateTime>).at(box));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining(day).last);
    await tester.pumpAndSettle();
  }

  testWidgets('Theo ngày: mặc định ngày gần nhất, gửi đủ phiên của ngày đó', (tester) async {
    await open(tester);
    await tester.tap(find.text('Theo ngày'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Sẽ gửi 2 phiên'), findsOneWidget);
    final t = await send(tester);
    expect(t, contains('PHIEN 2026-12-24T09'));
    expect(t, contains('PHIEN 2026-12-24T18'));
    expect(t, isNot(contains('PHIEN 2026-12-23')));
  });

  testWidgets('Khoảng ngày: chọn từ 22 đến 23; chọn ngược thì ô kia tự chỉnh theo', (tester) async {
    await open(tester);
    await tester.tap(find.text('Theo ngày'));
    await tester.pumpAndSettle();
    await pick(tester, 0, '22/12');
    expect(find.textContaining('Sẽ gửi 4 phiên'), findsOneWidget);
    await pick(tester, 1, '23/12');
    expect(find.textContaining('Sẽ gửi 2 phiên'), findsOneWidget);
    await pick(tester, 0, '24/12'); // sau "đến ngày" → cả hai ô thành 24/12
    expect(find.textContaining('24/12 · 2 phiên'), findsNWidgets(2));
    await pick(tester, 1, '22/12'); // trước "từ ngày" → cả hai ô thành 22/12
    expect(find.textContaining('Sẽ gửi 1 phiên'), findsOneWidget);
    await pick(tester, 1, '23/12');
    final t = await send(tester);
    expect(t, contains('PHIEN 2026-12-22'));
    expect(t, contains('PHIEN 2026-12-23'));
    expect(t, isNot(contains('PHIEN 2026-12-24')));
  });

  testWidgets('Một phiên: vẫn như cũ', (tester) async {
    await open(tester);
    final t = await send(tester);
    expect(t, contains('PHIEN 2026-12-24T18'));
    expect(t, isNot(contains('PHIEN 2026-12-24T09')));
  });

  for (final lang in UiLang.values) {
    testWidgets('Không tràn chữ, không sót tiếng Việt: ${lang.name}', (tester) async {
      uiLang = lang;
      await open(tester);
      final byDay = find.textContaining(lang == UiLang.ko ? '날짜별' : 'Theo ngày');
      await tester.ensureVisible(byDay);
      await tester.pumpAndSettle();
      await tester.tap(byDay);
      await tester.pumpAndSettle();
      expect(find.byType(DropdownButton<DateTime>), findsNWidgets(2));
      expect(tester.takeException(), isNull);
      if (lang == UiLang.ko) expect(leftovers(tester), isEmpty);
    });
  }
}
