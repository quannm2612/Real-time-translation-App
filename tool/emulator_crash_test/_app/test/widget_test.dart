import 'package:flutter_test/flutter_test.dart';
import 'package:kovi_talk/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Màn hình đầu có hai nút chọn vai trò', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const KoviApp());
    expect(find.text('Bắt đầu phiên dịch'), findsOneWidget);
    expect(find.text('Tham gia · 참여하기'), findsOneWidget);
    // Chờ hết hạn chờ 3 giây của các lệnh gọi Android (không có trong test)
    await tester.pump(const Duration(seconds: 4));
  });
}
