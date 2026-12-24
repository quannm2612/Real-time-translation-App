import 'dart:typed_data';

import 'package:translator_core/translator_core.dart';

import 'ogg_opus.dart' show OpusChunk;

/// Nguồn nhận dạng giọng nói (Soniox thật hoặc nguồn giả trong test).
abstract class SttSource {
  Stream<SttToken> get tokens;
  Stream<String> get status;
  void start();
  void sendAudio(Uint8List pcm);
  void finalize();
  Future<void> stop();
}

/// Nguồn nhận được cả âm thanh đã nén sẵn (5.40).
abstract class OpusAudioSink {
  /// Phiên đang gửi Opus nên nhận thẳng gói nén được; false = cần âm thanh gốc.
  bool get acceptsOpus;
  void sendOpus(OpusChunk chunk);
}

/// Nguồn có kèm bản dịch (Soniox bật dịch thẳng từ giọng nói): token dịch đi riêng, không lẫn vào chữ gốc.
abstract class SttTranslationSource {
  Stream<SttToken> get translations;
}
