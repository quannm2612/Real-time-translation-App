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
