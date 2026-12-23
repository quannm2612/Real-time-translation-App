/// Đóng gói Opus vào Ogg (RFC 7845) để gửi Soniox ở chế độ "âm thanh nhẹ" (5.33).
///
/// Soniox không nhận gói Opus trần, chỉ tự nhận dạng file có vỏ (ogg, webm…) với audio_format "auto". Bộ mã hóa Opus
/// của Android (MediaCodec) trả từng gói Opus; lớp này ghép chúng thành các trang Ogg, gửi dần theo thời gian thực.
library;

import 'dart:math';
import 'dart:typed_data';

/// Bộ mã hóa Opus 16 kHz một kênh (trên điện thoại: MediaCodec, xem OpusEncoders.kt).
abstract class OpusEncoder {
  /// PCM 16 bit 16 kHz → các gói Opus đã có (có thể trễ một chút); null = lỗi.
  Future<List<Uint8List>?> encode(Uint8List pcm);

  /// Hết âm thanh: trả các gói còn nằm trong bộ mã hóa (có thể rỗng). Sau đó không dùng lại được.
  Future<List<Uint8List>> flush();

  void close();
}

/// Số mẫu (ở 48 kHz) trong một gói Opus, đọc từ byte TOC (RFC 6716 mục 3.1). 0 nếu gói hỏng.
int opusPacketSamples48k(Uint8List packet) {
  if (packet.isEmpty) return 0;
  final toc = packet[0];
  final config = toc >> 3;
  final int frame;
  if (config < 12) {
    frame = const [480, 960, 1920, 2880][config % 4]; // SILK 10/20/40/60 ms
  } else if (config < 16) {
    frame = const [480, 960][config % 2]; // Hybrid 10/20 ms
  } else {
    frame = const [120, 240, 480, 960][config % 4]; // CELT 2,5/5/10/20 ms
  }
  final code = toc & 3;
  final int frames;
  if (code == 0) {
    frames = 1;
  } else if (code < 3) {
    frames = 2;
  } else {
    if (packet.length < 2) return 0;
    frames = packet[1] & 0x3F;
  }
  return frame * frames;
}

final List<int> _crcTable = List<int>.generate(256, (i) {
  var r = i << 24;
  for (var k = 0; k < 8; k++) {
    r = (r & 0x80000000) != 0 ? ((r << 1) ^ 0x04c11db7) : (r << 1);
    r &= 0xffffffff;
  }
  return r;
});

/// CRC của trang Ogg (đa thức 0x04c11db7, không đảo bit, khởi đầu 0).
int oggCrc(Uint8List data) {
  var crc = 0;
  for (final b in data) {
    crc = ((crc << 8) & 0xffffffff) ^ _crcTable[((crc >> 24) & 0xff) ^ b];
  }
  return crc;
}

class OggOpusWriter {
  final int sampleRate;

  /// Số mẫu 48 kHz bộ giải mã bỏ ở đầu (độ trễ của bộ mã hóa; 312 là giá trị thường của libopus).
  final int preSkip;
  final int serial;
  int _seq = 0;
  int _granule = 0;
  bool _headerSent = false;

  OggOpusWriter({this.sampleRate = 16000, this.preSkip = 312, int? serial})
      : serial = serial ?? Random().nextInt(0x7fffffff);

  /// Hai trang đầu (OpusHead, OpusTags). Gọi một lần, trước gói âm thanh đầu tiên.
  Uint8List header() {
    _headerSent = true;
    final head = ByteData(19);
    final magic = 'OpusHead'.codeUnits;
    for (var i = 0; i < 8; i++) {
      head.setUint8(i, magic[i]);
    }
    head
      ..setUint8(8, 1) // phiên bản
      ..setUint8(9, 1) // một kênh
      ..setUint16(10, preSkip, Endian.little)
      ..setUint32(12, sampleRate, Endian.little)
      ..setInt16(16, 0, Endian.little)
      ..setUint8(18, 0);
    const vendor = 'kovi';
    final tags = BytesBuilder()
      ..add('OpusTags'.codeUnits)
      ..add((ByteData(4)..setUint32(0, vendor.length, Endian.little)).buffer.asUint8List())
      ..add(vendor.codeUnits)
      ..add(Uint8List(4)); // không có chú thích
    return Uint8List.fromList([
      ..._page([head.buffer.asUint8List()], 0, bos: true),
      ..._page([tags.toBytes()], 0),
    ]);
  }

  bool get headerSent => _headerSent;

  /// Các gói Opus → một hoặc vài trang Ogg (mỗi trang tối đa 255 mẩu). Rỗng nếu không có gói.
  Uint8List pages(List<Uint8List> packets) {
    final out = BytesBuilder(copy: false);
    final batch = <Uint8List>[];
    var segments = 0;
    for (final p in packets) {
      if (p.isEmpty) continue;
      final need = p.length ~/ 255 + 1;
      if (segments + need > 255 && batch.isNotEmpty) {
        out.add(_page(batch, _granule));
        batch.clear();
        segments = 0;
      }
      batch.add(p);
      segments += need;
      _granule += opusPacketSamples48k(p);
    }
    if (batch.isNotEmpty) out.add(_page(batch, _granule));
    return out.takeBytes();
  }

  /// Kết thúc luồng: các gói cuối (nếu có) và một trang rỗng mang cờ hết luồng (RFC 3533).
  Uint8List end([List<Uint8List> packets = const []]) =>
      Uint8List.fromList([...pages(packets), ..._page(const [], _granule, eos: true)]);

  Uint8List _page(List<Uint8List> packets, int granule, {bool bos = false, bool eos = false}) {
    final lacing = <int>[];
    var bodyLen = 0;
    for (final p in packets) {
      var n = p.length;
      while (n >= 255) {
        lacing.add(255);
        n -= 255;
      }
      lacing.add(n);
      bodyLen += p.length;
    }
    final page = Uint8List(27 + lacing.length + bodyLen);
    final bd = ByteData.sublistView(page);
    page.setRange(0, 4, 'OggS'.codeUnits);
    bd
      ..setUint8(4, 0)
      ..setUint8(5, (bos ? 0x02 : 0x00) | (eos ? 0x04 : 0x00))
      ..setUint32(6, granule & 0xffffffff, Endian.little)
      ..setUint32(10, (granule >> 32) & 0xffffffff, Endian.little)
      ..setUint32(14, serial, Endian.little)
      ..setUint32(18, _seq++, Endian.little)
      ..setUint32(22, 0, Endian.little)
      ..setUint8(26, lacing.length);
    page.setRange(27, 27 + lacing.length, lacing);
    var off = 27 + lacing.length;
    for (final p in packets) {
      page.setRange(off, off + p.length, p);
      off += p.length;
    }
    bd.setUint32(22, oggCrc(page), Endian.little);
    return page;
  }
}
