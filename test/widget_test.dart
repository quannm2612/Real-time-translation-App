import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovi_talk/l10n/l10n.dart';
import 'package:kovi_talk/l10n/ui_lang_store.dart';
import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/link/protocol.dart' show PairingInfo;
import 'package:kovi_talk/main.dart';
import 'package:kovi_talk/screens/session_screen.dart';
import 'package:kovi_talk/screens/settings_screen.dart';
import 'package:kovi_talk/screens/setup_screens.dart';
import 'package:kovi_talk/settings/app_settings.dart';
import 'package:kovi_talk/ui/kovi_theme.dart';
import 'package:kovi_talk/ui/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

final RegExp _vietnamese = RegExp('[ăâđêôơưàáảãạằắẳẵặầấẩẫậèéẻẽẹềếểễệìíỉĩịòóỏõọồốổỗộờớởỡợùúủũụừứửữựỳýỷỹỵĐ]');

/// Chữ tiếng Việt còn sót trên màn hình (trừ tên ngôn ngữ ở nút chọn).
List<String> leftovers(WidgetTester tester) => [
      for (final t in tester.widgetList<RichText>(find.byType(RichText, skipOffstage: false)))
        if (_vietnamese.hasMatch(t.text.toPlainText())) t.text.toPlainText(),
    ]..removeWhere((t) => t == 'Tiếng Việt' || t == 'Cả hai\n둘 다' || t.contains(' – ') && t.contains('(친구)') || t.startsWith('mình – ') || t.startsWith('tao – '));

void smallPhone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360 * 3, 640 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

