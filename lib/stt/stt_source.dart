import 'dart:typed_data';

import 'package:translator_core/translator_core.dart';

/// Nguồn nhận dạng giọng nói (Soniox thật hoặc nguồn giả trong test).
abstract class SttSource {
  Stream<SttToken> get tokens;
  Stream<String> get status;
  void start();
  void sendAudio(Uint8List pcm);
  void finalize();
  Future<void> stop();
}

/// Nguồn có kèm bản dịch (Soniox bật dịch thẳng từ giọng nói): token dịch đi riêng, không lẫn vào chữ gốc.
abstract class SttTranslationSource {
  Stream<SttToken> get translations;
}
