// Bản 5.38: một tiếng nói lọt vào cả hai micro chỉ được dịch một lần; địa danh có sẵn; số kiểu Hàn, bớt báo nhầm số.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kovi_talk/pipeline/caption.dart';
import 'package:kovi_talk/pipeline/host_pipeline.dart';
import 'package:kovi_talk/settings/app_settings.dart';
import 'package:kovi_talk/stt/builtin_terms.dart';
import 'package:kovi_talk/translation/number_words.dart';
import 'package:kovi_talk/translation/translation_router.dart';

import 'stt_translation_test.dart' show FakeStt, FakeTranslator;

Future<void> settle([int ms = 60]) => Future<void>.delayed(Duration(milliseconds: ms));

Uint8List tone(int amplitude) {
  final d = ByteData(3200);
  for (var i = 0; i < 1600; i++) {
    d.setInt16(i * 2, i.isEven ? amplitude : -amplitude, Endian.little);
  }
  return d.buffer.asUint8List();
}

void main() {
  group('một tiếng nói lọt vào cả hai micro', () {
    late Map<String, FakeStt> stts;
    late List<Caption> captions;
    late List<String> events;
    late FakeTranslator translator;
    late HostPipeline p;

    void begin({Duration delay = const Duration(milliseconds: 300)}) {
      stts = {};
      captions = [];
      events = [];
      translator = FakeTranslator('t', reply: 'dịch', firstDelay: delay);
      p = HostPipeline(
        settings: AppSettings(),
        onCaption: captions.add,
        onLive: (_, __) {},
        onChanged: () {},
        onEvent: events.add,
        sttFactory: (speaker, own) => stts[speaker] = FakeStt(),
        routerOverride: TranslationRouter(primary: translator),
      )..start();
    }

    tearDown(() => p.stop());

    void levels(int host, int guest) {
      for (var i = 0; i < 5; i++) {
        p.addHostAudio(tone(host));
        p.addGuestAudio(tone(guest));
      }
    }

    void say(String mic, String text, String lang) {
      for (final w in text.split(' ')) {
        stts[mic]!.say(' $w', lang);
      }
      stts[mic]!.end();
    }

    Caption of(String mic) => {for (final c in captions) c.id: c}.values.lastWhere((c) => c.speaker == mic);

    test('máy thật 24/12: "안녕하세요" lọt vào micro máy chủ thành "I know I see you" → chỉ giữ câu tiếng Hàn', () async {
      begin();
      levels(8000, 8000); // to ngang nhau
      say('host', 'I know I see you.', 'en'); // câu nghe nhầm tới TRƯỚC, đã gửi đi dịch
      await settle();
      say('guest', '안녕하세요.', 'ko');
      await settle(600);
      expect(of('host').ignored, isTrue);
      expect(of('host').ignoreReason, 'crosstalk');
      expect(of('host').translatedText, isEmpty, reason: 'bản dịch về sau khi đã rút câu thì bỏ, không đọc');
      expect(of('guest').ignored, isFalse);
      expect(of('guest').translatedText, 'dịch');
      expect(events.single, contains('micro Tôi'));
    });

    test('câu nghe nhầm tới sau thì không gửi đi dịch', () async {
      begin();
      levels(8000, 8000);
      say('guest', '제가 밥을 먹어요.', 'ko');
      await settle();
      say('host', 'Take care, have a room of coil.', 'en');
      await settle(600);
      expect(of('host').ignored, isTrue);
      expect(of('guest').translatedText, 'dịch');
      expect(translator.calls, 1);
    });

    test('nghe nhầm thành tiếng của chính người đó, nhưng nhỏ hơn hẳn → bỏ', () async {
      begin();
      levels(1500, 12000);
      say('guest', '아, 제가 저녁에 밥을 먹었어요.', 'ko');
      say('host', 'À, cho nhóc kia have a room of cocktail.', 'vi');
      await settle(600);
      expect(of('host').ignored, isTrue);
      expect(of('guest').ignored, isFalse);
    });

    test('cùng câu tiếng Anh ở cả hai micro → chỉ giữ bên to hơn', () async {
      begin();
      levels(9000, 7500);
      say('guest', 'Understand, understand.', 'en');
      say('host', 'Understand, understand.', 'en');
      await settle(600);
      expect(of('host').ignored, isFalse);
      expect(of('guest').ignored, isTrue);
    });

    test('(5.39) máy chủ nói hẳn tiếng Anh, micro khách nghe lọt nhỏ hơn 4 dB thành tiếng Hàn → giữ câu tiếng Anh', () async {
      for (final hostFirst in [true, false]) {
        begin();
        levels(8000, 5000);
        if (hostFirst) say('host', 'I want to check out tomorrow.', 'en');
        say('guest', '아이 원 투 체크아웃.', 'ko');
        if (!hostFirst) say('host', 'I want to check out tomorrow.', 'en');
        await settle(600);
        expect(of('host').ignored, isFalse);
        expect(of('host').translatedText, 'dịch');
        expect(of('guest').ignored, isTrue);
        if (hostFirst) await p.stop();
      }
    });

    test('(5.39) nói tiếng Anh, chêm tiếng Anh khi người kia im → luôn được dịch', () async {
      begin();
      levels(8000, 300);
      say('host', 'Let me check the map first.', 'en');
      await settle(600);
      expect(of('host').translatedText, 'dịch');
      stts['host']!
        ..say('Anh', 'vi')
        ..say(' book', 'en')
        ..say(' vé', 'vi')
        ..say(' rồi.', 'vi')
        ..end();
      await settle(600);
      expect(of('host').sourceLang, 'vi');
      expect(of('host').translatedText, 'dịch');
    });

    test('hai người thật sự nói cùng lúc, to ngang nhau → dịch cả hai', () async {
      begin();
      levels(8000, 7000);
      say('guest', '오늘 저녁에 뭐 먹을까요?', 'ko');
      say('host', 'Mai mình đi đâu chơi nhỉ em?', 'vi');
      await settle(600);
      expect(of('host').translatedText, 'dịch');
      expect(of('guest').translatedText, 'dịch');
      expect(events, isEmpty);
    });

    test('"Ừ" và "네" cùng lúc, một người nói nhỏ → vẫn giữ cả hai', () async {
      begin();
      levels(1500, 12000);
      say('guest', '네.', 'ko');
      say('host', 'Ừ.', 'vi');
      await settle(600);
      expect(of('host').ignored, isFalse);
      expect(of('guest').ignored, isFalse);
    });

    test('trả lời ngay sau câu của người kia (không cùng lúc) → dịch cả hai', () async {
      begin();
      levels(8000, 8000);
      say('guest', '안녕하세요.', 'ko');
      await settle(700);
      say('host', 'Hello, nice to meet you.', 'en');
      await settle(600);
      expect(of('host').translatedText, 'dịch');
      expect(of('guest').translatedText, 'dịch');
    });

    test('câu kia đã dịch xong (đang đọc) thì không rút lại, cũng không đọc thêm câu nghe nhầm', () async {
      begin(delay: Duration.zero);
      levels(8000, 8000);
      say('host', 'I know I see you.', 'en');
      await settle(250);
      expect(of('host').isFinal, isTrue);
      say('guest', '안녕하세요.', 'ko');
      await settle(300);
      expect(of('host').ignored, isFalse);
      expect(of('guest').translatedText, 'dịch', reason: 'câu đúng thì vẫn phải được dịch');
    });
  });

  test('địa danh có sẵn, từ khóa của người dùng đứng trước, không trùng', () {
    final t = withBuiltinPlaces(['Chipkey', 'Daecheon']);
    expect(t.take(2), ['Chipkey', 'Daecheon']);
    expect(t.where((x) => x == 'Daecheon').length, 1);
    expect(t, containsAll(['대천', 'Icheon', '이천', 'Đà Nẵng']));
    expect(t.join().length, lessThan(1000));
  });

  test('số kiểu Việt trong bản tiếng Hàn → kiểu Hàn', () {
    expect(localThousands('1.322.400', '1 triệu 322.400', 'ko'), '1,322,400');
    expect(localThousands('18.400원이에요.', 'Hết 18.400 won.', 'ko'), '18,400원이에요.');
    expect(localThousands('키가 1.725미터예요', 'Cao 1,725 mét', 'ko'), '키가 1.725미터예요', reason: 'số thập phân giữ nguyên');
    expect(localThousands('버전 5.38', 'Bản 5.38', 'ko'), '버전 5.38');
    expect(localThousands('Hết 18.400 won.', '18,400원', 'vi'), 'Hết 18.400 won.');
  });

  test('hai lần báo nhầm "Con số không khớp" sáng 24/12; số sai thật vẫn báo', () {
    expect(checkNumbersSpoken('1 triệu 322.400.', 'vi', '1,322,400', 'ko').ok, isTrue);
    expect(checkNumbersSpoken('1 triệu 322.400.', 'vi', '132만 2,400', 'ko').ok, isTrue);
    expect(checkNumbersSpoken('khi 2 máy đã kết nối.', 'vi', '두 기기가 연결되면', 'ko').ok, isTrue);
    expect(checkNumbersSpoken('khi 2 máy đã kết nối.', 'vi', '세 기기가 연결되면', 'ko').ok, isFalse);
    expect(checkNumbersSpoken('1 triệu 322.400.', 'vi', '1,322,500', 'ko').ok, isFalse);
    expect(checkNumbersSpoken('Lấy 3 triệu 200 nghìn.', 'vi', '320만 원', 'ko').ok, isTrue);
  });
}
