/// Số đo micro ghi vào nhật ký mỗi phút (5.42), để biết câu sai / câu mất là do micro, do người nói nhỏ hay do nhận dạng.
library;

import 'dart:typed_data';

import 'audio_tools.dart';

class MicStats {
  /// Độ to theo dB (0 … −60) của từng gói 100 ms.
  final List<int> _histogram = List<int>.filled(61, 0);
  final BandwidthMeter _band = BandwidthMeter();
  int frames = 0;
  int heldFrames = 0;
  int _samples = 0;
  int _clipped = 0;

  /// Số câu nhận được, số câu bỏ theo lý do, độ chắc của Soniox (chỉ máy chủ biết).
  int sentences = 0;
  final Map<String, int> dropped = {};
  double _confidence = 0;
  int _confident = 0;

  /// [level] 0..1 (pcmLevel). [pcm] null = âm thanh đã nén, chỉ biết độ to.
  void add(double level, {Uint8List? pcm, bool held = false}) {
    frames++;
    if (held) {
      heldFrames++;
      return;
    }
    _histogram[(60 - level * 60).round().clamp(0, 60)]++;
    if (pcm == null) return;
    _band.add(pcm, level, voiceLevel: 0.3);
    final data = ByteData.sublistView(pcm);
    for (var i = 0; i + 1 < pcm.length; i += 2) {
      final s = data.getInt16(i, Endian.little);
      if (s >= 32700 || s <= -32700) _clipped++;
    }
    _samples += pcm.length ~/ 2;
  }

  void addSentence({String? droppedFor, double? confidence}) {
    if (droppedFor != null) {
      dropped[droppedFor] = (dropped[droppedFor] ?? 0) + 1;
      return;
    }
    sentences++;
    if (confidence == null) return;
    _confidence += confidence;
    _confident++;
  }

  int get _heard => frames - heldFrames;

  /// Độ to (dB) mà [part] số gói to hơn hoặc bằng.
  int _loudest(double part) {
    var left = (_heard * part).ceil();
    for (var i = 0; i <= 60; i++) {
      left -= _histogram[i];
      if (left <= 0) return -i;
    }
    return -60;
  }

  /// Nền ồn: mức mà 80% số gói to hơn.
  int get noiseDb => _loudest(0.8);

  /// Giọng nói: mức của 5% số gói to nhất.
  int get voiceDb => _loudest(0.05);

  /// Phần thời gian có tiếng nổi hẳn trên nền ồn.
  double get activeShare {
    if (_heard == 0) return 0;
    final from = -(noiseDb + 10);
    var n = 0;
    for (var i = 0; i <= 60 && i <= from && i < 50; i++) {
      n += _histogram[i];
    }
    return n / _heard;
  }

  bool get quiet => heldFrames == 0 && sentences == 0 && dropped.isEmpty && activeShare < 0.03;

  /// Một dòng nhật ký. [bandRatio]: số đo băng rộng do máy kia gửi sang (khi âm thanh đã nén).
  String line({double? bandRatio}) {
    final band = _band.ratio ?? bandRatio;
    return [
      if (_heard > 0) 'nền $noiseDb dB, giọng $voiceDb dB, có tiếng ${(activeShare * 100).round()}%',
      if (band != null)
        '${band < BandwidthMeter.narrowbandThreshold ? 'băng HẸP (kiểu cuộc gọi)' : 'băng rộng'} ${band.toStringAsFixed(4)}',
      if (_samples > 0 && _clipped * 1000 > _samples) 'vỡ tiếng ${(_clipped * 100 / _samples).toStringAsFixed(1)}%',
      if (heldFrames > 0) 'chờ tai nghe ${(heldFrames / 10).round()} giây',
      if (sentences > 0) '$sentences câu${_confident == 0 ? '' : ', độ chắc ${(_confidence / _confident).toStringAsFixed(2)}'}',
      if (dropped.isNotEmpty) 'bỏ ${dropped.entries.map((e) => '${e.key} ${e.value}').join(', ')}',
    ].join(' · ');
  }
}
