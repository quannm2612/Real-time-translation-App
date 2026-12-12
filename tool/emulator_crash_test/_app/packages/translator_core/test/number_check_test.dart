// Chuyển từ tests/test_number_check.py.
import 'package:test/test.dart';
import 'package:translator_core/translator_core.dart';

List<List<double>> values(String text, String lang) =>
    [for (final m in extractNumbers(text, lang)) m.values.toList()..sort()];

void main() {
  test('quy ước dấu phân cách', () {
    expect(parseDigitLiteral('1.000.000'), equals({1000000.0}));
    expect(parseDigitLiteral('1,234.5'), equals({1234.5}));
    expect(parseDigitLiteral('1.234,5'), equals({1234.5}));
    expect(parseDigitLiteral('3,5'), equals({3.5}));
    expect(parseDigitLiteral('1.5'), equals({1.5}));
    expect(parseDigitLiteral('1,000'), equals({1000.0, 1.0})); // mơ hồ → giữ cả hai cách hiểu
  });

  test('đơn vị lớn tiếng Hàn', () {
    expect(values('3억 5천만 원', 'ko'), [[350000000.0]]);
    expect(values('3억5천만', 'ko'), [[350000000.0]]);
    expect(values('2만 5천 개', 'ko'), [[25000.0]]);
    expect(values('1.5억', 'ko'), [[150000000.0]]);
    expect(values('3천5백만', 'ko'), [[35000000.0]]);
    expect(values('1조 2천억', 'ko'), [[1200000000000.0]]);
  });

  test('số thường và đơn vị đếm tiếng Hàn', () {
    expect(values('2026년 10월 19일 오후 3시', 'ko'), [[2026.0], [10.0], [19.0], [3.0]]);
    expect(values('10분만 기다려 주세요', 'ko'), [[10.0]]); // "만" ở đây nghĩa là "chỉ", không phải số
    expect(values('50%', 'ko'), [[50.0]]);
  });

  test('đơn vị tiếng Việt', () {
    expect(values('350 triệu đồng', 'vi'), [[350000000.0]]);
    expect(values('1 tỷ 200 triệu', 'vi'), [[1200000000.0]]);
    expect(values('3,5 tỷ', 'vi'), [[3500000000.0]]);
    expect(values('3 triệu rưỡi', 'vi'), [[3500000.0]]);
    expect(values('1 nghìn tỷ', 'vi'), [[1000000000000.0]]);
    expect(values('2 ngàn', 'vi'), [[2000.0]]);
  });

  test('so khớp giữa hai ngôn ngữ', () {
    expect(checkNumbers('3억 5천만 원입니다', 'ko', '350 triệu won', 'vi').ok, isTrue);
    expect(checkNumbers('가격은 1,000원이에요', 'ko', 'Giá là 1.000 won', 'vi').ok, isTrue);
    expect(checkNumbers('Doanh thu 50 tỷ đồng', 'vi', '매출은 500억 동이에요', 'ko').ok, isTrue);
    expect(checkNumbers('2026년 10월 19일', 'ko', 'ngày 19 tháng 10 năm 2026', 'vi').ok, isTrue);
  });

  test('số sai được gắn cờ kèm vị trí tô đỏ', () {
    final result = checkNumbers('3억 5천만 원입니다', 'ko', '35 triệu won', 'vi');
    expect(result.ok, isFalse);
    expect([for (final m in result.missingInTarget) m.text], ['3억 5천만']);
    expect([for (final m in result.unmatchedTarget) m.text], ['35 triệu']);
    expect(result.reason, contains('3억 5천만'));
  });

  test('bắt lỗi lệch 10 lần giữa 만 và triệu', () {
    // Lỗi phổ biến: 5천만 (50 triệu) bị dịch thành 5 triệu
    expect(checkNumbers('예산은 5천만 원이에요', 'ko', 'Ngân sách là 5 triệu won', 'vi').ok, isFalse);
  });

  test('số chỉ có ở bản dịch không bị gắn cờ', () {
    // Câu gốc nói số bằng chữ (두 명) → bản dịch có "2": không được cảnh báo sai
    expect(checkNumbers('두 명이 왔어요', 'ko', '2 người đã đến', 'vi').ok, isTrue);
  });

  test('không có số', () {
    expect(checkNumbers('안녕하세요', 'ko', 'Xin chào', 'vi').ok, isTrue);
  });

  test('chuỗi số không đọc được thì gắn cờ, không làm app lỗi', () {
    expect(values('mã 1,2.3,4', 'vi'), [<double>[]]);
    expect(checkNumbers('1,2.3,4억', 'ko', '1,2.3,4 tỷ', 'vi').ok, isFalse);
  });

  test('chữ số toàn chiều rộng (full-width) như Python', () {
    expect(values('１,０００원', 'ko'), [[1.0, 1000.0]]);
    expect(values('١٢٣ 원', 'ko'), [[123.0]]);
  });

  test('tiếng Anh: đơn vị million / billion / k', () {
    expect(values('about 1.5 million won', 'en'), [[1500000.0]]);
    expect(values('3 billion 200 million', 'en'), [[3200000000.0]]);
    expect(values('50k users', 'en'), [[50000.0]]);
    expect(values('2,500 units', 'en'), [[2.5, 2500.0]]);
    expect(values('50%', 'en'), [[50.0]]);
    expect(checkNumbers('The budget is 1.5 million dollars', 'en', '예산은 150만 달러예요', 'ko').ok, isTrue);
    expect(checkNumbers('We need 300 boxes', 'en', 'Chúng ta cần 30 hộp', 'vi').ok, isFalse);
  });
}
