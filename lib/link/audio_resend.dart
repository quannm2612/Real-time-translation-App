/// Gửi bù âm thanh máy khách sau khi rớt kết nối (5.35).
///
/// Wi-Fi giữa hai máy khựng: app chờ 5 giây không nhận được gì mới ngắt rồi nối lại. Mọi lời nói trong khoảng đó nằm
/// trong đường truyền cũ và mất theo nó. Máy khách giữ lại [AudioResendBuffer.keepMs] âm thanh gần nhất, đánh số từng
/// gói; nối lại thì máy chủ báo gói cuối nó đã nhận (trong gói hello), máy khách gửi tiếp từ gói sau đó.
library;

import 'dart:typed_data';

/// Một gói micro 100 ms đã thu.
class SentAudio {
  final int seq;
  final int timeMs;
  final Uint8List pcm;

  /// Chế độ "Giữ để nói" lúc thu: đang giữ nút hay không. null = nói tự do.
  final bool? pressed;

  const SentAudio(this.seq, this.timeMs, this.pcm, [this.pressed]);

  int get ms => pcm.length ~/ 32; // 16 kHz × 2 byte
}

class AudioResendBuffer {
  /// Chờ 5 giây mới ngắt + nhịp kiểm tra 1 giây + nối lại 1–3 giây, cộng dư. Mất lâu hơn thì chỉ bù phần cuối.
  static int keepMs = 12000;

  final List<SentAudio> _items = [];
  int _ms = 0;

  int get lengthMs => _ms;

  void add(SentAudio a) {
    _items.add(a);
    _ms += a.ms;
    while (_ms > keepMs && _items.length > 1) {
      _ms -= _items.removeAt(0).ms;
    }
  }

  /// Các gói từ số [seq] trở đi, bỏ gói thu quá lâu (micro từng tắt giữa chừng, ví dụ có cuộc gọi).
  List<SentAudio> from(int seq, int nowMs) =>
      [for (final a in _items) if (a.seq >= seq && nowMs - a.timeMs <= keepMs + 1000) a];

  void clear() {
    _items.clear();
    _ms = 0;
  }
}

/// Bỏ phần không cần gửi khi "Giữ để nói": chỉ giữ lúc bấm nút và [tailChunks] gói ngay sau khi buông (đuôi câu).
/// Không bỏ thì phần nói lúc không bấm lọt vào nhận dạng (máy chủ còn nghe thêm một chút sau khi buông).
List<SentAudio> dropUnpressed(List<SentAudio> items, {int tailChunks = 3}) {
  final out = <SentAudio>[];
  var tail = 0;
  for (final a in items) {
    if (a.pressed == false) {
      if (tail <= 0) continue;
      tail--;
    } else {
      tail = a.pressed == true ? tailChunks : 0;
    }
    out.add(a);
  }
  return out;
}

/// Phía máy chủ: theo dõi gói âm thanh cuối cùng đã nhận của từng luồng, bỏ gói trùng.
class AudioReceiveCursor {
  /// Luồng của máy khách (đổi khi mở phiên mới). null = máy khách bản cũ, không gửi bù.
  String? stream;
  int last = -1;
  int resentUntil = -1;

  void open(String? id) {
    if (id == stream) return;
    stream = id;
    last = -1;
    resentUntil = -1;
  }

  /// false = đã nhận rồi, bỏ.
  bool accept(int seq) {
    if (stream == null) return true;
    if (seq <= last) return false;
    last = seq;
    return true;
  }

  bool isResent(int seq) => stream != null && seq <= resentUntil;
}