/// Các lệnh gọi Android không có trong test: chờ hết hạn.
Future<void> settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(seconds: 4));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });
  tearDown(() => uiLang = UiLang.vi);

  testWidgets('Màn hình đầu: một câu hỏi, hai lựa chọn; đổi ngôn ngữ ngay và được nhớ', (tester) async {
    smallPhone(tester);
    await tester.pumpWidget(const KoviApp());
    await settle(tester);
    expect(find.text('Một điện thoại'), findsOneWidget);
    expect(find.text('Hai điện thoại'), findsOneWidget);
    await tester.tap(find.text('한국어'));
    await settle(tester);
    expect(find.text('한 대'), findsOneWidget);
    expect(leftovers(tester), isEmpty);
    await tester.tap(find.text('Cả hai\n둘 다'));
    await settle(tester);
    expect(find.text('Một điện thoại · 한 대'), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getString('uiLanguage'), 'both');
    uiLang = UiLang.vi;
    await loadUiLang('vi');
    expect(uiLang, UiLang.both);
  });

  test('lần đầu mở app: điện thoại tiếng Hàn → tiếng Hàn, còn lại → tiếng Việt', () async {
    await loadUiLang('ko');
    expect(uiLang, UiLang.ko);
    await loadUiLang('en');
    expect(uiLang, UiLang.vi);
  });

  testWidgets('Đi hết các màn hình chuẩn bị', (tester) async {
    smallPhone(tester);
    await tester.pumpWidget(const KoviApp());
    await settle(tester);
    await tester.tap(find.text('Một điện thoại'));
    await settle(tester);
    expect(find.text('Tự động'), findsOneWidget);
    expect(find.text('Nhập API key'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Chỉ hiện chữ'), 120, scrollable: find.byType(Scrollable).first);
    await tester.pump();
    await tester.tap(find.text('Chỉ hiện chữ'));
    await tester.pump();
    expect((await SharedPreferences.getInstance()).getBool('soloSpeak'), isFalse);
    await tester.tap(find.text('Bắt đầu')); // thiếu API key → tới thẳng chỗ nhập
    await settle(tester);
    expect(tester.getCenter(find.text('Soniox (nhận dạng giọng nói)')).dy, inInclusiveRange(60, 640));
    await tester.pageBack();
    await settle(tester);
    await tester.pageBack();
    await settle(tester);
    await tester.tap(find.text('Hai điện thoại'));
    await settle(tester);
    await tester.tap(find.text('Máy chủ'));
    await settle(tester);
    expect(find.text('Tạo mã QR'), findsOneWidget);
    await tester.tap(find.text('Tạo mã QR')); // chưa có Điểm phát → tới chỗ nhập
    await settle(tester);
    expect(find.text('Kết nối hai máy'), findsOneWidget);
    await tester.pageBack();
    await settle(tester);
    await tester.pageBack();
    await settle(tester);
    await tester.tap(find.text('Máy khách'));
    await settle(tester);
    expect(find.text('Quét mã QR'), findsOneWidget);
  });

  testWidgets('Mở nhanh máy chủ: chỉ hiện khi đã từng làm máy chủ và đủ API key + Điểm phát', (tester) async {
    smallPhone(tester);
    const pairing = '{"code":"ABC123","secret":"0123456789abcdef"}';
    SharedPreferences.setMockInitialValues({'tetherSsid': 'Galaxy S20'});
    FlutterSecureStorage.setMockInitialValues({'hostPairingV1': pairing, 'tetherPassword': 'matkhau123'});
    await tester.pumpWidget(const KoviApp());
    await settle(tester);
    expect(find.text('Mở nhanh máy chủ'), findsNothing); // thiếu API key

    await tester.pumpWidget(const SizedBox());
    FlutterSecureStorage.setMockInitialValues({
      'hostPairingV1': pairing,
      'tetherPassword': 'matkhau123',
      'sonioxKey': 'k',
      'anthropicKey': 'k',
    });
    for (final lang in UiLang.values) {
      uiLang = lang;
      await tester.pumpWidget(KoviApp(key: ValueKey(lang)));
      await settle(tester);
      expect(find.textContaining(lang == UiLang.ko ? '호스트 바로 시작' : 'Mở nhanh máy chủ'), findsOneWidget);
      expect(find.textContaining('Galaxy S20'), findsOneWidget);
      if (lang == UiLang.ko) expect(leftovers(tester), isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }

    uiLang = UiLang.vi;
    FlutterSecureStorage.setMockInitialValues({'tetherPassword': 'matkhau123', 'sonioxKey': 'k', 'anthropicKey': 'k'});
    await tester.pumpWidget(const KoviApp(key: ValueKey('chưa ghép đôi')));
    await settle(tester);
    expect(find.text('Mở nhanh máy chủ'), findsNothing);
  });

  testWidgets('Thông báo rút gọn: câu Việt dài không che mất câu Hàn', (tester) async {
    smallPhone(tester);
    final long = 'Câu tiếng Việt rất dài ' * 12;
    await tester.pumpWidget(MaterialApp(
        theme: koviTheme(Brightness.light),
        home: Scaffold(body: Notice(level: NoticeLevel.error, title: '$long\n한국어 문장', maxLines: 2))));
    expect(find.text('한국어 문장'), findsOneWidget);
    expect(tester.getSize(find.text(long)).height, lessThan(50));
  });

  for (final lang in UiLang.values) {
    testWidgets('Không tràn chữ, không sót tiếng Việt: ${lang.name}', (tester) async {
      for (final name in ['mic', 'tts_events', 'audio_events', 'wifi_events']) {
        tester.binding.defaultBinaryMessenger
            .setMockStreamHandler(EventChannel('kovi/$name'), MockStreamHandler.inline(onListen: (_, _) {}));
      }
      smallPhone(tester);
      uiLang = lang;
      final screens = <Widget>[
        const SoloSetupScreen(),
        const RoleScreen(),
        const HostSetupScreen(),
        const GuestSetupScreen(),
        SettingsScreen(settings: AppSettings()),
        SessionScreen(session: LinkSession.host(AppSettings())),
        SessionScreen(session: LinkSession.host(AppSettings())..localStatus['mic_wait'] = 'x'),
        SessionScreen(
            session: LinkSession.guest(const PairingInfo(
                ssid: 'X', passphrase: '12345678', security: 'wpa2', hostIp: null, port: 1,
                secret: '0123456789abcdef', code: 'ABCDEF', mode: 'tether'))),
      ];
      for (final screen in screens) {
        await tester.pumpWidget(MaterialApp(key: UniqueKey(), theme: koviTheme(Brightness.light), home: screen));
        await settle(tester);
        expect(tester.takeException(), isNull, reason: '$screen');
        expect(find.byType(Text).evaluate().length, greaterThan(3), reason: '$screen còn trống');
        if (lang == UiLang.ko) expect(leftovers(tester), isEmpty, reason: '$screen');
        if (screen is SessionScreen && screen.session.waitingForHeadset) {
          expect(find.textContaining(lang == UiLang.ko ? '이 기기 마이크 사용' : 'Dùng micro máy này'), findsOneWidget);
          expect(find.textContaining(lang == UiLang.ko ? '듣는 중' : 'cứ nói tự nhiên'), findsNothing);
        }
        if (screen is SessionScreen && !screen.session.isHost) {
          expect(find.textContaining(lang == UiLang.ko ? '다시 연결' : 'Nối lại'), findsWidgets, reason: 'nút Nối lại (5.36)');
        }
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 60));
    });
  }
}
