import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovi_talk/l10n/l10n.dart';
import 'package:kovi_talk/link/solo_session.dart';
import 'package:kovi_talk/screens/solo_screen.dart';
import 'package:kovi_talk/settings/app_settings.dart';
import 'package:kovi_talk/stt/stt_source.dart';
import 'package:kovi_talk/ui/kovi_theme.dart';
import 'package:translator_core/translator_core.dart';

class _SilentStt implements SttSource {
  @override
  Stream<SttToken> get tokens => const Stream.empty();
  @override
  Stream<String> get status => const Stream.empty();
  @override
  void start() {}
  @override
  void sendAudio(Uint8List pcm) {}
  @override
  void finalize() {}
  @override
  Future<void> stop() async {}
}

void main() {
  testWidgets('Một máy: chạm = mở lượt, chạm lại = hết lượt; giữ rồi buông = hết lượt', (tester) async {
    for (final name in ['mic', 'tts_events', 'audio_events', 'wifi_events']) {
      tester.binding.defaultBinaryMessenger
          .setMockStreamHandler(EventChannel('kovi/$name'), MockStreamHandler.inline(onListen: (_, _) {}));
    }
    tester.view.physicalSize = const Size(360 * 3, 640 * 3); // điện thoại nhỏ: không được tràn
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final s = SoloSession(AppSettings(), sttFactory: (_, _) => _SilentStt());
    await tester.pumpWidget(MaterialApp(theme: koviTheme(Brightness.light), home: SoloScreen(session: s)));
    final vi = find.text('Bấm để nói tiếng Việt');
    final ko = find.text('눌러서 한국어로 말하기');
    expect(vi, findsOneWidget);
    expect(ko, findsOneWidget);

    await tester.tap(vi);
    await tester.pump();
    expect(s.active, 'host');
    await tester.tap(find.text('상대방이 말하는 중…')); // nửa quay ngược: vẫn bấm được, giành lượt
    await tester.pump();
    expect(s.active, 'guest');
    await tester.tap(find.textContaining('듣는 중'));
    await tester.pump();
    expect(s.active, isNull);

    final g = await tester.startGesture(tester.getCenter(vi));
    await tester.pump();
    expect(s.active, 'host');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
    await g.up();
    await tester.pump();
    expect(s.active, isNull);

    tester.view.physicalSize = const Size(640 * 3, 360 * 3);
    await tester.pump();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30)); // hết hạn chờ các lệnh Android (không có trong test)
  });

  for (final lang in UiLang.values) {
    testWidgets('Tự động: không có nút nói, có trạng thái + Tạm dừng, không tràn chữ (${lang.name})', (tester) async {
      for (final name in ['mic', 'tts_events', 'audio_events', 'wifi_events']) {
        tester.binding.defaultBinaryMessenger
            .setMockStreamHandler(EventChannel('kovi/$name'), MockStreamHandler.inline(onListen: (_, _) {}));
      }
      tester.view.physicalSize = const Size(360 * 3, 640 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      uiLang = lang;
      addTearDown(() => uiLang = UiLang.vi);
      final s = SoloSession(AppSettings(), auto: true, sttFactory: (_, _) => _SilentStt());
      await tester.pumpWidget(MaterialApp(theme: koviTheme(Brightness.light), home: SoloScreen(session: s)));
      expect(find.text('Bấm để nói tiếng Việt'), findsNothing);
      // Mỗi nửa luôn bằng tiếng của người ngồi đó, bất kể ngôn ngữ hiển thị
      expect(find.textContaining('Cứ nói tiếng Việt'), findsOneWidget);
      expect(find.textContaining('한국어로 편하게'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.pause_rounded));
      await tester.pump();
      expect(s.paused, isTrue);
      await tester.tap(find.textContaining('눌러서 계속')); // người ngồi đối diện cũng bấm tiếp tục được
      await tester.pump();
      expect(s.paused, isFalse);
      await tester.tap(find.byIcon(Icons.volume_up_rounded));
      await tester.pump();
      expect(s.speakEnabled, isFalse);
      expect(tester.takeException(), isNull);
      tester.view.physicalSize = const Size(640 * 3, 360 * 3);
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(seconds: 10)); // hết hạn chờ lần lượt của các lệnh Android
      }
    });
  }
}
