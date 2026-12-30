// Nén các file PCM (16 kHz, 16 bit, một kênh) bằng bộ mã hóa Opus THẬT của Android, đúng cách app dùng (mẩu 100 ms), để
// benchmark nhận dạng trên máy tính. Đặt files/enc/*.pcm trong thư mục riêng của app → ra <tên>_<kbps>.opk (mỗi gói có
// 2 byte độ dài đứng trước, đúng dạng stt_benchmark.dart đọc). Kết quả in ra logcat: ENCODE|…
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:kovi_talk/native/native_bridge.dart';
import 'package:kovi_talk/stt/ogg_opus.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(home: Scaffold(body: Center(child: Text('encode')))));
  final dir = Directory('${await NativeBridge.appDir()}/enc');
  for (final f in dir.listSync().whereType<File>().where((f) => f.path.endsWith('.pcm'))) {
    final pcm = f.readAsBytesSync();
    for (final rate in [opusNormalBitrate, opusLowBitrate]) {
      final enc = (await NativeOpusEncoder.create(rate))!;
      final out = BytesBuilder();
      var n = 0;
      void add(List<Uint8List> packets) {
        for (final p in packets) {
          out.add([p.length & 255, p.length >> 8]);
          out.add(p);
          n++;
        }
      }

      for (var i = 0; i + 3200 <= pcm.length; i += 3200) {
        add(await enc.encode(Uint8List.sublistView(pcm, i, i + 3200)) ?? const []);
      }
      add(await enc.flush());
      enc.close();
      final path = '${f.path.substring(0, f.path.length - 4)}_${rate ~/ 1000}.opk';
      File(path).writeAsBytesSync(out.takeBytes());
      // ignore: avoid_print
      print('ENCODE|${path.split('/').last}|$n gói|${pcm.length ~/ 640} cần có');
    }
  }
  // ignore: avoid_print
  print('ENCODE|DONE');
}
