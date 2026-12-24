// Một máy ảo chạy cả máy chủ lẫn máy khách (5.40), nối nhau qua 127.0.0.1, Soniox giả trên máy tính:
//   dart run tool/emulator_crash_test/fake_soniox_server.dart 8765     (FAKE_SONIOX_DUMP=<thư mục> để lưu Ogg nhận được)
//   flutter build apk --debug -t tool/emulator_crash_test/both_main.dart
// Ghi "both" vào files/role.txt của app trước khi mở. Kết quả: logcat, các dòng PAIR|…
import 'package:flutter/material.dart';

import 'pair_hunt.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(home: Scaffold(body: Center(child: Text('both')))));
  runPair();
}
