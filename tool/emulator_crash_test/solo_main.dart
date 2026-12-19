// CHẾ ĐỘ MỘT MÁY trên máy ảo: màn hình, micro, loa, giọng đọc thật; Soniox giả chạy trên máy tính
// (fake_soniox_server.dart 8765), model dịch giả.
//
//   dart run tool/emulator_crash_test/fake_soniox_server.dart 8765
//   flutter build apk --debug -t tool/emulator_crash_test/solo_main.dart
//   adb install -r -g build/app/outputs/flutter-apk/app-debug.apk
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:kovi_talk/l10n/l10n.dart';
import 'package:kovi_talk/link/solo_session.dart';
import 'package:kovi_talk/main.dart' show KoviApp;
import 'package:kovi_talk/native/native_bridge.dart';
import 'package:kovi_talk/screens/solo_screen.dart';
import 'package:kovi_talk/settings/app_settings.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:kovi_talk/translation/model_translators.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:kovi_talk/ui/kovi_theme.dart';
import 'package:translator_core/translator_core.dart' show TranslationOutput;

class _FakeTranslator implements ModelTranslator {
  @override
  String get provider => 'anthropic';
  @override
  String get model => 'gia';
  @override
  String get displayName => 'Giả';
  @override
  TranslationCall start(String userMessage, {void Function(String text)? onPartial}) {
    final src = RegExp(r'<text>([\s\S]*?)</text>').firstMatch(userMessage)?.group(1) ?? '';
    final text = RegExp('[가-힣]').hasMatch(src) ? 'Xin chào, rất vui được gặp bạn' : '안녕하세요, 만나서 반가워요';
    return TranslationCall(
        Future.value(),
        Future.delayed(const Duration(milliseconds: 600), () => TranslationOutput(text: text, latencyMs: 600)),
        () {});
  }

  @override
  Future<List<ModelInfo>> listModels() async => const [];
  @override
  void close() {}
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(MaterialApp(theme: koviTheme(Brightness.light), debugShowCheckedModeBanner: false, home: const _Home()));
}

class _Home extends StatelessWidget {
  const _Home();

  Future<void> _open(BuildContext context, {required bool auto, bool speak = true, bool soniox = false}) async {
    final s = SoloSession(
      AppSettings(primaryProvider: soniox ? 'soniox' : 'anthropic'),
      auto: auto,
      speakEnabled: speak,
      sttFactory: (speaker, own) => SonioxStream(
        apiKey: 'gia',
        label: speaker,
        startRequest: buildSonioxStartRequest(
            languageHints: auto ? ['vi', 'ko'] : [own, 'en'],
            translation: soniox ? sonioxTranslationConfig(target: auto ? null : (own == 'vi' ? 'ko' : 'vi')) : null),
        url: 'ws://10.0.2.2:8765',
      ),
      routerOverride: TranslationRouter(primary: _FakeTranslator()),
    );
    var printed = 0;
    final shown = <String>{};
    var state = '';
    final t = Timer.periodic(const Duration(milliseconds: 200), (_) {
      for (; printed < s.events.length; printed++) {
        debugPrint('SOLO|${s.events[printed]}');
      }
      for (final c in s.captions) {
        if (c.isFinal && shown.add(c.id)) debugPrint('SOLO|CAP|${c.modelName}|${c.sourceText} → ${c.translatedText}|${c.flags}');
      }
      final now = 'active=${s.active} reading=${s.reading} paused=${s.paused} speaking=${s.speakingId != null} captions=${s.captions.length} problems=${s.problems}';
      if (now != state) debugPrint('SOLO|STATE|${state = now}');
    });
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SoloScreen(session: s)));
    await s.stop();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    t.cancel();
    debugPrint('SOLO|STOPPED');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      body: SafeArea(
          child: ListView(children: [
        for (final lang in UiLang.values)
          FilledButton(onPressed: () => uiLang = lang, child: Text('NN ${lang.name}')),
        FilledButton(onPressed: () => _open(context, auto: true), child: const Text('TU DONG LOA')),
        FilledButton(onPressed: () => _open(context, auto: true, speak: false), child: const Text('TU DONG CHU')),
        FilledButton(onPressed: () => _open(context, auto: false), child: const Text('BAM NUT')),
        FilledButton(onPressed: () => _open(context, auto: true, soniox: true), child: const Text('SONIOX DICH')),
        FilledButton(
          // Ép chế độ âm thanh nhẹ bằng Opus (bộ mã hóa MediaCodec thật); Soniox giả lưu Ogg ra file để giải mã thử
          onPressed: () {
            SonioxStream.opusFactory = NativeOpusEncoder.create;
            SonioxStream.weakLagMs = -1;
            SonioxStream.normalRetryAfter = const Duration(hours: 1);
            _open(context, auto: true, speak: false);
          },
          child: const Text('OPUS'),
        ),
        FilledButton(onPressed: () => runApp(const KoviApp()), child: const Text('APP THAT')),
      ])));
}
