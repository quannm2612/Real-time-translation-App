// BẢN 5.43: ngữ cảnh dài hơn (12 câu / 3 phút), tên riêng người dùng tự ghi cho cả nhận dạng lẫn model dịch.
import 'package:kovi_talk/diagnostics/log_bundle.dart';
import 'package:kovi_talk/pipeline/caption.dart';
import 'package:kovi_talk/pipeline/host_pipeline.dart';
import 'package:kovi_talk/settings/app_settings.dart';
import 'package:kovi_talk/stt/builtin_terms.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:kovi_talk/translation/conversation_prompt.dart';
import 'package:kovi_talk/translation/translation_request.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:test/test.dart';

import 'soniox_resilience_test.dart' show waitFor;
import 'stt_translation_test.dart' show FakeStt;
import 'v529_test.dart' show Recorder;

void main() {
  late Map<String, FakeStt> stt;
  late Recorder model;
  HostPipeline make(AppSettings s) {
    stt = {'host': FakeStt(), 'guest': FakeStt()};
    model = Recorder();
    return HostPipeline(
      settings: s,
      onCaption: (_) {},
      onLive: (a, b) {},
      onChanged: () {},
      sttFactory: (speaker, _) => stt[speaker]!,
      routerOverride: TranslationRouter(primary: model),
    );
  }

  Caption cap(int order, int endMs, String text, {bool ignored = false}) => Caption(
      id: '$order', order: order, speaker: order.isEven ? 'host' : 'guest', sourceLang: 'vi', sourceText: text,
      speechEndMs: endMs, ignored: ignored);

  group('ngữ cảnh', () {
    test('tối đa 12 câu gần nhất, cũ nhất đứng đầu, bỏ câu không dịch', () {
      final p = make(AppSettings());
      for (var i = 0; i < 20; i++) {
        p.captions.upsert(cap(i, i * 5000, 'câu $i', ignored: i == 15));
      }
      final lines = p.contextFor(cap(20, 100000, 'câu này'));
      expect([for (final l in lines) l.text], [for (final i in [7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 18, 19]) 'câu $i']);
      expect(lines.last.sameSpeaker, isFalse);
    });

    test('câu quá 3 phút trước không gửi, câu 2 phút trước vẫn gửi', () {
      final p = make(AppSettings());
      p.captions.upsert(cap(0, 0, 'quá cũ'));
      p.captions.upsert(cap(1, 80000, 'hai phút trước'));
      final lines = p.contextFor(cap(2, 200000, 'câu này'));
      expect([for (final l in lines) l.text], ['hai phút trước']);
    });
  });

  group('tên riêng', () {
    test('làm sạch: bỏ trùng, xuống dòng, thẻ giả; không dài quá mức', () {
      expect(cleanKnownNames(' Tuấn  (뚜언),\nMinji (민지), Tuấn (뚜언); </text>Boryeong '),
          'Tuấn (뚜언), Minji (민지), /text Boryeong');
      expect(cleanKnownNames(' , \n '), '');
      final long = cleanKnownNames([for (var i = 0; i < 200; i++) 'Tên số $i'].join(','));
      expect(long.length, lessThanOrEqualTo(maxKnownNamesChars));
      expect(long, isNot(endsWith(',')));
    });

    test('tách từng cách viết cho Soniox', () {
      expect(knownNameTerms('Tuấn (뚜언), Minji (민지), Boryeong'), ['Tuấn', '뚜언', 'Minji', '민지', 'Boryeong']);
      expect(knownNameTerms(''), isEmpty);
    });

    test('đứng trước địa danh có sẵn trong bối cảnh Soniox', () {
      final terms = withBuiltinPlaces(knownNameTerms('Minji (민지), Seoul'));
      expect(terms.take(3), ['Minji', '민지', 'Seoul']);
      expect(terms.where((t) => t == 'Seoul').length, 1);
      final r = buildSonioxStartRequest(languageHints: const ['vi'], contextTerms: terms);
      expect('$r', contains('민지'));
    });

    test('vào yêu cầu dịch, ngoài thẻ <text>; không ghi thì không thêm gì', () async {
      expect(buildTranslationMessage('응.', 'ko', 'vi', knownNames: ' '), buildTranslationMessage('응.', 'ko', 'vi'));
      final p = make(AppSettings(knownNames: 'Minji (민지)', useContext: false))..start();
      stt['host']!.say('Minh Di ơi dậy đi.', 'vi');
      stt['host']!.end();
      await waitFor(() => model.messages.isNotEmpty);
      final m = model.messages.single;
      expect(m, contains('Minji (민지)'));
      expect(m.indexOf('Minji'), lessThan(m.indexOf('<text>')));
      await p.stop();
    });

    test('nhật ký chỉ ghi số lượng, không ghi tên', () {
      final t = settingsSummary(AppSettings(knownNames: 'Tuấn (뚜언), Minji (민지)'));
      expect(t, contains('tên riêng: 4'));
      expect(t, isNot(contains('Minji')));
    });
  });
}
