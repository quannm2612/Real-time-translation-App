// Kiểm tra con số khi bản dịch viết số bằng chữ (5.33): đọc trọn cụm số, "năm" chỉ là số 5 khi đứng trước danh từ.
import 'package:flutter_test/flutter_test.dart';
import 'package:kovi_talk/translation/number_words.dart';

bool ok(String a, String la, String b, String lb) => checkNumbersSpoken(a, la, b, lb).ok;

void main() {
  test('cách nói đúng vẫn qua', () {
    expect(ok('2명입니다', 'ko', 'Có hai người', 'vi'), isTrue);
    expect(ok('5년 됐어요', 'ko', 'Được năm năm rồi', 'vi'), isTrue);
    expect(ok('5시에 만나요', 'ko', 'Gặp nhau lúc năm giờ nhé', 'vi'), isTrue);
    expect(ok('15분 걸려요', 'ko', 'Mất mười lăm phút', 'vi'), isTrue);
    expect(ok('20년 살았어요', 'ko', 'Tôi sống ở đây hai mươi năm rồi', 'vi'), isTrue, reason: 'hai mươi năm = 20 năm');
    expect(ok('2명이랑 3명', 'ko', 'hai người và ba người', 'vi'), isTrue);
    expect(ok('20년이요', 'ko', 'Hai mươi năm', 'vi'), isTrue);
    expect(spokenNumbers('Hai mươi năm', 'vi'), isNot(contains(5)), reason: '"năm" sau "mươi" không phải số 5');
    expect(ok('25명이요', 'vi', '스물다섯 명이요', 'ko'), isTrue);
    expect(ok('Ba người nhé', 'vi', '세 명이요', 'ko'), isTrue);
  });

  test('cụm số dài hơn không được tính là số nhỏ bên trong nó', () {
    expect(ok('2명입니다', 'ko', 'Có hai mươi người', 'vi'), isFalse);
    expect(ok('5명이에요', 'ko', 'Có mười lăm người', 'vi'), isFalse);
    expect(ok('2개요', 'ko', 'hai trăm cái', 'vi'), isFalse);
    expect(ok('20명이요', 'vi', '스물다섯 명이요', 'ko'), isFalse);
  });

  test('"năm" là danh từ (một năm, năm nay) thì không phải số 5', () {
    expect(ok('5년입니다', 'ko', 'Một năm', 'vi'), isFalse);
    expect(ok('5년입니다', 'ko', '1 năm', 'vi'), isFalse);
    expect(ok('5개 필요해요', 'ko', 'Năm nay cần 8 cái', 'vi'), isFalse);
    expect(ok('5개 필요해요', 'ko', 'Năm nay cần năm cái', 'vi'), isTrue);
  });

  test('mỗi chữ số trong bản dịch chỉ khớp một lần', () {
    expect(ok('2명이랑 2개', 'ko', 'hai người và ba cái', 'vi'), isFalse);
  });
}
