// BẢN 5.45: mỗi bên chọn riêng có nghe thêm tiếng Anh hay không.
import 'package:kovi_talk/pipeline/caption.dart';
import 'package:kovi_talk/pipeline/host_pipeline.dart';
import 'package:kovi_talk/settings/app_settings.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:test/test.dart';

import 'soniox_resilience_test.dart' show waitFor;
import 'stt_translation_test.dart' show FakeStt;
import 'v529_test.dart' show Recorder;

void main() {
  HostPipeline make(AppSettings s, {bool auto = false}) => HostPipeline(
        settings: s,
        onCaption: (_) {},
        onLive: (a, b) {},
        onChanged: () {},
        autoLanguage: auto,
      );

  test('mặc định: máy chủ Việt + Anh, máy khách chỉ Hàn; đổi riêng từng bên được', () {
    final a = make(AppSettings());
    expect(a.languageHintsFor('host'), ['vi', 'en']);
    expect(a.languageHintsFor('guest'), ['ko']);
    final b = make(AppSettings(recognizeEnglish: false, guestEnglish: true));
    expect(b.languageHintsFor('host'), ['vi']);
    expect(b.languageHintsFor('guest'), ['ko', 'en']);
  });

  test('một máy tự động: vẫn gợi ý cả hai tiếng, tiếng Anh theo lựa chọn của máy chủ', () {
    expect(make(AppSettings(), auto: true).languageHintsFor('host'), ['vi', 'ko', 'en']);
  });

  test('câu tiếng Anh: máy chủ được dịch, máy khách bị bỏ; từ tiếng Anh chêm trong câu Hàn vẫn dịch', () async {
    final stt = {'host': FakeStt(), 'guest': FakeStt()};
    final model = Recorder();
    final seen = <String, Caption>{};
    final p = HostPipeline(
      settings: AppSettings(),
      onCaption: (c) => seen[c.id] = c,
      onLive: (a, b) {},
      onChanged: () {},
      sttFactory: (speaker, _) => stt[speaker]!,
      routerOverride: TranslationRouter(primary: model),
    )..start();
    stt['guest']!
      ..say('I know I see you there.', 'en')
      ..end();
    stt['guest']!
      ..say('오늘 ', 'ko')
      ..say('meeting ', 'en')
      ..say('있어.', 'ko')
      ..end();
    stt['host']!
      ..say('Let us go to the beach.', 'en')
      ..end();
    await waitFor(() => model.messages.length == 2);
    final all = model.messages.join('\n');
    expect(all, allOf(contains('meeting'), contains('beach'), isNot(contains('I see you'))));
    expect(seen.values.where((c) => c.ignoreReason == 'other_language').single.speaker, 'guest');
    await p.stop();
  });
}
